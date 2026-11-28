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
            let auth = await client.currentAuth()
            let mode = auth.cookies.isEmpty ? "guest" : "authenticated"
            TopiLog.shorts.notice("Loading personalized Shorts mode=\(mode) client=WEB")
            let videos = try await fetchShorts()
            shorts = videos.filter(\.isShort)
            if shorts.isEmpty {
                shorts = videos
            }
            TopiLog.shorts.notice("Loaded Shorts source videos=\(videos.count) selected=\(self.shorts.count)")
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
            TopiLog.shorts.notice("Using personalized Home Shorts count=\(homeShorts.count)")
            return homeShorts
        }

        TopiLog.shorts.notice("Personalized Home had no Shorts; using authenticated search")

        let response = try await client.search(
            query: "#shorts",
            params: YouTubeSearchFilter.video.rawValue,
            client: .web
        )
        TopiLog.shorts.notice("Shorts search fallback succeeded")
        return YouTubeFeedParser.videos(in: response)
    }
}
