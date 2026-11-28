import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class YouTubeLoginModel {
    private(set) var recommendations: [YouTubeVideo] = []
    private(set) var isLoadingRecommendations = false
    private(set) var recommendationError: String?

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
            let parsedVideos = YouTubeFeedParser.videos(in: response)
            let shelves = YouTubeFeedParser.shelves(in: response)
            let shelfVideos = shelves.flatMap(\.videos)
            recommendations = parsedVideos.isEmpty ? shelfVideos : parsedVideos
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            recommendationError = "Recommendations are unavailable right now."
            TopiLog.home.error("YouTube home feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
