//
//  TopiPlayerManager+WatchTime.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import SwiftyTube

extension TopiPlayerManager {
    /// Tells YouTube how far the video got, signed in and with watch
    /// activity on.
    /// The WEB `/player` response (fetched for captions) has the stats URLs
    /// YouTube records; the reporter decides when to ping.
    func startWatchTimeReporting(for videoId: String, playerJSON: [String: Any]) {
        guard let session, session.isSignedIn, TopiSettings.shared.reportsWatchActivity,
              currentVideo?.videoId == videoId, watchTimeReporter?.videoId != videoId,
              let reporter = YouTubeWatchTimeReporter(
                  client: session.client,
                  playerResponse: playerJSON,
                  playlistId: playlist?.current?.videoId == videoId ? playlist?.id : nil
              ) else { return }
        watchTimeReporter = reporter
        watchTimeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                // Paused mid-video: stop here, without a last ping
                if TopiSettings.shared.isHistoryPaused {
                    self.watchTimeReporter = nil
                    self.watchTimeTask = nil
                    return
                }
                guard let position = self.playbackPosition else { continue }
                let isPlaying: Bool
                switch self.player.state {
                case .playing, .buffering: isPlaying = true
                case .idle, .loading, .paused, .failed: isPlaying = false
                }
                await reporter.update(position: position, isPlaying: isPlaying, speed: self.playbackSpeed)
            }
        }
    }

    /// Sends the current video's last ping, from where it is now.
    func endWatchTimeReporting() {
        watchTimeTask?.cancel()
        watchTimeTask = nil
        guard let reporter = watchTimeReporter else { return }
        watchTimeReporter = nil
        let position = playbackPosition
        Task { await reporter.finish(position: position) }
    }
}
