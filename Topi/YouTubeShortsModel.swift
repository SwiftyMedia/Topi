import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class YouTubeShortsModel {
    private(set) var shorts: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    private let client = InnerTubeClient(config: .youtube)
    private let store = YouTubeAuthStore()

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            await client.loadState(from: store)
            let videos = try await fetchShorts()
            shorts = videos.filter(\.isShort)
            if shorts.isEmpty {
                shorts = videos
            }
        } catch {
            errorMessage = "Shorts are unavailable right now."
            TopiLog.shorts.error("Shorts feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func fetchShorts() async throws -> [YouTubeVideo] {
        let home = try await client.browse(
            browseId: YouTubeFeeds.home,
            client: .web
        )
        let homeShorts = YouTubeFeedParser.videos(in: home).filter(\.isShort)
        if !homeShorts.isEmpty {
            return homeShorts
        }

        let response = try await client.search(
            query: "#shorts",
            params: YouTubeSearchFilter.video.rawValue,
            client: .web
        )
        return YouTubeFeedParser.videos(in: response)
    }
}
