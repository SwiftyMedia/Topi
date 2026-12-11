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
    /// A result row with an id that stays put across pages.
    struct Entry: Identifiable {
        let id: String
        let item: YouTubeSearchItem
    }

    /// Result types the filter bar offers. Movies are left out: most are
    /// paid and won't play.
    static let resultTypes: [YouTubeSearchFilter] = [.video, .shorts, .channel, .playlist]

    /// `resultTypes`, without Shorts when they're hidden.
    static var visibleResultTypes: [YouTubeSearchFilter] {
        TopiSettings.shared.hideShorts ? resultTypes.filter { $0 != .shorts } : resultTypes
    }

    private(set) var entries: [Entry] = []

    /// Results minus hidden Shorts and blocked channels/words; the last result still loads more
    var visibleEntries: [Entry] {
        let hidesShorts = TopiSettings.shared.hideShorts
        let filter = ContentFilter.shared
        return entries.compactMap { entry in
            switch entry.item {
            case .video(let video):
                return (hidesShorts && video.isShort) || filter.hides(video) ? nil : entry
            case .shelf(var shelf):
                if hidesShorts, !shelf.videos.isEmpty, shelf.videos.allSatisfy(\.isShort) { return nil }
                if filter.hides(shelfTitle: shelf.title) { return nil }
                let hadVideos = !shelf.videos.isEmpty
                shelf.videos = filter.visible(shelf.videos)
                if hadVideos, shelf.videos.isEmpty, shelf.playlists.isEmpty { return nil }
                return Entry(id: entry.id, item: .shelf(shelf))
            case .channel(let channel):
                return filter.isBlocked(channelId: channel.channelId) ? nil : entry
            case .playlist:
                return entry
            }
        }
    }

    /// "All" results grouped by kind, as Trop does, instead of YouTube's interleaved list
    struct Sections {
        /// YouTube's first result, when it's a channel: the one searched for
        var topChannel: YouTubeChannel?
        var videos: [YouTubeVideo] = []
        var shorts: [YouTubeVideo] = []
        var channels: [YouTubeChannel] = []
        var playlists: [YouTubePlaylist] = []
        /// Titled groups YouTube adds ("People also watched"), kept apart from the results
        var shelves: [YouTubeShelf] = []

        var isEmpty: Bool {
            topChannel == nil && videos.isEmpty && shorts.isEmpty && channels.isEmpty && playlists.isEmpty && shelves.isEmpty
        }
    }

    /// `visibleEntries` sorted into sections; hidden Shorts stay out
    var sections: Sections {
        var sections = Sections()
        var seenVideos = Set<String>()
        var seenShorts = Set<String>()
        var seenChannels = Set<String>()
        var seenPlaylists = Set<String>()
        func addVideo(_ video: YouTubeVideo) {
            if video.isShort {
                if seenShorts.insert(video.videoId).inserted { sections.shorts.append(video) }
            } else if seenVideos.insert(video.videoId).inserted {
                sections.videos.append(video)
            }
        }
        for (index, entry) in visibleEntries.enumerated() {
            switch entry.item {
            case .video(let video):
                addVideo(video)
            case .channel(let channel):
                guard seenChannels.insert(channel.channelId ?? channel.title).inserted else { continue }
                if index == 0 {
                    sections.topChannel = channel
                } else {
                    sections.channels.append(channel)
                }
            case .playlist(let playlist):
                if seenPlaylists.insert(playlist.playlistId).inserted { sections.playlists.append(playlist) }
            case .shelf(let shelf):
                sections.playlists.append(contentsOf: shelf.playlists.filter { seenPlaylists.insert($0.playlistId).inserted })
                let isShorts = !shelf.videos.isEmpty && shelf.videos.allSatisfy(\.isShort)
                if isShorts || shelf.title?.isEmpty ?? true {
                    shelf.videos.forEach(addVideo)
                } else if !shelf.videos.isEmpty {
                    sections.shelves.append(shelf)
                }
            }
        }
        return sections
    }

    /// The Videos filter's rows: YouTube mixes Shorts in, and they have their own filter
    var videoEntries: [Entry] {
        visibleEntries.compactMap { entry in
            switch entry.item {
            case .video(let video):
                return video.isShort ? nil : entry
            case .shelf(var shelf):
                shelf.videos.removeAll(where: \.isShort)
                return shelf.videos.isEmpty && shelf.playlists.isEmpty ? nil : Entry(id: entry.id, item: .shelf(shelf))
            case .channel, .playlist:
                return entry
            }
        }
    }

    /// Every Short found so far, for the Shorts grid, without blocked ones
    var visibleShorts: [YouTubeVideo] {
        let filter = ContentFilter.shared
        return filter.visible(entries.flatMap { entry -> [YouTubeVideo] in
            switch entry.item {
            case .video(let video): [video]
            case .shelf(let shelf): filter.hides(shelfTitle: shelf.title) ? [] : shelf.videos
            case .channel, .playlist: []
            }
        })
    }
    private(set) var correction: YouTubeSearchCorrection?
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    /// The query the results are for.
    private(set) var activeQuery: String?
    private(set) var options = YouTubeSearchOptions()
    private(set) var suggestions: [String] = []
    let recents = RecentSearches.shared

    var hasSearched: Bool { activeQuery != nil }

    private var continuation: String?
    /// The client the results came from; their next page has to come from it too
    private var resultsClient: InnerTubeClient?
    /// Signed out, so searches made while history is paused stay off the account
    private static let guestClient = InnerTubeClient(config: .youtube)
    /// False after "Search instead for", so filters and refresh keep the
    /// query as typed. A new search turns it back on.
    private var correctsSpelling = true
    /// Bumped by every new search, so a slower older one can't land on top.
    private var generation = 0

    // MARK: - Searching

    /// Runs `query` with the current filters. `correctsSpelling: false` is
    /// "Search instead for": YouTube keeps the query as typed.
    func search(_ query: String, correctsSpelling: Bool = true, using session: YouTubeAccountSession) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if TopiSettings.shared.keepsSearchHistory {
            recents.add(query)
        }
        self.correctsSpelling = correctsSpelling
        await run(query, keepingResults: false, using: session)
    }

    /// Searches the active query again for pull to refresh, keeping the
    /// rows on screen until the new ones arrive.
    func refresh(using session: YouTubeAccountSession) async {
        guard let activeQuery else { return }
        await run(activeQuery, keepingResults: true, using: session)
    }

    private func run(
        _ query: String,
        keepingResults: Bool,
        using session: YouTubeAccountSession
    ) async {
        generation += 1
        let current = generation
        activeQuery = query
        isLoading = true
        errorMessage = nil
        if !keepingResults {
            entries = []
            correction = nil
            continuation = nil
        }
        defer { if current == generation { isLoading = false } }

        var options = options
        options.correctsSpelling = correctsSpelling
        let client = searchClient(using: session)
        resultsClient = client
        do {
            let response = try await client.search(
                query: query,
                params: options.params,
                client: .web,
                locale: client === session.client ? nil : TopiSettings.shared.youtubeLocale
            )
            guard current == generation else { return }
            let page = YouTubeFeedParser.searchResults(in: response)
            entries = []
            append(page.items)
            correction = page.correction
            continuation = page.continuation
        } catch {
            guard current == generation, !Self.isCancellation(error) else { return }
            entries = []
            correction = nil
            continuation = nil
            errorMessage = "Search is unavailable right now."
            TopiLog.search.error("YouTube search failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// New filters re-run the active query. Upload date and duration only
    /// apply to videos, so a channel or playlist search drops them.
    func setOptions(_ new: YouTubeSearchOptions, using session: YouTubeAccountSession) async {
        var new = new
        if new.type == .channel || new.type == .playlist {
            new.uploadDate = nil
            new.duration = nil
        }
        if new.type == .shorts {
            new.duration = nil
        }
        guard new != options else { return }
        options = new
        if let activeQuery {
            await run(activeQuery, keepingResults: false, using: session)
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
        let current = generation

        let client = resultsClient ?? session.client
        do {
            let response = try await client.search(
                query: query,
                continuation: token,
                client: .web,
                locale: client === session.client ? nil : TopiSettings.shared.youtubeLocale
            )
            // A new search may have replaced the results while this loaded.
            guard current == generation, continuation == token else { return }
            let page = YouTubeFeedParser.searchResults(in: response)
            append(page.items)
            // The same token coming back means the results ran out.
            continuation = page.continuation != token ? page.continuation : nil
        } catch {
            if Self.isCancellation(error) { return }
            TopiLog.search.error("Search continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Suggestions

    /// Autocomplete for `text`, after a short pause in typing. Called from a
    /// `.task(id:)`, so typing again cancels the wait.
    func updateSuggestions(for text: String) async {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            suggestions = []
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(180))
            let results = try await SearchSuggestions.suggest(query: text)
            guard !Task.isCancelled else { return }
            suggestions = Array(results.prefix(10))
        } catch {
            if Self.isCancellation(error) { return }
            TopiLog.search.debug("Suggestions failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Helpers

    private func searchClient(using session: YouTubeAccountSession) -> InnerTubeClient {
        TopiSettings.shared.isHistoryPaused && session.isSignedIn ? Self.guestClient : session.client
    }

    /// Adds a page of items, skipping videos, channels and playlists already
    /// shown. Shelves are always new.
    private func append(_ items: [YouTubeSearchItem]) {
        var seen = Set(entries.map(\.id))
        for item in items {
            let id: String
            switch item {
            case .video(let video): id = "v:" + video.videoId
            case .channel(let channel): id = "c:" + (channel.channelId ?? channel.title)
            case .playlist(let playlist): id = "p:" + playlist.playlistId
            case .shelf(let shelf):
                id = "s:\(entries.count):" + (shelf.title ?? "") + (shelf.videos.first?.videoId ?? "")
            }
            guard seen.insert(id).inserted else { continue }
            entries.append(Entry(id: id, item: item))
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
