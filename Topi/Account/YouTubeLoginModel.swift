//
//  YouTubeLoginModel.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class YouTubeLoginModel {
    private(set) var recommendations: [YouTubeVideo] = []
    private(set) var isLoadingRecommendations = false
    private(set) var isLoadingMoreRecommendations = false
    private(set) var recommendationError: String?
    /// YouTube sent no home feed (signed out, or watch history off), so the
    /// feed is Topi's own: related videos of what was watched here, then
    /// YouTube's topic pages.
    private(set) var isGuestFeed = false
    private var homeContinuation: String?
    /// The guest feed's related-video pages still to read, one per video it
    /// started from.
    private var guestContinuations: [String] = []

    /// Recent watches the guest feed starts from.
    private static let guestSeedCount = 4
    /// The most each topic page adds, so one topic can't fill the feed.
    private static let guestTopicLimit = 15
    /// Not the Live page: it's nearly all streams, which crowded out
    /// everything else.
    private static let guestTopics = [
        YouTubeFeeds.Topic.music,
        YouTubeFeeds.Topic.sports,
        YouTubeFeeds.Topic.news
    ]

    func refreshHome(using session: YouTubeAccountSession) async {
        guard !isLoadingRecommendations else {
            TopiLog.home.debug("Skipping refresh because another home request is already running")
            return
        }
        isLoadingRecommendations = true
        recommendationError = nil
        defer { isLoadingRecommendations = false }

        do {
            let response = try await session.client.browse(
                browseId: YouTubeFeeds.home,
                client: .web
            )
            let parsedVideos = YouTubeFeedParser.videos(in: response).filter { !$0.isShort }
            let shelves = YouTubeFeedParser.shelves(in: response)
            let shelfVideos = shelves.flatMap(\.videos).filter { !$0.isShort }
            let videos = parsedVideos.isEmpty ? shelfVideos : parsedVideos
            if videos.isEmpty {
                // Only "Try searching to get started": YouTube's answer to
                // anyone without watch history, on every client.
                await loadGuestFeed(using: session)
            } else {
                recommendations = videos
                isGuestFeed = false
                guestContinuations = []
                homeContinuation = YouTubeFeedParser.continuation(in: response)
            }
            TopiImages.prefetch(feedImages: recommendations)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            recommendationError = "Recommendations are unavailable right now."
            TopiLog.home.error("YouTube home feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMoreHome(using session: YouTubeAccountSession) async {
        if isGuestFeed {
            await loadMoreGuestFeed(using: session)
            return
        }
        guard let token = homeContinuation,
              !isLoadingMoreRecommendations,
              !isLoadingRecommendations else { return }

        isLoadingMoreRecommendations = true
        defer { isLoadingMoreRecommendations = false }

        do {
            let response = try await session.client.browse(
                continuation: token,
                client: .web
            )
            let newVideos = YouTubeFeedParser.videos(in: response).filter { !$0.isShort }
            let existingIDs = Set(recommendations.map(\.videoId))
            let added = newVideos.filter { !existingIDs.contains($0.videoId) }
            recommendations.append(contentsOf: added)
            TopiImages.prefetch(feedImages: added)
            let nextToken = YouTubeFeedParser.continuation(in: response)
            homeContinuation = (nextToken != token) ? nextToken : nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            TopiLog.home.error("Home continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Guest feed

    private struct GuestBatch {
        let order: Int
        let videos: [YouTubeVideo]
        let continuation: String?
    }

    private func loadGuestFeed(using session: YouTubeAccountSession) async {
        let client = session.client
        let history = session.localHistory
        let seeds = Array(history.prefix(Self.guestSeedCount))
        let topicLimit = Self.guestTopicLimit
        let batches = await withTaskGroup(of: GuestBatch.self) { group in
            for (index, seed) in seeds.enumerated() {
                group.addTask {
                    guard let json = try? await client.next(videoId: seed.videoId, client: .web) else {
                        return GuestBatch(order: index, videos: [], continuation: nil)
                    }
                    let watch = YouTubeWatchParser.watch(in: json, videoId: seed.videoId)
                    return GuestBatch(order: index, videos: watch.related, continuation: watch.continuation)
                }
            }
            for (offset, topic) in Self.guestTopics.enumerated() {
                group.addTask {
                    let videos = (try? await client.browse(browseId: topic, client: .web))
                        .map { YouTubeFeedParser.videos(in: $0) } ?? []
                    let picks = videos.filter { !$0.isShort }.prefix(topicLimit)
                    return GuestBatch(order: seeds.count + offset, videos: Array(picks), continuation: nil)
                }
            }
            var batches: [GuestBatch] = []
            for await batch in group {
                batches.append(batch)
            }
            return batches.sorted { $0.order < $1.order }
        }
        guard !Task.isCancelled else { return }

        // One from each in turn, so the feed mixes what was watched with
        // what's popular instead of running through one list at a time.
        var seen = Set(history.map(\.videoId))
        var queues = batches.map { $0.videos.filter { !$0.isShort } }
        var feed: [YouTubeVideo] = []
        while queues.contains(where: { !$0.isEmpty }) {
            for index in queues.indices where !queues[index].isEmpty {
                let video = queues[index].removeFirst()
                if seen.insert(video.videoId).inserted {
                    feed.append(video)
                }
            }
        }
        recommendations = feed
        isGuestFeed = true
        homeContinuation = nil
        guestContinuations = batches.compactMap(\.continuation)
        TopiLog.home.debug("Guest feed: \(feed.count) videos from \(seeds.count) watched and \(Self.guestTopics.count) topics")
    }

    /// The next page of related videos for one of the watched videos, in
    /// turn, so scrolling keeps finding more.
    private func loadMoreGuestFeed(using session: YouTubeAccountSession) async {
        guard !guestContinuations.isEmpty,
              !isLoadingMoreRecommendations,
              !isLoadingRecommendations else { return }
        isLoadingMoreRecommendations = true
        defer { isLoadingMoreRecommendations = false }

        let token = guestContinuations.removeFirst()
        do {
            let page = try await session.client.moreRelatedVideos(continuation: token, client: .web)
            var seen = Set(recommendations.map(\.videoId))
            seen.formUnion(session.localHistory.map(\.videoId))
            let added = page.videos.filter { !$0.isShort && seen.insert($0.videoId).inserted }
            recommendations.append(contentsOf: added)
            TopiImages.prefetch(feedImages: added)
            if let next = page.continuation, next != token {
                guestContinuations.append(next)
            }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                guestContinuations.insert(token, at: 0)
                return
            }
            TopiLog.home.error("Guest feed page failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
