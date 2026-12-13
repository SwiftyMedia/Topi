//
//  TopiPlayerManager+NowPlaying.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import MediaPlayer
import SwiftyTube
import UIKit

extension TopiPlayerManager {

    var isPlayingNow: Bool { player.state.isPlaying }

    /// The screen stays on while a video plays or starts, at any player size, and may sleep while paused
    func keepScreenAwakeWhilePlaying() {
        switch player.state {
        case .loading, .buffering, .playing:
            UIApplication.shared.isIdleTimerDisabled = true
        case .idle, .paused, .failed:
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func setupRemoteCommands() {
        guard remoteCommandTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()

        remoteCommandTargets.append(center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.currentVideo != nil else { return }
                if !self.isPlayingNow {
                    self.player.resume()
                    self.updateNowPlaying()
                }
            }
            return .success
        })

        remoteCommandTargets.append(center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPlayingNow {
                    self.player.pause()
                    self.saveCurrentProgress()
                    self.updateNowPlaying()
                }
            }
            return .success
        })

        remoteCommandTargets.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        })

        remoteCommandTargets.append(center.seekForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player.seek(to: self.player.positionSeconds + Double(TopiSettings.shared.skipSeconds))
            }
            return .success
        })

        remoteCommandTargets.append(center.seekBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player.seek(to: max(self.player.positionSeconds - Double(TopiSettings.shared.skipSeconds), 0))
            }
            return .success
        })

        remoteCommandTargets.append(center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.player.seek(to: event.positionTime) }
            return .success
        })

        remoteCommandTargets.append(center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNextVideo() }
            return .success
        })
        remoteCommandTargets.append(center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPreviousVideo() }
            return .success
        })
        updateTrackCommands()
    }

    func updateTrackCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNextVideo
        // Previous always does something: with nothing before the video,
        // it starts it over.
        center.previousTrackCommand.isEnabled = currentVideo != nil
    }

    func updateNowPlaying() {
        guard let video = currentVideo, streamTarget != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        let position = max(player.positionSeconds, 0)
        let duration = player.durationSeconds
        let speed = playbackSpeed

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title.isEmpty ? "Untitled video" : video.title,
            MPMediaItemPropertyArtist: video.channelTitle ?? "YouTube",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlayingNow ? speed : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1
        ]
        if duration > 0, !video.isLive {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if video.isLive {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        if let artwork = nowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        if let playlist, playlist.current?.videoId == video.videoId {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = playlist.index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = playlist.videos.count
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func loadNowPlayingArtwork(for video: YouTubeVideo) {
        guard let urlString = video.thumbnailURL,
              let url = URL(string: urlString) else { return }
        guard nowPlayingArtworkURL != urlString else { return }
        nowPlayingArtworkURL = urlString
        nowPlayingArtwork = nil
        Task {
            guard let image = await TopiImages.image(for: url) else { return }
            nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }

    nonisolated static func webVTTURL(from baseURL: String) -> String? {
        guard var components = URLComponents(string: baseURL) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "fmt" }
        items.append(URLQueryItem(name: "fmt", value: "vtt"))
        components.queryItems = items
        return components.url?.absoluteString
    }
}
