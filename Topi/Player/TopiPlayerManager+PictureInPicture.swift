//
//  TopiPlayerManager+PictureInPicture.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import AVFoundation
import Foundation
import OSLog
import SwiftUI
import SwiftyTube

// MARK: - Picture in picture and AirPlay

extension TopiPlayerManager {
    /// The video can go into picture in picture: showing, not audio alone, and not on an AirPlay screen or Cast device
    private var isPictureInPictureEligible: Bool {
        streamTarget != nil && !isAudioOnly && !handoff.isActive && !handoff.isPreparing && !cast.isActive
    }

    /// Leaving the app mid-video opens picture in picture by itself, like YouTube, when the video can go there
    func refreshPictureInPicture() {
        player.allowsAutomaticPictureInPicture = isPictureInPictureEligible
    }

    func setUpPictureInPicture() {
        player.allowsPictureInPicture = true
        let pictureInPicture = player.pictureInPicture
        pictureInPicture.onSetPlaying = { [weak self] playing in
            guard let self else { return }
            if playing {
                self.player.resume()
            } else {
                self.player.pause()
                self.saveCurrentProgress()
            }
            self.updateNowPlaying()
        }
        pictureInPicture.onSkip = { [weak self] seconds in
            self?.skip(by: seconds)
        }
        pictureInPicture.onRestoreUserInterface = { [weak self] in
            self?.isExpanded = true
        }
        pictureInPicture.onEnded = { [weak self] restored in
            // Closing the window in the background stops playback, as elsewhere; returning carries on
            guard let self, !restored, UIApplication.shared.applicationState != .active,
                  self.isPlayingNow else { return }
            self.player.pause()
            self.saveCurrentProgress()
            self.updateNowPlaying()
        }
    }

    func setUpHandoff() {
        guard audioRouteTask == nil else { return }
        handoff.onPlaybackEnded = { [weak self] in
            self?.autoplayNextIfNeeded()
        }
        handoff.onFailure = { [weak self] in
            self?.takeBackFromHandoff(playing: true)
        }
        audioRouteTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                self?.followAudioRoute()
            }
        }
    }

    private var isAirPlayRouteActive: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// AirPlay hands the video to AVPlayer, which can put it on the screen
    /// (mpv would send the sound alone); leaving AirPlay hands it back.
    /// Audio-only playback stays with mpv.
    private func followAudioRoute() {
        if isAirPlayRouteActive {
            guard !handoff.isActive, !handoff.isPreparing, !isAudioOnly, !cast.isActive, streamTarget != nil else { return }
            handoffTask?.cancel()
            handoffTask = Task { [weak self] in
                _ = await self?.handOff()
            }
        } else if handoff.isActive {
            takeBackFromHandoff()
        }
    }

    /// A stream started in mpv; AVPlayer takes it too if it had the last video, else AirPlay may call for it
    func followHandoff(to video: YouTubeVideo, startAt: Double?) {
        guard handoff.isActive else {
            followAudioRoute()
            return
        }
        if isAudioOnly {
            takeBackFromHandoff()
            return
        }
        // A quality change reloads mpv only.
        guard handoff.videoId != video.videoId else { return }
        handoffTask?.cancel()
        handoffTask = Task { [weak self] in
            await self?.continueHandoff(with: video, startAt: startAt)
        }
    }

    /// Loads the current video's HLS stream into AVPlayer, then switches
    /// over at mpv's position. False when the stream couldn't be loaded.
    private func handOff() async -> Bool {
        if handoff.isActive {
            return true
        }
        guard let video = currentVideo, streamTarget != nil else { return false }
        handoff.isPreparing = true
        defer { handoff.isPreparing = false }
        let startAt = video.isLive ? nil : (playbackPosition ?? resumePosition)
        guard let url = await hlsURL(for: video), currentVideo?.videoId == video.videoId,
              await handoff.load(url: url, videoId: video.videoId, at: startAt),
              !Task.isCancelled, currentVideo?.videoId == video.videoId else {
            if !handoff.isActive {
                handoff.reset()
            }
            return false
        }
        let wasPlaying: Bool
        switch player.state {
        case .playing, .buffering, .loading: wasPlaying = true
        case .idle, .paused, .failed: wasPlaying = false
        }
        // mpv kept playing while the stream loaded.
        let position = video.isLive ? nil : playbackPosition
        handoff.setSpeed(playbackSpeed)
        handoff.isActive = true
        player.handOff(to: handoff)
        if let position {
            await handoff.seekExactly(to: position)
        }
        if wasPlaying {
            handoff.resume()
        }
        refreshPictureInPicture()
        updateNowPlaying()
        return true
    }

    /// The next video started while AVPlayer had the video: load its stream
    /// too, or let mpv play it.
    private func continueHandoff(with video: YouTubeVideo, startAt: Double?) async {
        guard let url = await hlsURL(for: video), currentVideo?.videoId == video.videoId,
              await handoff.load(url: url, videoId: video.videoId, at: startAt),
              !Task.isCancelled, currentVideo?.videoId == video.videoId else {
            if currentVideo?.videoId == video.videoId, !Task.isCancelled {
                takeBackFromHandoff(playing: true)
            }
            return
        }
        handoff.setSpeed(playbackSpeed)
        handoff.resume()
        updateNowPlaying()
    }

    /// mpv carries on from where AVPlayer got to, playing if AVPlayer was
    /// unless `playing` says otherwise.
    private func takeBackFromHandoff(playing: Bool? = nil) {
        handoffTask?.cancel()
        handoffTask = nil
        guard handoff.isActive else {
            handoff.reset()
            refreshPictureInPicture()
            return
        }
        let position = currentVideo?.isLive == true ? nil : handoff.currentPosition
        let isPlaying = playing ?? handoff.isPlaying
        handoff.reset()
        player.takeBack(seekTo: position, playing: isPlaying)
        refreshPictureInPicture()
        updateNowPlaying()
    }

    /// AVPlayer, if it has the video, goes quiet while the next one loads.
    func quietHandoffUntilNextLoads() {
        if handoff.isActive {
            handoff.pause()
        }
    }

    /// The player is closing: AVPlayer and the Cast device let go without mpv picking up
    func endHandoff() {
        endCasting()
        handoffTask?.cancel()
        handoffTask = nil
        handoff.reset()
        player.releaseStandIn()
        player.pictureInPicture.stop()
        refreshPictureInPicture()
    }

    /// A live stream's player target is already its HLS playlist; anything
    /// else asks a client that has one for every video.
    func hlsURL(for video: YouTubeVideo) async -> URL? {
        if video.isLive, let target = streamTarget, target.hasPrefix("http") {
            return URL(string: target)
        }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let url = try await StreamFallback.resolveHLSManifest(videoId: video.videoId, using: client)
            return URL(string: url)
        } catch {
            if !Task.isCancelled {
                TopiLog.player.error("No HLS stream for \(video.videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }
}

// MARK: - Picture in picture on leaving the app

extension TopiPlayerManager {
    /// The system opens picture in picture itself on backgrounding; this only refreshes the player's say first
    func scenePhaseChanged(from oldPhase: ScenePhase, to phase: ScenePhase) {
        if oldPhase == .active, phase == .inactive {
            refreshPictureInPicture()
        }
    }
}
