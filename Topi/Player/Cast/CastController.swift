//
//  CastController.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import GoogleCast
import Observation
import OSLog
import SwiftUI
import SwiftyTube

/// A video as the Cast device gets it
struct CastMedia {
    /// DASH over YouTube's MP4 files for videos, one MP4 that has both, or HLS for live streams
    nonisolated enum Format: Sendable {
        case dash
        case mp4
        case hls(separateAudio: Bool)
    }

    let videoId: String
    /// The manifest or file through the local relay; see `CastStreamProxy`
    let url: URL
    let isLive: Bool
    let format: Format
    let title: String
    let channel: String?
    let thumbnailURL: URL?
    let duration: Double?
    /// The video's caption tracks, each with the URL the device fetches it from
    var captions: [(track: YouTubeCaptionTrack, url: URL)] = []
    /// The captions on in Topi, which the device starts with
    var selectedCaption: YouTubeCaptionTrack?
}

/// Google Cast: plays the current video on a Cast device, standing in for mpv while it does
@MainActor
@Observable
final class CastController: NSObject, PlaybackStandIn {
    static let shared = CastController()

    private(set) var isConnected = false
    /// The device has the video: the player's controls go to it and mpv waits paused
    var isActive = false
    private(set) var deviceName: String?
    /// Why the last video went back to the phone, shown in the Cast menu
    private(set) var lastError: String?
    private(set) var state: MpvPlaybackState = .idle
    private(set) var durationSeconds: Double = 0

    /// The session started; the player hands its video over
    @ObservationIgnored var onSessionStarted: (() -> Void)?
    /// The session ended; the phone carries on from `position`, playing if the device was
    @ObservationIgnored var onSessionEnded: ((_ position: Double?, _ wasPlaying: Bool) -> Void)?
    @ObservationIgnored var onPlaybackEnded: (() -> Void)?
    @ObservationIgnored var onFailure: (() -> Void)?
    /// Resolves and loads the player's current video here
    @ObservationIgnored var loadTask: Task<Void, Never>?

    /// Video the device has, from its status (contentID carries the videoId)
    @ObservationIgnored private(set) var videoId: String?
    @ObservationIgnored private var client: GCKRemoteMediaClient?
    /// Video being loaded, so the old one's status meanwhile isn't read as this one's
    @ObservationIgnored private var loadingVideoId: String?
    @ObservationIgnored private var isLiveMedia = false
    /// Where the device was last seen, for when it has nothing to report
    @ObservationIgnored private var lastPosition: Double = 0
    /// A seek the device hasn't reported yet, so the seek bar doesn't jump back meanwhile
    @ObservationIgnored private var pendingSeek: (target: Double, deadline: Date)?
    @ObservationIgnored private var speed: Float = 1
    /// Caption tracks the device's video was loaded with; track ids are their place plus one
    @ObservationIgnored private var loadedCaptions: [YouTubeCaptionTrack] = []
    /// The last load sent, told apart from caption changes in the request callbacks
    @ObservationIgnored private var loadRequest: GCKRequest?
    @ObservationIgnored private var captionRequest: GCKRequest?
    /// A correction is on its way, so status updates before it lands don't send it again
    @ObservationIgnored private var captionFixPending = false
    /// The caption track ids Topi wants on (none for off), which the device must not override
    @ObservationIgnored private var wantedCaptions: [Int] = []
    /// Corrections left for the video loading; the device carries the last video's captions over by itself
    @ObservationIgnored private var captionFixesLeft = 0
    @ObservationIgnored private var wasPlaying = false

    /// Set once Google Cast is picked, so later launches look for devices straight away
    private static let usedKey = "cast.hasUsedGoogleCast"

    override private init() {
        super.init()
    }

    /// Sets up the SDK; discovery, which asks for local network access, waits until Google Cast is first picked
    static func configure() {
        let criteria = GCKDiscoveryCriteria(applicationID: kGCKDefaultMediaReceiverApplicationID)
        let options = GCKCastOptions(discoveryCriteria: criteria)
        options.disableDiscoveryAutostart = true
        options.startDiscoveryAfterFirstTapOnCastButton = false
        options.stopReceiverApplicationWhenEndingSession = true
        GCKCastContext.setSharedInstanceWith(options)
        // The device list's Cancel and other buttons in Topi's accent instead of system blue
        GCKUIStyle.sharedInstance().castViews.deviceControl.buttonTextColor = UIColor(TopiTheme.accent)
        GCKUIStyle.sharedInstance().apply()
        let context = GCKCastContext.sharedInstance()
        context.sessionManager.add(shared)
        if UserDefaults.standard.bool(forKey: usedKey) {
            context.discoveryManager.startDiscovery()
        }
    }

    /// Opens the Cast device list (or the connected device's controls)
    func presentPicker() {
        UserDefaults.standard.set(true, forKey: Self.usedKey)
        let context = GCKCastContext.sharedInstance()
        if !context.discoveryManager.discoveryActive {
            context.discoveryManager.startDiscovery()
        }
        context.presentCastDialog()
    }

    /// The connected device's IPv4 address, so the stream is served on its network
    var deviceAddress: String? {
        GCKCastContext.sharedInstance().sessionManager.currentCastSession?.device.networkAddress.ipAddress
    }

    // MARK: - Playback

    /// Plays `media` on the device from `startAt` (the live edge for live streams)
    func load(_ media: CastMedia, startAt: Double?, autoplay: Bool, speed: Double) {
        guard let client else { return }
        lastError = nil
        loadingVideoId = media.videoId
        videoId = media.videoId
        isLiveMedia = media.isLive
        lastPosition = startAt ?? 0
        pendingSeek = nil
        durationSeconds = media.duration ?? 0
        state = .loading
        self.speed = Self.castRate(speed)

        let metadata = GCKMediaMetadata(metadataType: .movie)
        metadata.setString(media.title, forKey: kGCKMetadataKeyTitle)
        if let channel = media.channel {
            metadata.setString(channel, forKey: kGCKMetadataKeySubtitle)
        }
        if let thumbnail = media.thumbnailURL {
            metadata.addImage(GCKImage(url: thumbnail, width: 1280, height: 720))
        }
        let info = GCKMediaInformationBuilder(contentURL: media.url)
        // contentID carries the videoId, so status updates say which video is on
        info.contentID = media.videoId
        info.streamType = media.isLive ? .live : .buffered
        switch media.format {
        case .dash:
            info.contentType = "application/dash+xml"
        case .mp4:
            info.contentType = "video/mp4"
        case .hls(let separateAudio):
            info.contentType = "application/x-mpegURL"
            info.hlsSegmentFormat = separateAudio ? .AAC : .TS
            info.hlsVideoSegmentFormat = .MPEG2_TS
        }
        info.metadata = metadata
        if let duration = media.duration, !media.isLive {
            info.streamDuration = duration
        }
        info.mediaTracks = media.captions.enumerated().compactMap { index, caption in
            GCKMediaTrack(
                identifier: index + 1,
                contentIdentifier: caption.url.absoluteString,
                contentType: "text/vtt",
                type: .text,
                textSubtype: .subtitles,
                name: caption.track.name,
                languageCode: caption.track.languageCode,
                customData: nil
            )
        }
        info.textTrackStyle = Self.captionStyle
        loadedCaptions = media.captions.map(\.track)
        let request = GCKMediaLoadRequestDataBuilder()
        request.mediaInformation = info.build()
        // Always said, as an empty list for off, or the device picks the last video's language again
        wantedCaptions = media.selectedCaption.flatMap { loadedCaptions.firstIndex(of: $0) }.map { [$0 + 1] } ?? []
        captionFixesLeft = 3
        request.activeTrackIDs = wantedCaptions.map { NSNumber(value: $0) }
        request.autoplay = NSNumber(value: autoplay)
        if let startAt, !media.isLive {
            request.startTime = startAt
        }
        if !media.isLive {
            request.playbackRate = self.speed
        }
        loadRequest = client.loadMedia(with: request.build())
        loadRequest?.delegate = self
    }

    /// Stops what the device plays, keeping the session (the player closed)
    func stopMedia() {
        loadingVideoId = nil
        videoId = nil
        state = .idle
        guard client?.mediaStatus?.mediaInformation != nil else { return }
        client?.stop()
    }

    /// Shows `track` on the device, or no captions; false when its video wasn't loaded with that track
    func showCaptions(_ track: YouTubeCaptionTrack?) -> Bool {
        guard let client, client.mediaStatus?.mediaInformation != nil else { return true }
        var ids: [NSNumber] = []
        if let track {
            guard let index = loadedCaptions.firstIndex(of: track) else { return false }
            ids = [NSNumber(value: index + 1)]
        }
        wantedCaptions = ids.map(\.intValue)
        captionRequest = client.setActiveTrackIDs(ids)
        captionRequest?.delegate = self
        return true
    }

    /// As mpv draws captions in Topi: white with a black outline and no box
    private static var captionStyle: GCKMediaTextTrackStyle {
        let style = GCKMediaTextTrackStyle.createDefault()
        style.foregroundColor = GCKColor(cssString: "#FFFFFFFF")
        style.backgroundColor = GCKColor(cssString: "#00000000")
        style.edgeType = .outline
        style.edgeColor = GCKColor(cssString: "#000000FF")
        style.windowType = .none
        style.windowColor = GCKColor(cssString: "#00000000")
        style.fontGenericFamily = .sansSerif
        return style
    }

    /// The default receiver plays at 0.5–2×
    private static func castRate(_ speed: Double) -> Float {
        Float(min(max(speed, 0.5), 2))
    }

    // MARK: - PlaybackStandIn

    var positionSeconds: Double {
        if let pendingSeek, pendingSeek.deadline > .now { return pendingSeek.target }
        guard let client, loadingVideoId == nil, client.mediaStatus?.mediaInformation != nil,
              state != .idle else { return lastPosition }
        let position = client.approximateStreamPosition()
        return position.isFinite ? position : lastPosition
    }

    func pause() {
        client?.pause()
        if state != .idle { state = .paused }
    }

    func resume() {
        client?.play()
        if state != .idle { state = .playing }
    }

    func seek(to seconds: Double) {
        guard let client, !isLiveMedia else { return }
        lastPosition = seconds
        pendingSeek = (seconds, Date.now.addingTimeInterval(2))
        let options = GCKMediaSeekOptions()
        options.interval = seconds
        options.resumeState = .unchanged
        client.seek(with: options)
    }

    func setSpeed(_ speed: Double) {
        self.speed = Self.castRate(speed)
        guard !isLiveMedia, client?.mediaStatus?.mediaInformation != nil else { return }
        client?.setPlaybackRate(self.speed)
    }

    /// The device keeps its own volume
    func setVolumeGain(_ decibels: Double) {}

    // MARK: - Session

    private func attach(_ session: GCKCastSession) {
        client?.remove(self)
        client = session.remoteMediaClient
        client?.add(self)
        deviceName = session.device.friendlyName
        isConnected = true
    }

    private func detach() {
        guard isConnected else { return }
        let position = isLiveMedia ? nil : lastPosition
        let playing = wasPlaying
        let hadVideo = isActive
        client?.remove(self)
        client = nil
        isConnected = false
        deviceName = nil
        videoId = nil
        loadingVideoId = nil
        pendingSeek = nil
        state = .idle
        if hadVideo {
            onSessionEnded?(position, playing)
        }
    }

    /// Notes where the device is, for handing back
    private func remember(_ client: GCKRemoteMediaClient) {
        guard loadingVideoId == nil, let status = client.mediaStatus, status.mediaInformation != nil else { return }
        let position = client.approximateStreamPosition()
        if position.isFinite, position > 0 { lastPosition = position }
        wasPlaying = status.playerState == .playing || status.playerState == .buffering
    }

    fileprivate func failed(_ message: String) {
        TopiLog.player.error("Cast: \(message, privacy: .public)")
        lastError = "Couldn’t play on \(deviceName ?? "the Cast device")"
        loadingVideoId = nil
        state = .idle
        onFailure?()
    }
}

extension CastController: @preconcurrency GCKSessionManagerListener {
    func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKCastSession) {
        attach(session)
        onSessionStarted?()
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didResumeCastSession session: GCKCastSession) {
        attach(session)
        onSessionStarted?()
    }

    func sessionManager(_ sessionManager: GCKSessionManager, willEnd session: GCKCastSession) {
        if let client = session.remoteMediaClient {
            remember(client)
        }
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKCastSession, withError error: (any Error)?) {
        if let error {
            TopiLog.player.error("Cast session ended: \(error.localizedDescription, privacy: .public)")
        }
        detach()
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKCastSession, withError error: any Error) {
        TopiLog.player.error("Cast session failed to start: \(error.localizedDescription, privacy: .public)")
        lastError = "Couldn’t connect to \(session.device.friendlyName ?? "the Cast device")"
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didSuspend session: GCKCastSession, with reason: GCKConnectionSuspendReason) {
        TopiLog.player.warning("Cast session suspended, reason \(reason.rawValue)")
    }
}

extension CastController {
    /// Puts the captions back to Topi's choice if the device changed them while the video loaded
    private func keepCaptions(as status: GCKMediaStatus, on client: GCKRemoteMediaClient) {
        guard captionFixesLeft > 0, !captionFixPending, status.mediaInformation != nil else { return }
        let active = (status.activeTrackIDs ?? []).map(\.intValue)
        if active == wantedCaptions {
            if status.playerState == .playing { captionFixesLeft = 0 }
            return
        }
        captionFixesLeft -= 1
        captionFixPending = true
        captionRequest = client.setActiveTrackIDs(wantedCaptions.map { NSNumber(value: $0) })
        captionRequest?.delegate = self
    }
}

extension CastController: @preconcurrency GCKRemoteMediaClientListener {
    func remoteMediaClient(_ client: GCKRemoteMediaClient, didUpdate mediaStatus: GCKMediaStatus?) {
        guard let status = mediaStatus, isActive else { return }
        let contentID = status.mediaInformation?.contentID
        switch status.playerState {
        case .playing, .paused, .buffering, .loading:
            if let contentID, contentID == loadingVideoId { loadingVideoId = nil }
            // Still the video before the one loading
            guard loadingVideoId == nil, contentID == nil || contentID == videoId else { return }
            keepCaptions(as: status, on: client)
            pendingSeek = nil
            switch status.playerState {
            case .playing: state = .playing
            case .paused: state = .paused
            case .loading: state = .loading
            default: state = .buffering
            }
            let duration = status.mediaInformation?.streamDuration ?? 0
            if duration.isFinite, duration > 0 { durationSeconds = duration }
            remember(client)
        case .idle:
            if status.idleReason == .error {
                failed("the device couldn’t play \(videoId ?? "the video")")
                return
            }
            // Idle while a load is in flight is the old video stopping
            guard loadingVideoId == nil else { return }
            state = .idle
            if status.idleReason == .finished {
                onPlaybackEnded?()
            }
        default:
            break
        }
    }
}

extension CastController: @preconcurrency GCKRequestDelegate {
    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        guard request === loadRequest else {
            captionFixPending = false
            TopiLog.player.error("Cast captions failed: \(error.code) \(error.localizedDescription, privacy: .public)")
            return
        }
        failed("load failed: \(error.code) \(error.localizedDescription) \(error.userInfo)")
    }

    func requestDidComplete(_ request: GCKRequest) {
        if request !== loadRequest { captionFixPending = false }
    }

    func request(_ request: GCKRequest, didAbortWith abortReason: GCKRequestAbortReason) {
        if request !== loadRequest { captionFixPending = false }
    }
}
