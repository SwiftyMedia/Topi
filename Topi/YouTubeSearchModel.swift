import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class YouTubeSearchModel {
    private(set) var results: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var hasSearched = false

    private let client = InnerTubeClient(config: .youtube)
    private let store = YouTubeAuthStore()

    func search(query: String) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isLoading else { return }

        isLoading = true
        errorMessage = nil
        hasSearched = true
        defer { isLoading = false }

        do {
            await client.loadState(from: store)
            let response = try await client.search(
                query: query,
                params: YouTubeSearchFilter.video.rawValue,
                client: .web
            )
            results = YouTubeFeedParser.searchResults(in: response).videos
        } catch {
            results = []
            errorMessage = "Search is unavailable right now."
            TopiLog.search.error("YouTube search failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
