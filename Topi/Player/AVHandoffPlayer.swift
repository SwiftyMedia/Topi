//
//  AVHandoffPlayer.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import AVFoundation
import AVKit
import Observation
import OSLog
import SwiftUI
import UIKit

/// Plays the current video with AVPlayer where mpv can't: in picture in
/// picture and on an AirPlay screen. mpv draws with OpenGL, which neither
/// supports, so AVPlayer takes over at the same spot with the video's HLS
/// stream and hands back when done. Meanwhile `MpvPlayerController`
/// forwards its controls here (see `PlaybackStandIn`).
@MainActor
@Observable
final class AVHandoffPlayer: NSObject, PlaybackStandIn {
    enum Purpose: Equatable {
        case pictureInPicture
        case airPlay
    }

    /// Why AVPlayer has the video; nil while mpv does.
    var purpose: Purpose?
    /// What it's getting the stream ready for, before taking over.
    var preparing: Purpose?
    /// The video whose stream is loaded.
    private(set) var videoId: String?
    private(set) var isPictureInPictureActive = false
    /// The video is showing on an AirPlay screen instead of this one.
    private(set) var isExternalPlaybackActive = false
    /// The AirPlay device's name while the video is on it.
    private(set) var externalDeviceName: String?
    private(set) var state: MpvPlaybackState = .idle
    private(set) var positionSeconds: Double = 0
    private(set) var durationSeconds: Double = 0

    var isActive: Bool { purpose != nil }

    var isPreparing: Bool { preparing != nil }

    var supportsPictureInPicture: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    var isPlaying: Bool {
        player.timeControlStatus != .paused
    }

    /// Exact, unlike `positionSeconds`, which updates four times a second.
    var currentPosition: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : positionSeconds
    }

    /// Picture in picture is available and the video isn't on an AirPlay
    /// screen (which rules it out).
    var canStartPictureInPicture: Bool {
        supportsPictureInPicture && !isExternalPlaybackActive
    }

    @ObservationIgnored var onPlaybackEnded: (() -> Void)?
    /// The stream stopped working; mpv should take over.
    @ObservationIgnored var onFailure: (() -> Void)?
    /// Picture in picture closed. `restored`: through its button back to
    /// the app, rather than its close button.
    @ObservationIgnored var onPictureInPictureEnded: ((_ restored: Bool) -> Void)?
    /// The picture-in-picture window's return button: show the player.
    @ObservationIgnored var onRestoreUserInterface: (() -> Void)?

    @ObservationIgnored let player = AVPlayer()
    /// One for the app's lifetime, moved into whichever player view is on
    /// screen, so picture in picture keeps its source layer.
    @ObservationIgnored let videoView = PlayerLayerView()
    @ObservationIgnored private var pictureInPicture: AVPictureInPictureController?
    @ObservationIgnored private var playerObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var restoredFromPictureInPicture = false
    @ObservationIgnored private var speed: Float = 1

    override init() {
        super.init()
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        videoView.playerLayer.player = player
        videoView.playerLayer.videoGravity = .resizeAspect
        playerObservations = [
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshState() }
            },
            player.observe(\.isExternalPlaybackActive) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshState() }
            }
        ]
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.refreshTime(time) }
        }
    }

    // MARK: - Loading

    /// Loads a video's HLS stream, paused at `position` (where the stream
    /// starts, or the live edge, when nil). False when it didn't become
    /// playable or another load replaced it.
    func load(url: URL, videoId: String, at position: Double?) async -> Bool {
        let item = AVPlayerItem(url: url)
        replaceItem(with: item)
        self.videoId = videoId
        state = .loading
        positionSeconds = position ?? 0
        durationSeconds = 0
        let deadline = Date().addingTimeInterval(15)
        while item.status == .unknown, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard item.status == .readyToPlay, player.currentItem === item, !Task.isCancelled else {
            if let error = item.error {
                TopiLog.player.error("AVPlayer stream failed: \(error.localizedDescription, privacy: .public)")
            }
            return false
        }
        if let position, position > 0 {
            await seekExactly(to: position)
        }
        refreshTime(player.currentTime())
        refreshState()
        return player.currentItem === item
    }

    /// Back to idle, once mpv has the video again.
    func reset() {
        purpose = nil
        player.pause()
        replaceItem(with: nil)
        videoId = nil
        state = .idle
        positionSeconds = 0
        durationSeconds = 0
    }

    func seekExactly(to seconds: Double) async {
        _ = await player.seek(
            to: CMTime(seconds: max(seconds, 0), preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
        refreshTime(player.currentTime())
    }

    private func replaceItem(with item: AVPlayerItem?) {
        itemObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player.replaceCurrentItem(with: item)
        guard let item else { return }
        itemObservation = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor [weak self] in
                guard let self, self.player.currentItem === item, self.isActive else { return }
                TopiLog.player.error("AVPlayer item failed: \(item.error?.localizedDescription ?? "", privacy: .public)")
                self.onFailure?()
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                self.onPlaybackEnded?()
            }
        }
    }

    // MARK: - Picture in picture

    /// Starts picture in picture once the system allows it (the layer must
    /// be on screen with a playable item). False if it never did.
    func startPictureInPicture() async -> Bool {
        guard let pictureInPicture = pictureInPictureController() else { return false }
        let deadline = Date().addingTimeInterval(3)
        while !pictureInPicture.isPictureInPicturePossible, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard pictureInPicture.isPictureInPicturePossible else { return false }
        pictureInPicture.startPictureInPicture()
        return true
    }

    func stopPictureInPicture() {
        pictureInPicture?.stopPictureInPicture()
    }

    /// Lets the system open picture in picture by itself as the app goes to
    /// the background, if AVPlayer is playing then.
    func setAutomaticPictureInPicture(_ enabled: Bool) {
        if enabled {
            pictureInPictureController()?.canStartPictureInPictureAutomaticallyFromInline = true
        } else {
            pictureInPicture?.canStartPictureInPictureAutomaticallyFromInline = false
        }
    }

    /// Made on first use: created before the audio session is set up, it
    /// can come out unusable.
    private func pictureInPictureController() -> AVPictureInPictureController? {
        if let pictureInPicture {
            return pictureInPicture
        }
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: videoView.playerLayer) else { return nil }
        controller.delegate = self
        pictureInPicture = controller
        return controller
    }

    // MARK: - PlaybackStandIn

    func pause() {
        player.pause()
        refreshState()
    }

    func resume() {
        player.playImmediately(atRate: speed)
        refreshState()
    }

    func seek(to seconds: Double) {
        Task { await seekExactly(to: seconds) }
    }

    func setSpeed(_ speed: Double) {
        self.speed = Float(min(max(speed, 0.25), 3))
        player.defaultRate = self.speed
        if player.rate != 0 {
            player.rate = self.speed
        }
    }

    // MARK: - State

    private func refreshState() {
        switch player.timeControlStatus {
        case .playing:
            state = .playing
        case .waitingToPlayAtSpecifiedRate:
            state = .buffering
        case .paused:
            state = player.currentItem == nil ? .idle : (player.currentItem?.status == .readyToPlay ? .paused : .loading)
        @unknown default:
            break
        }
        isExternalPlaybackActive = player.isExternalPlaybackActive
        externalDeviceName = isExternalPlaybackActive
            ? AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.portName
            : nil
    }

    private func refreshTime(_ time: CMTime) {
        let seconds = time.seconds
        if seconds.isFinite {
            positionSeconds = max(seconds, 0)
        }
        if let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
            durationSeconds = duration
        }
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension AVHandoffPlayer: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isPictureInPictureActive = true
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        TopiLog.player.error("Picture in picture failed to start: \(error.localizedDescription, privacy: .public)")
        isPictureInPictureActive = false
        onPictureInPictureEnded?(false)
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        restoredFromPictureInPicture = true
        onRestoreUserInterface?()
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isPictureInPictureActive = false
        let restored = restoredFromPictureInPicture
        restoredFromPictureInPicture = false
        onPictureInPictureEnded?(restored)
    }
}

// MARK: - Views

/// A view whose layer is an `AVPlayerLayer`.
final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        unsafeDowncast(layer, to: AVPlayerLayer.self)
    }
}

/// Shows the handoff player's video. Its one video view moves into
/// whichever player surface is on screen.
struct HandoffVideoView: UIViewRepresentable {
    let handoff: AVHandoffPlayer

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        adopt(into: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if handoff.videoView.superview !== container {
            adopt(into: container)
        }
    }

    private func adopt(into container: UIView) {
        let videoView = handoff.videoView
        videoView.removeFromSuperview()
        videoView.frame = container.bounds
        videoView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(videoView)
    }
}

/// The system AirPlay button, which lists screens first.
struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = .white
        picker.activeTintColor = .systemBlue
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {}
}

/// Stands in for the video while it plays in picture in picture or on an
/// AirPlay screen.
struct HandoffPlaceholder: View {
    let handoff: AVHandoffPlayer

    var body: some View {
        if handoff.isPictureInPictureActive {
            placeholder("pip", "Playing in picture in picture")
        } else if handoff.isExternalPlaybackActive {
            placeholder("airplayvideo", handoff.externalDeviceName.map { "Playing on \($0)" } ?? "Playing on AirPlay")
        }
    }

    private func placeholder(_ systemImage: String, _ text: String) -> some View {
        ZStack {
            Color.black
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.largeTitle)
                Text(text)
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
    }
}
