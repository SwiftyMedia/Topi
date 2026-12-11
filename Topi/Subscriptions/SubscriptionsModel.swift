//
//  SubscriptionsModel.swift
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
final class SubscriptionsModel {
    private(set) var videos: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    private(set) var continuationToken: String?

    func refresh(using session: YouTubeAccountSession) async {
        guard session.isSignedIn else {
            videos = []
            continuationToken = nil
            errorMessage = nil
            return
        }
        guard !isLoading else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let response = try await session.client.browse(
                browseId: YouTubeFeeds.subscriptions,
                client: .web
            )
            videos = YouTubeFeedParser.videos(in: response)
            TopiImages.prefetch(feedImages: videos)
            continuationToken = YouTubeFeedParser.continuation(in: response)
            session.markSubscribedChannels(videos)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            if videos.isEmpty {
                errorMessage = "Subscriptions couldn’t be loaded right now."
            }
            TopiLog.subscriptions.error("Subscriptions feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMore(using session: YouTubeAccountSession) async {
        guard session.isSignedIn,
              let token = continuationToken,
              !isLoadingMore,
              !isLoading else { return }

        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let response = try await session.client.browse(
                continuation: token,
                client: .web
            )
            let newVideos = YouTubeFeedParser.videos(in: response)
            let existingIDs = Set(videos.map(\.videoId))
            let added = newVideos.filter { !existingIDs.contains($0.videoId) }
            videos.append(contentsOf: added)
            TopiImages.prefetch(feedImages: added)
            session.markSubscribedChannels(newVideos)
            let nextToken = YouTubeFeedParser.continuation(in: response)
            continuationToken = (nextToken != token) ? nextToken : nil
        } catch {
            TopiLog.subscriptions.error("Subscriptions continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clear() {
        videos = []
        continuationToken = nil
        errorMessage = nil
    }
}
