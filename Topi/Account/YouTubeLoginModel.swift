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
    private var homeContinuation: String?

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
            recommendations = parsedVideos.isEmpty ? shelfVideos : parsedVideos
            homeContinuation = YouTubeFeedParser.continuation(in: response)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            recommendationError = "Recommendations are unavailable right now."
            TopiLog.home.error("YouTube home feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMoreHome(using session: YouTubeAccountSession) async {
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
            recommendations.append(contentsOf: newVideos.filter { !existingIDs.contains($0.videoId) })
            let nextToken = YouTubeFeedParser.continuation(in: response)
            homeContinuation = (nextToken != token) ? nextToken : nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            TopiLog.home.error("Home continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
