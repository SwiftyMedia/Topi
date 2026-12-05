//
//  MpvPlayerController.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import AVFAudio
import GLKit
import Libmpv
import Observation
import OpenGLES
import OSLog
import SwiftUI
import Darwin

enum MpvPlaybackState: Equatable {
    case idle
    case loading
    case buffering
    case playing
    case paused
    case failed(String)
}

/// Plays the video in mpv's place for a while: AVPlayer, for picture in
/// picture and AirPlay, which mpv's OpenGL output can't do. It never
/// reports `.failed`; it hands back instead.
@MainActor
protocol PlaybackStandIn: AnyObject {
    var state: MpvPlaybackState { get }
    var positionSeconds: Double { get }
    var durationSeconds: Double { get }
    func pause()
    func resume()
    func seek(to seconds: Double)
    func setSpeed(_ speed: Double)
}

@MainActor
@Observable
final class MpvPlayerController {
    private(set) var state: MpvPlaybackState = .idle
    private(set) var positionSeconds: Double = 0
    private(set) var durationSeconds: Double = 0

    let glContext: EAGLContext = EAGLContext(api: .openGLES2)!

    private var handle: OpaquePointer?
    private(set) var renderContext: OpaquePointer?
    private var pendingTarget: String?
    private var isConfigured = false
    private var eventTimer: Timer?
    /// Pause intent survives `configure()`: a preload that pauses before the
    /// GL view exists must still start paused once the pending target loads.
    private var wantsPaused = false
    /// Called when playback reaches the end of the file (reason `eof`).
    /// `stop()` and track switches report other reasons and don't fire this.
    var onPlaybackEnded: (() -> Void)?

    /// Has the video instead of mpv while set: the controls go to it, the
    /// state and position come from it, and mpv waits paused.
    private(set) var standIn: (any PlaybackStandIn)?

    private var hasLoadedFile = false
    private var pendingStartPosition: Double?
    private var pendingHLSBitrate: Int?
    private var pendingSubtitle: SubtitleRequest?

    private struct SubtitleRequest {
        let url: String
        let title: String?
        let language: String?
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

        setOption("vo", value: "libmpv")
        setOption("gpu-api", value: "opengl")
        setOption("hwdec", value: "no")
        setOption("audio-client-name", value: "Topi")
        setOption("terminal", value: "no")
        setOption("input-default-bindings", value: "no")
        setOption("input-cursor", value: "no")
        setOption("osd-level", value: "0")
        _ = mpv_request_log_messages(handle, "error")
        observeProperty("paused-for-cache", format: MPV_FORMAT_FLAG, id: 1)

        let initializeResult = mpv_initialize(handle)
        guard initializeResult >= 0 else {
            state = .failed("Couldn’t initialize the MPV player.")
            return
        }

        eventTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollEvents()
            }
        }

        attachRenderContext()

        if let pendingTarget {
            play(target: pendingTarget, startAt: pendingStartPosition, hlsBitrate: pendingHLSBitrate)
        }
        if wantsPaused {
            setProperty("pause", value: "yes")
        }
    }

    func attachRenderContext() {
        guard renderContext == nil, handle != nil else { return }
        guard let context = createRenderContext() else {
            state = .failed("Couldn’t create the MPV renderer.")
            return
        }
        renderContext = context
    }

    /// Creates an independent mpv render context on the same handle, used by
    /// the floating mini player so it can show live video while the full
    /// player is collapsed. Callers must pair it with `freeRenderContext`.
    func makeRenderContext() -> OpaquePointer? {
        createRenderContext()
    }

    func freeRenderContext(_ context: OpaquePointer) {
        mpv_render_context_free(context)
    }

    private func createRenderContext() -> OpaquePointer? {
        guard let handle else { return nil }
        EAGLContext.setCurrent(glContext)

        var initParams = mpv_opengl_init_params(
            get_proc_address: mpvGetProcAddress,
            get_proc_address_ctx: nil
        )
        var context: OpaquePointer?
        let result = "opengl".withCString { apiType in
            withUnsafeMutablePointer(to: &initParams) { initPointer in
                var parameters = [
                    mpv_render_param(
                        type: MPV_RENDER_PARAM_API_TYPE,
                        data: UnsafeMutableRawPointer(mutating: apiType)
                    ),
                    mpv_render_param(
                        type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS,
                        data: UnsafeMutableRawPointer(initPointer)
                    ),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                ]
                return mpv_render_context_create(&context, handle, &parameters)
            }
        }
        guard result >= 0 else {
            TopiLog.player.error("MPV renderer creation failed: \(String(cString: mpv_error_string(result)), privacy: .public)")
            return nil
        }
        return context
    }

    func render(width: Int, height: Int, framebuffer framebufferID: Int32, in context: OpaquePointer? = nil) {
        guard let renderContext = context ?? self.renderContext, width > 0, height > 0 else { return }

        let targetFramebuffer = framebufferID
        // GL_RGBA8 (0x8058) matches the GLKView's RGBA8888 drawable; passing 0
        // made libmpv query an invalid enum on some drivers (INVALID_ENUM).
        var framebuffer = mpv_opengl_fbo(
            fbo: targetFramebuffer,
            w: Int32(width),
            h: Int32(height),
            internal_format: 0x8058
        )
        var flipY: Int32 = 1
        withUnsafeMutablePointer(to: &framebuffer) { framebufferPointer in
            withUnsafeMutablePointer(to: &flipY) { flipPointer in
                var parameters = [
                    mpv_render_param(
                        type: MPV_RENDER_PARAM_OPENGL_FBO,
                        data: UnsafeMutableRawPointer(framebufferPointer)
                    ),
                    mpv_render_param(
                        type: MPV_RENDER_PARAM_FLIP_Y,
                        data: UnsafeMutableRawPointer(flipPointer)
                    ),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil)
                ]
                let updateFlags = mpv_render_context_update(renderContext)
                let renderResult = mpv_render_context_render(renderContext, &parameters)
                if renderResult < 0 {
                    TopiLog.player.error(
                        "MPV render failed size=\(width)x\(height) fbo=\(targetFramebuffer) flags=\(updateFlags) result=\(renderResult)"
                    )
                }
                mpv_render_context_report_swap(renderContext)
            }
        }
        pollEvents()
    }

    func play(url: URL) {
        play(target: url.absoluteString)
    }

    /// - Parameter hlsBitrate: For HLS multivariant playlists (live streams), the bandwidth
    ///   of the variant to play; nil lets mpv take the best one.
    func play(target: String, startAt: Double? = nil, hlsBitrate: Int? = nil) {
        pendingTarget = target
        pendingStartPosition = startAt
        pendingHLSBitrate = hlsBitrate
        hasLoadedFile = false
        guard let handle else {
            state = standIn?.state ?? .loading
            return
        }

        state = standIn?.state ?? .loading
        // mpv picks the highest variant at or under this rate. +1 so the
        // exact variant still qualifies if the comparison is strict.
        setProperty("hls-bitrate", value: hlsBitrate.map { String($0 + 1) } ?? "max")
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
        if let standIn {
            standIn.resume()
            state = .playing
            return
        }
        wantsPaused = false
        setProperty("pause", value: "no")
        state = .playing
    }

    // MARK: - Stand-in

    /// `standIn` takes over the video: mpv pauses where it is, and the
    /// controls go to the stand-in until `takeBack`.
    func handOff(to standIn: any PlaybackStandIn) {
        setProperty("pause", value: "yes")
        self.standIn = standIn
        syncWithStandIn()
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
        state = standIn.state
        positionSeconds = standIn.positionSeconds
        if standIn.durationSeconds > 0 {
            durationSeconds = standIn.durationSeconds
        }
    }

    /// Loop the current file (Shorts). `loop-file=inf` repeats until stopped.
    func setLooping(_ enabled: Bool) {
        setProperty("loop-file", value: enabled ? "inf" : "no")
    }

    /// Crops the picture to fill the view (pinch to zoom) instead of
    /// letterboxing it.
    func setZoomToFill(_ fill: Bool) {
        setProperty("panscan", value: fill ? "1" : "0")
    }

    /// Playback rate. mpv accepts 0.25–3.0 for normal audio/video playback.
    func setSpeed(_ speed: Double) {
        let clamped = min(max(speed, 0.25), 3)
        setProperty("speed", value: String(format: "%.2f", clamped))
        standIn?.setSpeed(clamped)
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

    private func pollEvents() {
        updatePlaybackPosition()
        guard let handle else { return }
        while let event = mpv_wait_event(handle, 0), event.pointee.event_id != MPV_EVENT_NONE {
            switch event.pointee.event_id {
            case MPV_EVENT_START_FILE:
                hasLoadedFile = false
                state = .loading
            case MPV_EVENT_FILE_LOADED:
                hasLoadedFile = true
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
                if let data = event.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self) {
                    let reason = data.pointee.reason.rawValue
                    let error = data.pointee.error
                    reachedEnd = reason == MPV_END_FILE_REASON_EOF.rawValue
                    if reason != MPV_END_FILE_REASON_EOF.rawValue && error != 0 {
                        let errorText = String(cString: mpv_error_string(error))
                        TopiLog.player.error(
                            "MPV end-file reason=\(reason) error=\(error) detail=\(errorText, privacy: .public)"
                        )
                    }
                }
                hasLoadedFile = false
                state = .idle
                if reachedEnd {
                    onPlaybackEnded?()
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
        syncWithStandIn()
    }

    private func updatePlaybackPosition() {
        if standIn != nil {
            syncWithStandIn()
            return
        }
        guard let handle else { return }
        if let raw = propertyString("time-pos", handle: handle).flatMap(Double.init) {
            positionSeconds = raw
        }
        if let raw = propertyString("duration", handle: handle).flatMap(Double.init) {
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

private let mpvGetProcAddress: @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer? = { _, name in
    guard let name else { return nil }
    return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)
}

struct MpvPlayerView: UIViewRepresentable {
    let controller: MpvPlayerController
    /// Off while another view shows the video (the portrait player under
    /// fullscreen): the last frame stays up for when it's back.
    var isRendering = true

    func makeUIView(context: Context) -> MpvGLView {
        let view = MpvGLView(controller: controller)
        if let glContext = view.context as EAGLContext? {
            EAGLContext.setCurrent(glContext)
        }
        controller.configure()
        controller.attachRenderContext()
        view.isRendering = isRendering
        return view
    }

    func updateUIView(_ view: MpvGLView, context: Context) {
        view.isRendering = isRendering
    }
}

/// A GLKView that renders the controller into its own drawable using an
/// optional dedicated render context (used by the floating mini player).
struct MiniMpvPlayerView: UIViewRepresentable {
    let controller: MpvPlayerController
    /// Off while the mini player is hidden: the last frame stays up for
    /// when it shows again.
    var isRendering = true

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> MpvGLView {
        let view = MpvGLView(controller: controller)
        if let glContext = view.context as EAGLContext? {
            EAGLContext.setCurrent(glContext)
        }
        controller.configure()
        view.renderContextOverride = controller.makeRenderContext()
        view.isRendering = isRendering
        return view
    }

    func updateUIView(_ view: MpvGLView, context: Context) {
        view.isRendering = isRendering
    }

    static func dismantleUIView(_ view: MpvGLView, coordinator: Coordinator) {
        if let renderContext = view.renderContextOverride {
            view.renderContextOverride = nil
            coordinator.controller.freeRenderContext(renderContext)
        }
    }

    final class Coordinator {
        let controller: MpvPlayerController
        init(controller: MpvPlayerController) {
            self.controller = controller
        }
    }
}

final class MpvGLView: GLKView, GLKViewDelegate {
    private let controller: MpvPlayerController
    private var displayLink: CADisplayLink?
    /// When set, frames render through this dedicated mpv render context
    /// instead of the controller's primary one.
    var renderContextOverride: OpaquePointer?
    /// Pauses drawing; whatever was last drawn stays on screen.
    var isRendering = true {
        didSet { displayLink?.isPaused = !isRendering }
    }

    init(controller: MpvPlayerController) {
        self.controller = controller
        super.init(frame: .zero, context: controller.glContext)
        delegate = self
        enableSetNeedsDisplay = false
        drawableColorFormat = .RGBA8888
        displayLink = CADisplayLink(target: self, selector: #selector(renderFrame))
        displayLink?.add(to: .main, forMode: .common)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.windowScene?.screen.nativeScale ?? traitCollection.displayScale
        if scale > 0 {
            contentScaleFactor = scale
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        displayLink?.invalidate()
    }

    @objc private func renderFrame() {
        display()
    }

    func glkView(_ view: GLKView, drawIn rect: CGRect) {
        guard let context = view.context as EAGLContext? else { return }
        EAGLContext.setCurrent(context)
        var framebuffer: Int32 = 0
        glGetIntegerv(GLenum(GL_FRAMEBUFFER_BINDING), &framebuffer)
        controller.render(
            width: Int(view.drawableWidth),
            height: Int(view.drawableHeight),
            framebuffer: framebuffer,
            in: renderContextOverride
        )
    }
}
