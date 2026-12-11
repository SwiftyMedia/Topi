//
//  MpvPictureInPicture.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import AVKit
import CoreMedia
import Observation
import OSLog

/// Picture in picture from mpv's display layer: frames on screen carry on in the window, nothing loads first
@MainActor
@Observable
final class MpvPictureInPicture: NSObject {
    /// Asked once: AVKit can be slow to answer
    static let isSupported = AVPictureInPictureController.isPictureInPictureSupported()

    private(set) var isActive = false

    /// Lets the window open by itself as the app goes to the background
    var startsAutomatically = false {
        didSet {
            guard startsAutomatically != oldValue else { return }
            controller?.canStartPictureInPictureAutomaticallyFromInline = startsAutomatically
        }
    }

    // What the window shows and asks of the player
    @ObservationIgnored var isPaused: () -> Bool = { true }
    @ObservationIgnored var timeRange: () -> CMTimeRange = { .invalid }
    @ObservationIgnored var onSetPlaying: ((Bool) -> Void)?
    @ObservationIgnored var onSkip: ((Double) -> Void)?
    /// The window's return button: show the player
    @ObservationIgnored var onRestoreUserInterface: (() -> Void)?
    /// The window closed; `restored` means through its return button, not its close button; not called if it never opened
    @ObservationIgnored var onEnded: ((_ restored: Bool) -> Void)?

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var restored = false

    var isAttached: Bool { controller != nil }

    /// Made once the layer shows video: AVKit won't allow picture in picture for an empty one
    func attach(to layer: AVSampleBufferDisplayLayer) {
        guard controller == nil, Self.isSupported else { return }
        let controller = AVPictureInPictureController(
            contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        )
        controller.delegate = self
        controller.requiresLinearPlayback = false
        controller.canStartPictureInPictureAutomaticallyFromInline = startsAutomatically
        self.controller = controller
    }

    func stop() {
        controller?.stopPictureInPicture()
    }

    /// The window rereads play/pause and the time range
    func invalidatePlaybackState() {
        guard isActive else { return }
        controller?.invalidatePlaybackState()
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension MpvPictureInPicture: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isActive = true
        // The time range isn't always asked for as it starts
        controller.invalidatePlaybackState()
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        TopiLog.player.error("Picture in picture failed to start: \(error.localizedDescription, privacy: .public)")
        // Nothing was closed: playback carries on as it was, in the background too
        isActive = false
        restored = false
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        restored = true
        onRestoreUserInterface?()
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        isActive = false
        let restored = restored
        self.restored = false
        onEnded?(restored)
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension MpvPictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        onSetPlaying?(playing)
        controller.invalidatePlaybackState()
    }

    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        timeRange()
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        isPaused()
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {}

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping () -> Void
    ) {
        onSkip?(skipInterval.seconds)
        completionHandler()
    }
}
