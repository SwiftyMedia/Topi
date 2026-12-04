//
//  YouTubeSearchModel.swift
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
final class YouTubeSearchModel {
    private(set) var results: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    private(set) var hasSearched = false

    /// Query the current results belong to; continuation pages reuse it.
    private var activeQuery: String?
    private var continuation: String?

    func search(query: String, using session: YouTubeAccountSession) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isLoading else { return }

        isLoading = true
        errorMessage = nil
        hasSearched = true
        defer { isLoading = false }

        do {
            let response = try await session.client.search(
                query: query,
                params: YouTubeSearchFilter.video.rawValue,
                client: .web
            )
            let page = YouTubeFeedParser.searchResults(in: response)
            results = Self.unique(page.videos)
            activeQuery = query
            continuation = page.continuation
        } catch {
            results = []
            activeQuery = nil
            continuation = nil
            errorMessage = "Search is unavailable right now."
            TopiLog.search.error("YouTube search failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Appends the next page of results for the active query.
    func loadMore(using session: YouTubeAccountSession) async {
        guard let query = activeQuery,
              let token = continuation,
              !isLoading,
              !isLoadingMore else { return }

        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let response = try await session.client.search(
                query: query,
                continuation: token,
                client: .web
            )
            // A new search may have replaced the results while this loaded.
            guard activeQuery == query, continuation == token else { return }
            let page = YouTubeFeedParser.searchResults(in: response)
            let existing = Set(results.map(\.videoId))
            results.append(contentsOf: Self.unique(page.videos).filter { !existing.contains($0.videoId) })
            // The same token coming back means the results ran out.
            continuation = page.continuation != token ? page.continuation : nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            TopiLog.search.error("Search continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func unique(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.videoId).inserted }
    }
}
