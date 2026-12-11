//
//  FeedPreferences.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI
import SwiftyTube

/// The Feed settings for Home and Subscriptions: hidden Shorts, live and blocked items, dimmed finished videos
enum FeedPreferences {
    /// Watched this much, a video counts as finished.
    private static let watchedFraction = 0.9

    static func isWatched(_ video: YouTubeVideo) -> Bool {
        guard !video.isLive else { return false }
        return (fraction(watched: video) ?? 0) >= watchedFraction
    }

    /// Started here or, signed in, anywhere on YouTube
    static func isStarted(_ video: YouTubeVideo) -> Bool {
        (fraction(watched: video) ?? 0) > 0
    }

    static func fraction(watched video: YouTubeVideo) -> Double? {
        fraction(videoId: video.videoId, durationSeconds: video.durationSeconds, youTubePercent: video.watchedPercent)
    }

    /// Watched fraction, 0...1: Topi's progress or YouTube's red bar, the larger; 0 once marked unwatched
    static func fraction(videoId: String, durationSeconds: Int?, youTubePercent: Int?) -> Double? {
        let local = PlaybackProgressStore.shared.watchedFraction(for: videoId, durationSeconds: durationSeconds)
        if local == 0 { return 0 }
        let remote = youTubePercent.map { min(Double($0) / 100, 1) }
        guard let local else { return remote }
        return max(local, remote ?? 0)
    }

    /// `videos` without what the settings and the block list hide
    static func visible(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        let settings = TopiSettings.shared
        let filter = ContentFilter.shared
        let hidesWatched = settings.watchedVideos == .hide
        return videos.filter { video in
            !(settings.hideShorts && video.isShort)
                && !(settings.hideLive && video.isLive)
                && !(hidesWatched && isWatched(video))
                && !filter.hides(video)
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
