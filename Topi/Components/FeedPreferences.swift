//
//  FeedPreferences.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI
import SwiftyTube

/// The Feed settings applied to Home and Subscriptions: Shorts hidden, and
/// finished videos dimmed or hidden.
enum FeedPreferences {
    /// Watched this much, a video counts as finished.
    private static let watchedFraction = 0.9

    static func isWatched(_ video: YouTubeVideo) -> Bool {
        guard !video.isLive else { return false }
        let fraction = PlaybackProgressStore.shared.watchedFraction(for: video.videoId, durationSeconds: video.durationSeconds)
        return (fraction ?? 0) >= watchedFraction
    }

    /// `videos` without what the settings hide.
    static func visible(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        let settings = TopiSettings.shared
        let hidesWatched = settings.watchedVideos == .hide
        guard settings.hideShorts || hidesWatched else { return videos }
        return videos.filter { video in
            !(settings.hideShorts && video.isShort) && !(hidesWatched && isWatched(video))
        }
    }
}

extension View {
    /// Fades a finished video's card when watched videos are set to dim.
    func dimmedIfWatched(_ video: YouTubeVideo) -> some View {
        modifier(WatchedDimming(video: video))
    }
}

private struct WatchedDimming: ViewModifier {
    let video: YouTubeVideo

    func body(content: Content) -> some View {
        let dims = TopiSettings.shared.watchedVideos == .dim && FeedPreferences.isWatched(video)
        content.opacity(dims ? 0.45 : 1)
    }
}
