//
//  MpvPlayerController.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import AVFAudio
import AVFoundation
import CoreMedia
import Darwin
import MPVKit
import Observation
import OSLog
import SwiftUI

enum MpvPlaybackState: Equatable {
    case idle
    case loading
    case buffering
    case playing
    case paused
    case failed(String)

    var isPlaying: Bool { self == .playing }
    /// Loading or buffering, while a spinner shows
    var isWaiting: Bool { self == .loading || self == .buffering }
}

/// Stands in for mpv while AVPlayer has the video for AirPlay; never reports `.failed`, hands back instead
@MainActor
protocol PlaybackStandIn: AnyObject {
    var state: MpvPlaybackState { get }
    var positionSeconds: Double { get }
    var durationSeconds: Double { get }
    func pause()
    func resume()
    func seek(to seconds: Double)
    func setSpeed(_ speed: Double)
    func setVolumeGain(_ decibels: Double)
}

@MainActor
@Observable
final class MpvPlayerController {
    private(set) var state: MpvPlaybackState = .idle {
        didSet {
            if state != oldValue { onStateChange?(state) }
        }
    }
    @ObservationIgnored var onStateChange: ((MpvPlaybackState) -> Void)?
    private(set) var positionSeconds: Double = 0
    private(set) var durationSeconds: Double = 0

    /// mpv draws into this layer (`vo=avfoundation`); it moves between surfaces and feeds picture in picture
    let videoView = MpvVideoView()
    let pictureInPicture = MpvPictureInPicture()
    /// Picture in picture attaches once the video shows (main player only, not Shorts)
    var allowsPictureInPicture = false
    /// May open picture in picture by itself when the app goes to the background mid-video
    var allowsAutomaticPictureInPicture = false
    /// A live stream has no end for picture in picture's progress bar
    var isLive = false

    // Shut down in deinit, so outside the main actor; unobserved, or Observation drops the nonisolated
    @ObservationIgnored nonisolated(unsafe) private var handle: OpaquePointer?
    @ObservationIgnored nonisolated(unsafe) private var eventTimer: Timer?
    /// The layer mpv draws into, kept for deinit, which can't reach the main-actor view
    @ObservationIgnored nonisolated(unsafe) private var mpvLayer: AVSampleBufferDisplayLayer?
    private var pendingTarget: String?
    private var isConfigured = false
    /// Paces the layer's frames and picture in picture's progress
    private var timebase: CMTimebase?
    private var speed: Double = 1
    /// Steady volume's gain, in dB
    private var volumeGain: Double = 0
    private var decoderResets = 0
    @ObservationIgnored nonisolated(unsafe) private var flushObserver: NSObjectProtocol?
    /// Quiet ticks in a row with nothing loaded; a second of them stops polling until mpv is given a file
    @ObservationIgnored private var idleTicks = 0
    /// Surfaces that want the video, oldest first; the newest shows it
    @ObservationIgnored private var videoHosts: [WeakView] = []

    /// The simulator's software-decoded frames take no burned-in subtitles, so they go on a layer there
    private static let compositeSubtitles: String = {
        #if targetEnvironment(simulator)
        "no"
        #else
        "yes"
        #endif
    }()

    /// VideoToolbox hands frames straight to the layer; the simulator has no hardware decoder
    private static let hardwareDecoding: String = {
        #if targetEnvironment(simulator)
        "no"
        #else
        "videotoolbox"
        #endif
    }()
    /// Pause intent survives `configure()`: a preload that pauses before the
    /// GL view exists must still start paused once the pending target loads.
    private var wantsPaused = false
    /// Called when playback reaches the end of the file (reason `eof`).
    /// `stop()` and track switches report other reasons and don't fire this.
    var onPlaybackEnded: (() -> Void)?
    /// Called when mpv couldn't open the stream or lost it (reason `error`); true once it had loaded
    var onPlaybackFailed: ((_ hadLoaded: Bool) -> Void)?

    /// Has the video instead of mpv while set: the controls go to it, the
    /// state and position come from it, and mpv waits paused.
    private(set) var standIn: (any PlaybackStandIn)?

    private var hasLoadedFile = false
    private var pendingStartPosition: Double?
    private var pendingHLSBitrate: Int?
    private var pendingLiveStartIndex: Int?
    /// Whether the last load set FFmpeg options, so the next one clears them
    private var hasLavfOptions = false
    private var pendingSubtitle: SubtitleRequest?

    private struct SubtitleRequest {
        let url: String
        let title: String?
        let language: String?
    }

    init() {
        setUpTimebase()
        pictureInPicture.isPaused = { [weak self] in
            guard let self else { return true }
            return self.state == .paused || self.state == .idle
        }
        pictureInPicture.timeRange = { [weak self] in
            guard let self, !self.isLive else {
                return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
            }
            let duration = self.durationSeconds > 0
                ? CMTime(seconds: self.durationSeconds, preferredTimescale: 1000)
                : .positiveInfinity
            return CMTimeRange(start: .zero, duration: duration)
        }
        // iOS drops the hardware decoder in the background; the layer shows nothing until it restarts
        flushObserver = NotificationCenter.default.addObserver(
            forName: .AVSampleBufferDisplayLayerRequiresFlushToResumeDecodingDidChange,
            object: videoView.displayLayer,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetDecoderIfNeeded() }
        }
    }

    deinit {
        if let flushObserver {
            NotificationCenter.default.removeObserver(flushObserver)
        }
        eventTimer?.invalidate()
        guard let handle else { return }
        // mpv holds the layer unretained, so it stays until mpv is gone
        nonisolated(unsafe) let mpv = handle
        nonisolated(unsafe) let layer = mpvLayer
        DispatchQueue.global(qos: .utility).async {
            mpv_terminate_destroy(mpv)
            withExtendedLifetime(layer) {}
        }
    }

    func configure() {
        guard !isConfigured else { return }
        isConfigured = true

        // Playback category keeps audio running when the app is backgrounded
        // or the screen is locked.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)

        guard let handle = mpv_create() else {
            state = .failed("Couldn’t create the MPV player.")
            return
        }
        self.handle = handle

        mpvLayer = videoView.displayLayer
        var layerPointer = Int64(Int(bitPattern: Unmanaged.passUnretained(videoView.displayLayer).toOpaque()))
        _ = mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &layerPointer)
        setOption("vo", value: "avfoundation")
        // Subtitles burned into the frames for picture in picture; this mode never blocks the main thread
        setOption("avfoundation-composite-osd", value: Self.compositeSubtitles)
        setOption("hwdec", value: Self.hardwareDecoding)
        setOption("hwdec-codecs", value: "all")
        setOption("hwdec-software-fallback", value: "yes")
        setOption("audio-client-name", value: "Topi")
        setOption("terminal", value: "no")
        setOption("input-default-bindings", value: "no")
        setOption("input-cursor", value: "no")
        setOption("osd-level", value: "0")
        setOption("volume-gain", value: String(format: "%.2f", volumeGain))
        _ = mpv_request_log_messages(handle, "error")
        observeProperty("paused-for-cache", format: MPV_FORMAT_FLAG, id: 1)

        let initializeResult = mpv_initialize(handle)
        guard initializeResult >= 0 else {
            state = .failed("Couldn’t initialize the MPV player.")
            return
        }

        if let pendingTarget {
            play(
                target: pendingTarget,
                startAt: pendingStartPosition,
                hlsBitrate: pendingHLSBitrate,
                liveStartIndex: pendingLiveStartIndex
            )
        }
        if wantsPaused {
            setProperty("pause", value: "yes")
        }
    }

    private func setUpTimebase() {
        var timebase: CMTimebase?
        guard CMTimebaseCreateWithSourceClock(
            allocator: kCFAllocatorDefault,
            sourceClock: CMClockGetHostTimeClock(),
            timebaseOut: &timebase
        ) == noErr, let timebase else { return }
        CMTimebaseSetTime(timebase, time: .zero)
        CMTimebaseSetRate(timebase, rate: 0)
        videoView.displayLayer.controlTimebase = timebase
        self.timebase = timebase
    }

    func play(url: URL) {
        play(target: url.absoluteString)
    }

    /// - Parameter hlsBitrate: For HLS multivariant playlists (live streams), the bandwidth
    ///   of the variant to play; nil lets mpv take the best one.
    /// - Parameter liveStartIndex: For live streams, the segment to start from: from the first
    ///   when zero or more, counted back from the newest when negative; nil starts near the edge.
    func play(target: String, startAt: Double? = nil, hlsBitrate: Int? = nil, liveStartIndex: Int? = nil) {
        pendingTarget = target
        pendingStartPosition = startAt
        pendingHLSBitrate = hlsBitrate
        pendingLiveStartIndex = liveStartIndex
        hasLoadedFile = false
        guard let handle else {
            state = standIn?.state ?? .loading
            return
        }

        state = standIn?.state ?? .loading
        startPolling()
        // The hardware decoder gets another go after giving up on the last file
        if decoderResets >= 3 {
            decoderResets = 0
            setProperty("hwdec", value: Self.hardwareDecoding)
        }
        // mpv picks the highest variant at or under this rate. +1 so the
        // exact variant still qualifies if the comparison is strict.
        setProperty("hls-bitrate", value: hlsBitrate.map { String($0 + 1) } ?? "max")
        var lavfOptions: [String] = []
        // FFmpeg starts a live playlist at this segment (negative counts back from the newest), then follows the edge
        if let liveStartIndex {
            lavfOptions.append("live_start_index=\(liveStartIndex)")
        }
        // A live segment that fails to download is fetched again rather than skipped
        if isLive {
            lavfOptions.append("seg_max_retry=3")
        }
        // After a stall, live waits for a few seconds of video so it doesn't stutter
        setProperty("cache-pause-wait", value: isLive ? "3" : "1")
        if !lavfOptions.isEmpty || hasLavfOptions {
            setProperty("demuxer-lavf-o", value: lavfOptions.joined(separator: ","))
            hasLavfOptions = !lavfOptions.isEmpty
        }
        let result = "loadfile".withCString { loadfile in
            target.withCString { cURL in
                "replace".withCString { replace in
                    var command: [UnsafePointer<CChar>?] = [loadfile, cURL, replace, nil]
                    return command.withUnsafeMutableBufferPointer { buffer in
                        mpv_command(handle, buffer.baseAddress)
                    }
                }
            }
        }
        if result < 0 {
            state = .failed("MPV couldn’t load this video.")
            TopiLog.player.error("MPV loadfile failed: \(String(cString: mpv_error_string(result)), privacy: .public)")
        }
    }

    func pause() {
        defer { syncPresentation() }
        if let standIn {
            standIn.pause()
            state = .paused
            return
        }
        wantsPaused = true
        setProperty("pause", value: "yes")
        state = .paused
    }

    func resume() {
        defer { syncPresentation() }
        if let standIn {
            standIn.resume()
            state = .playing
            return
        }
        wantsPaused = false
        setProperty("pause", value: "no")
        state = .playing
        startPolling()
    }

    // MARK: - Stand-in

    /// `standIn` takes over the video: mpv pauses where it is, and the
    /// controls go to the stand-in until `takeBack`.
    func handOff(to standIn: any PlaybackStandIn) {
        setProperty("pause", value: "yes")
        self.standIn = standIn
        standIn.setVolumeGain(volumeGain)
        syncWithStandIn()
        startPolling()
    }

    /// mpv carries on, from `position` when given (in seconds), playing or
    /// paused.
    func takeBack(seekTo position: Double?, playing: Bool) {
        guard standIn != nil else { return }
        standIn = nil
        if let position, position > 0 {
            if hasLoadedFile {
                seek(to: position)
            } else {
                pendingStartPosition = position
            }
        }
        if playing {
            resume()
        } else {
            pause()
        }
        // mpv reports the new spot once the seek lands.
        if let position {
            positionSeconds = position
        }
    }

    /// Drops the stand-in without touching playback (the player is closing).
    func releaseStandIn() {
        guard standIn != nil else { return }
        standIn = nil
        setProperty("pause", value: wantsPaused ? "yes" : "no")
    }

    private func syncWithStandIn() {
        guard let standIn else { return }
        // Only real changes, so views following these don't redraw every tick
        if state != standIn.state { state = standIn.state }
        if positionSeconds != standIn.positionSeconds { positionSeconds = standIn.positionSeconds }
        if standIn.durationSeconds > 0, durationSeconds != standIn.durationSeconds {
            durationSeconds = standIn.durationSeconds
        }
    }

    /// Loops the current file (Shorts, Loop video); `loop-file=inf` repeats until stopped
    func setLooping(_ enabled: Bool) {
        setProperty("loop-file", value: enabled ? "inf" : "no")
    }

    /// Crops the picture to fill the view (pinch to zoom) instead of
    /// letterboxing it.
    func setZoomToFill(_ fill: Bool) {
        videoView.displayLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    /// Playback rate. mpv accepts 0.25–3.0 for normal audio/video playback.
    func setSpeed(_ speed: Double) {
        let clamped = min(max(speed, 0.25), 3)
        self.speed = clamped
        setProperty("speed", value: String(format: "%.2f", clamped))
        standIn?.setSpeed(clamped)
        syncPresentation()
    }

    /// Turns the sound down (or up) by `decibels` on top of the volume, for Steady volume
    func setVolumeGain(_ decibels: Double) {
        volumeGain = decibels
        setProperty("volume-gain", value: String(format: "%.2f", decibels))
        standIn?.setVolumeGain(decibels)
    }

    /// Loads an external subtitle (WebVTT/timedtext) and selects it.
    func setSubtitle(url: String, title: String? = nil, language: String? = nil) {
        let request = SubtitleRequest(url: url, title: title, language: language)
        guard hasLoadedFile else {
            pendingSubtitle = request
            return
        }
        applySubtitle(request)
    }

    func clearSubtitles() {
        pendingSubtitle = nil
        _ = command(["sub-remove"])
        setProperty("sub-visibility", value: "no")
    }

    private func applySubtitle(_ request: SubtitleRequest) {
        // Remove the previously selected external track before adding the new
        // one so switching tracks doesn’t stack stale subtitles.
        _ = command(["sub-remove"])
        _ = command([
            "sub-add",
            request.url,
            "select",
            request.title ?? "",
            request.language ?? ""
        ])
        setProperty("sub-visibility", value: "yes")
    }

    /// Absolute seek in seconds.
    func seek(to seconds: Double) {
        if let standIn {
            standIn.seek(to: seconds)
            return
        }
        guard let handle else { return }
        let amount = String(format: "%.3f", max(0, seconds))
        let result = "seek".withCString { seek in
            amount.withCString { position in
                "absolute".withCString { flags in
                    var command: [UnsafePointer<CChar>?] = [seek, position, flags, nil]
                    return command.withUnsafeMutableBufferPointer { buffer in
                        mpv_command(handle, buffer.baseAddress)
                    }
                }
            }
        }
        if result < 0 {
            TopiLog.player.error("MPV seek failed: \(String(cString: mpv_error_string(result)), privacy: .public)")
        }
    }

    func stop() {
        guard let handle else { return }
        let result = "stop".withCString { command in
            var arguments: [UnsafePointer<CChar>?] = [command, nil]
            return arguments.withUnsafeMutableBufferPointer { buffer in
                mpv_command(handle, buffer.baseAddress)
            }
        }
        if result < 0 {
            TopiLog.player.error("MPV stop failed: \(String(cString: mpv_error_string(result)), privacy: .public)")
        }
        pendingStartPosition = nil
        pendingSubtitle = nil
        hasLoadedFile = false
        state = standIn?.state ?? .idle
    }

    /// Saves the current frame (no subtitles) to `url`; false while AVPlayer has the video or nothing is loaded
    func saveScreenshot(to url: URL) async -> Bool {
        guard standIn == nil, hasLoadedFile, let handle else { return false }
        nonisolated(unsafe) let mpv = handle
        let path = url.path
        // Encoding a frame takes a moment, so it's off the main thread
        return await Task.detached {
            let arguments = ["screenshot-to-file", path, "video"]
            var pointers: [UnsafePointer<CChar>?] = arguments.map { strdup($0).map { UnsafePointer($0) } }
            defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
            pointers.append(nil)
            let result = pointers.withUnsafeMutableBufferPointer { mpv_command(mpv, $0.baseAddress) }
            return result >= 0
        }.value
    }

    private func setOption(_ name: String, value: String) {
        guard let handle else { return }
        name.withCString { cName in
            value.withCString { cValue in
                _ = mpv_set_option_string(handle, cName, cValue)
            }
        }
    }

    private func setProperty(_ name: String, value: String) {
        guard let handle else { return }
        name.withCString { cName in
            value.withCString { cValue in
                _ = mpv_set_property_string(handle, cName, cValue)
            }
        }
    }

    private func command(_ arguments: [String]) -> Int32 {
        guard let handle else { return -1 }
        var pointers: [UnsafePointer<CChar>?] = arguments.map { argument in
            let duplicated = strdup(argument)
            return duplicated.map { UnsafePointer($0) }
        }
        defer {
            for pointer in pointers {
                if let pointer {
                    free(UnsafeMutablePointer(mutating: pointer))
                }
            }
        }
        pointers.append(nil)
        return pointers.withUnsafeMutableBufferPointer { buffer in
            mpv_command(handle, buffer.baseAddress)
        }
    }

    private func observeProperty(_ name: String, format: mpv_format, id: UInt64) {
        guard let handle else { return }
        name.withCString { cName in
            _ = mpv_observe_property(handle, id, cName, format)
        }
    }
}

// MARK: - Events

extension MpvPlayerController {
    private func startPolling() {
        idleTicks = 0
        guard eventTimer == nil, handle != nil else { return }
        eventTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollEvents()
            }
        }
    }

    private func stopPolling() {
        eventTimer?.invalidate()
        eventTimer = nil
    }

    private func pollEvents() {
        guard let handle else { return }
        var hadEvents = false
        while let event = mpv_wait_event(handle, 0), event.pointee.event_id != MPV_EVENT_NONE {
            hadEvents = true
            switch event.pointee.event_id {
            case MPV_EVENT_START_FILE:
                hasLoadedFile = false
                state = .loading
            case MPV_EVENT_FILE_LOADED:
                hasLoadedFile = true
                decoderResets = 0
                state = .playing
                if let startPosition = pendingStartPosition {
                    pendingStartPosition = nil
                    if startPosition > 0 {
                        seek(to: startPosition)
                    }
                }
                if let subtitle = pendingSubtitle {
                    pendingSubtitle = nil
                    applySubtitle(subtitle)
                }
            case MPV_EVENT_END_FILE:
                var reachedEnd = false
                var failed = false
                if let data = event.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                    let reason = data.pointee.reason.rawValue
                    let error = data.pointee.error
                    reachedEnd = reason == MPV_END_FILE_REASON_EOF.rawValue
                    failed = reason == MPV_END_FILE_REASON_ERROR.rawValue
                    if reason != MPV_END_FILE_REASON_EOF.rawValue && error != 0 {
                        let errorText = String(cString: mpv_error_string(error))
                        TopiLog.player.error(
                            "MPV end-file reason=\(reason) error=\(error) detail=\(errorText, privacy: .public)"
                        )
                    }
                }
                let hadLoaded = hasLoadedFile
                hasLoadedFile = false
                state = .idle
                if reachedEnd {
                    onPlaybackEnded?()
                } else if failed {
                    onPlaybackFailed?(hadLoaded)
                }
            case MPV_EVENT_LOG_MESSAGE:
                if let data = event.pointee.data?.assumingMemoryBound(to: mpv_event_log_message.self) {
                    let prefix = data.pointee.prefix.map { String(cString: $0) } ?? ""
                    let level = data.pointee.level.map { String(cString: $0) } ?? ""
                    let message = data.pointee.text.map { String(cString: $0) } ?? ""
                    let logMessage = "MPV [\(level)] \(prefix): \(message)"
                    if level == "error" || level == "fatal" {
                        TopiLog.player.error("\(logMessage, privacy: .public)")
                    }
                }
            case MPV_EVENT_PROPERTY_CHANGE:
                if let data = event.pointee.data?.assumingMemoryBound(to: mpv_event_property.self),
                   event.pointee.reply_userdata == 1,
                   let value = data.pointee.data?.assumingMemoryBound(to: Int32.self).pointee {
                    state = value != 0 ? .buffering : .playing
                }
            case MPV_EVENT_SHUTDOWN:
                hasLoadedFile = false
                state = .idle
            default:
                break
            }
        }
        // Paused or stopped, the position only moves with a seek or a new file, which come with events
        if standIn != nil || hadEvents || state == .playing || state == .buffering {
            updatePlaybackPosition()
            syncPresentation()
        }
        stopPollingIfIdle(hadEvents: hadEvents)
    }

    /// Polling stops a quiet second after playback stops or fails; `play` starts it again
    private func stopPollingIfIdle(hadEvents: Bool) {
        let isStopped: Bool
        switch state {
        case .idle, .failed: isStopped = true
        case .loading, .buffering, .playing, .paused: isStopped = false
        }
        guard isStopped, standIn == nil, !hadEvents else {
            idleTicks = 0
            return
        }
        idleTicks += 1
        if idleTicks >= 10 {
            stopPolling()
        }
    }

    // MARK: - Video surfaces

    /// Shows the video in `host`, unless a newer surface already shows it
    func showVideo(in host: UIView) {
        videoHosts.removeAll { $0.view == nil }
        guard !videoHosts.contains(where: { $0.view === host }) else { return }
        videoHosts.append(WeakView(view: host))
        place(in: host)
    }

    /// Hands the video back to the newest surface still asking for it
    func hideVideo(in host: UIView) {
        let wasShowing = videoView.superview === host
        videoHosts.removeAll { $0.view == nil || $0.view === host }
        if wasShowing, let previous = videoHosts.last?.view {
            place(in: previous)
        }
    }

    private func place(in host: UIView) {
        videoView.removeFromSuperview()
        videoView.frame = host.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(videoView)
    }

    // MARK: - Layer and picture in picture

    /// Keeps the layer's clock on mpv's position and pace, and picture in picture in step
    private func syncPresentation() {
        let isPlaying = standIn == nil && state == .playing
        if let timebase {
            let rate = isPlaying ? speed : 0
            let rateChanged = CMTimebaseGetRate(timebase) != rate
            if rateChanged {
                CMTimebaseSetRate(timebase, rate: rate)
            }
            let clock = CMTimebaseGetTime(timebase).seconds
            if !clock.isFinite || abs(clock - positionSeconds) > 0.5 {
                CMTimebaseSetTime(timebase, time: CMTime(seconds: positionSeconds, preferredTimescale: 1000))
            }
            if rateChanged {
                pictureInPicture.invalidatePlaybackState()
            }
        }
        guard allowsPictureInPicture else { return }
        // AVKit wants the layer on screen with a picture before it allows picture in picture
        if !pictureInPicture.isAttached, hasLoadedFile, videoView.window != nil,
           videoView.displayLayer.isReadyForDisplay {
            pictureInPicture.attach(to: videoView.displayLayer)
        }
        let startsAutomatically = allowsAutomaticPictureInPicture && isPlaying
        if pictureInPicture.startsAutomatically != startsAutomatically {
            pictureInPicture.startsAutomatically = startsAutomatically
        }
    }

    /// Restarts the hardware decoder when the layer can't show frames; after three tries it stays in software until the next file
    private func resetDecoderIfNeeded() {
        // mpv feeds the layer itself, not its renderer, so the layer's deprecated flag counts
        guard videoView.displayLayer.value(forKey: "requiresFlushToResumeDecoding") as? Bool == true,
              hasLoadedFile, decoderResets < 3 else { return }
        decoderResets += 1
        TopiLog.player.error("Video decoder stopped; starting it over (\(self.decoderResets, privacy: .public))")
        setProperty("hwdec", value: "no")
        if decoderResets < 3 {
            setProperty("hwdec", value: Self.hardwareDecoding)
        }
    }

    private func updatePlaybackPosition() {
        if standIn != nil {
            syncWithStandIn()
            return
        }
        guard let handle else { return }
        if let raw = propertyString("time-pos", handle: handle).flatMap(Double.init), raw != positionSeconds {
            positionSeconds = raw
        }
        if let raw = propertyString("duration", handle: handle).flatMap(Double.init), raw != durationSeconds {
            durationSeconds = raw
        }
    }

    private func propertyString(_ name: String, handle: OpaquePointer) -> String? {
        name.withCString { cName in
            guard let value = mpv_get_property_string(handle, cName) else { return nil }
            defer { mpv_free(UnsafeMutableRawPointer(value)) }
            return String(cString: value)
        }
    }
}

extension MpvPlayerController {
    /// What the Stats panel shows, read now; nil before mpv starts
    func stats() -> MpvStats? {
        guard let handle else { return nil }
        func string(_ name: String) -> String? {
            propertyString(name, handle: handle).flatMap { $0.isEmpty ? nil : $0 }
        }
        func number(_ name: String) -> Double? { string(name).flatMap(Double.init) }
        let hardwareDecoder = string("hwdec-current")
        return MpvStats(
            width: number("video-params/w").map(Int.init),
            height: number("video-params/h").map(Int.init),
            fps: number("estimated-vf-fps") ?? number("container-fps"),
            videoCodec: string("current-tracks/video/codec"),
            audioCodec: string("current-tracks/audio/codec"),
            hardwareDecoder: hardwareDecoder == "no" ? nil : hardwareDecoder,
            videoBitrate: number("video-bitrate"),
            audioBitrate: number("audio-bitrate"),
            bufferSeconds: number("demuxer-cache-duration"),
            downloadSpeed: number("cache-speed"),
            droppedFrames: Int((number("frame-drop-count") ?? 0) + (number("decoder-frame-drop-count") ?? 0)),
            frameCount: number("estimated-frame-number").map(Int.init)
        )
    }
}

/// A moment's playback figures from mpv, for the Stats panel
struct MpvStats {
    var width: Int?
    var height: Int?
    var fps: Double?
    var videoCodec: String?
    var audioCodec: String?
    /// "videotoolbox"; nil when decoding in software
    var hardwareDecoder: String?
    /// Bits per second
    var videoBitrate: Double?
    var audioBitrate: Double?
    /// Seconds downloaded ahead of the playhead
    var bufferSeconds: Double?
    /// Bytes per second coming in
    var downloadSpeed: Double?
    var droppedFrames: Int
    var frameCount: Int?
}

/// The view mpv draws into, whose layer is an `AVSampleBufferDisplayLayer`
final class MpvVideoView: UIView {
    override static var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }

    var displayLayer: AVSampleBufferDisplayLayer {
        unsafeDowncast(layer, to: AVSampleBufferDisplayLayer.self)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        displayLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }
}

/// Puts the one video view in the newest surface asking for it, and back in the previous one when that stops
struct MpvPlayerView: UIViewRepresentable {
    let controller: MpvPlayerController
    /// Off while another view shows the video (portrait player under fullscreen, mini player while hidden)
    var showsVideo = true

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        controller.configure()
        updateUIView(container, context: context)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if showsVideo {
            controller.showVideo(in: container)
        } else {
            controller.hideVideo(in: container)
        }
    }

    static func dismantleUIView(_ container: UIView, coordinator: MpvPlayerController) {
        coordinator.hideVideo(in: container)
    }

    func makeCoordinator() -> MpvPlayerController {
        controller
    }
}

private struct WeakView {
    weak var view: UIView?
}
