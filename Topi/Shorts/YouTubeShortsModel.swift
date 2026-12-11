//
//  YouTubeShortsModel.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// Metadata for one Short. Title, channel and counts come straight from the
/// reel feed when it embeds them; the avatar and comments token need `/next`.
struct ShortInfo {
    var video: YouTubeVideo
    var commentsContinuation: String?
    /// "1.2K", from `/next`
    var commentCountText: String?
    /// True once `/next` filled in the avatar and comments token.
    var isComplete: Bool
}

@MainActor
@Observable
final class YouTubeShortsModel {
    private(set) var videoIds: [String] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?

    private var continuation: String?
    private var didLoadInitial = false
    /// Full `/next` metadata, cached per id.
    private var infos: [String: ShortInfo] = [:]
    /// Rows SwiftyTube parsed from the reel feed's embedded player responses.
    private var prefetched: [String: YouTubeVideo] = [:]
    /// A given list, like a channel's Shorts: no feed to load or page.
    private var isFixedList = false

    init() {}

    init(videos: [YouTubeVideo]) {
        var seen = Set<String>()
        videoIds = videos.map(\.videoId).filter { seen.insert($0).inserted }
        didLoadInitial = true
        isFixedList = true
        remember(videos)
    }

    func load(using client: InnerTubeClient) async {
        guard !isFixedList, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let page = try await client.shorts()
            videoIds = page.videoIds
            continuation = page.continuation
            didLoadInitial = true
            infos = [:]
            prefetched = [:]
            remember(page.videos)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "Shorts are unavailable right now."
            TopiLog.shorts.error("Shorts feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMore(using client: InnerTubeClient) async {
        guard didLoadInitial,
              !isLoading,
              !isLoadingMore,
              let continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let page = try await client.shorts(continuation: continuation)
            var seen = Set(videoIds)
            videoIds.append(contentsOf: page.videoIds.filter { seen.insert($0).inserted })
            self.continuation = page.continuation
            remember(page.videos)
        } catch {
            TopiLog.shorts.error("Shorts continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Metadata available without a request: the full `/next` result if it
    /// was already fetched, else the row the reel feed embedded.
    func cachedInfo(for videoId: String) -> ShortInfo? {
        if let cached = infos[videoId] { return cached }
        return prefetched[videoId].map {
            ShortInfo(video: $0, commentsContinuation: nil, isComplete: false)
        }
    }

    /// Full metadata from `/next` (avatar, comments token), cached per id.
    func info(for videoId: String, using client: InnerTubeClient) async -> ShortInfo? {
        if let cached = infos[videoId] { return cached }
        do {
            let json = try await client.next(videoId: videoId, client: .web)
            let watch = YouTubeWatchParser.watch(in: json, videoId: videoId)
            guard var video = watch.video else { return cachedInfo(for: videoId) }
            video.isShort = true
            if let feedRow = prefetched[videoId] {
                video = Self.merge(video, fallback: feedRow)
            }
            let info = ShortInfo(
                video: video,
                commentsContinuation: watch.commentsContinuation,
                commentCountText: watch.commentCountText,
                isComplete: true
            )
            infos[videoId] = info
            return info
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                return nil
            }
            TopiLog.shorts.error("Short info failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return cachedInfo(for: videoId)
        }
    }

    /// `videoIds` without Shorts from blocked channels or words; ones not described yet stay until they are
    var visibleVideoIds: [String] {
        let filter = ContentFilter.shared
        return videoIds.filter { videoId in
            guard let video = infos[videoId]?.video ?? prefetched[videoId] else { return true }
            return !filter.hides(video)
        }
    }

    private func remember(_ videos: [YouTubeVideo]) {
        for video in videos {
            prefetched[video.videoId] = video
        }
    }

    /// Fills fields `/next` left empty from the reel feed's row.
    private static func merge(_ video: YouTubeVideo, fallback: YouTubeVideo) -> YouTubeVideo {
        var merged = video
        if merged.title.isEmpty { merged.title = fallback.title }
        merged.channelTitle = merged.channelTitle ?? fallback.channelTitle
        merged.channelId = merged.channelId ?? fallback.channelId
        merged.durationSeconds = merged.durationSeconds ?? fallback.durationSeconds
        merged.thumbnailURL = merged.thumbnailURL ?? fallback.thumbnailURL
        merged.viewCountText = merged.viewCountText ?? fallback.viewCountText
        merged.likeCountText = merged.likeCountText ?? fallback.likeCountText
        return merged
    }
}
