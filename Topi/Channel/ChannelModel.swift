//
//  ChannelModel.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// A channel page: header from the landing page, then one tab at a time.
/// Each tab keeps what it loaded, so switching back is instant.
@MainActor
@Observable
final class ChannelModel {
    typealias Kind = YouTubeChannelTab.Kind

    struct TabContent {
        var videos: [YouTubeVideo] = []
        var playlists: [YouTubePlaylist] = []
        var posts: [YouTubePost] = []
        var continuation: String?
        var isLoading = false
        var isLoadingMore = false
        var errorMessage: String?
        var didLoad = false

        var isEmpty: Bool { videos.isEmpty && playlists.isEmpty && posts.isEmpty }
    }

    /// Tabs the page can show; Home (shelves) and Store aren't here yet
    static let supportedKinds: Set<Kind> = [.videos, .shorts, .live, .releases, .podcasts, .playlists, .posts]

    let channelId: String
    private(set) var channel: YouTubeChannel?
    private(set) var bannerURL: String?
    private(set) var tabs: [YouTubeChannelTab] = []
    private(set) var selectedKind: Kind?
    private(set) var contents: [Kind: TabContent] = [:]
    /// The landing page's videos, for a channel with none of the tabs above.
    private(set) var homeVideos: [YouTubeVideo] = []
    /// The Search tab's params; nil when the channel can't be searched
    private(set) var searchParams: String?
    /// Results for `searchQuery`, nil before the first search
    private(set) var searchContent: TabContent?
    private(set) var searchQuery = ""
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    init(channelId: String) {
        self.channelId = channelId
    }

    var selectedContent: TabContent? {
        selectedKind.flatMap { contents[$0] }
    }

    /// One of the channel's videos, which the notifications endpoint wants.
    var anyVideoId: String? {
        contents[.videos]?.videos.first?.videoId ?? homeVideos.first?.videoId
    }

    func load(using session: YouTubeAccountSession) async {
        guard channel == nil, tabs.isEmpty, homeVideos.isEmpty, !isLoading else { return }
        await reload(using: session)
    }

    /// Header and tab list, then the selected tab (Videos at first).
    func reload(using session: YouTubeAccountSession) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let json = try await session.client.browse(browseId: channelId, client: .web)
            if Task.isCancelled { return }
            let page = YouTubeChannelParser.channelPage(in: json)
            channel = page.channel ?? channel
            bannerURL = page.bannerURL
            searchParams = YouTubeFeeds.channelSearchParams(in: json)
            let hidesShorts = TopiSettings.shared.hideShorts
            tabs = page.tabs.filter { tab in
                Self.supportedKinds.contains(tab.kind) && tab.params != nil && !(hidesShorts && tab.kind == .shorts)
            }
            homeVideos = tabs.isEmpty ? page.videos.filter { !$0.isShort }.map(withChannel) : []
            contents = [:]
            let kind = tabs.first { $0.kind == selectedKind }?.kind ?? tabs.first?.kind
            selectedKind = kind
            if let kind {
                await loadTab(kind, using: session)
            }
        } catch {
            if Self.isCancellation(error) { return }
            errorMessage = "The channel couldn’t be loaded."
            TopiLog.player.error("Channel load failed for \(self.channelId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func select(_ kind: Kind) {
        selectedKind = kind
    }

    /// Loads the selected tab the first time it's shown.
    func loadSelectedTabIfNeeded(using session: YouTubeAccountSession) async {
        guard let kind = selectedKind else { return }
        let content = contents[kind]
        guard content?.didLoad != true, content?.isLoading != true else { return }
        await loadTab(kind, using: session)
    }

    /// Keeps your post votes when the Posts tab is rebuilt
    func replacePost(_ post: YouTubePost) {
        guard let index = contents[.posts]?.posts.firstIndex(where: { $0.postId == post.postId }) else { return }
        contents[.posts]?.posts[index] = post
    }

    func loadMore(using session: YouTubeAccountSession) async {
        guard let kind = selectedKind,
              let content = contents[kind],
              let token = content.continuation,
              !content.isLoading,
              !content.isLoadingMore else { return }
        contents[kind]?.isLoadingMore = true
        defer { contents[kind]?.isLoadingMore = false }
        do {
            let json = try await session.client.browse(continuation: token, client: .web)
            if Task.isCancelled { return }
            let (videos, playlists) = items(in: json, for: kind)
            let knownVideos = Set(content.videos.map(\.videoId))
            let knownPlaylists = Set(content.playlists.map(\.playlistId))
            contents[kind]?.videos.append(contentsOf: videos.filter { !knownVideos.contains($0.videoId) })
            contents[kind]?.playlists.append(contentsOf: playlists.filter { !knownPlaylists.contains($0.playlistId) })
            if kind == .posts {
                let knownPosts = Set(content.posts.map(\.postId))
                contents[kind]?.posts.append(contentsOf: YouTubePostsParser.posts(in: json).filter { !knownPosts.contains($0.postId) })
            }
            let next = YouTubeFeedParser.continuation(in: json)
            contents[kind]?.continuation = next != token ? next : nil
        } catch {
            if Self.isCancellation(error) { return }
            TopiLog.player.debug("Channel load-more failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Search

    func search(_ query: String, using session: YouTubeAccountSession) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let params = searchParams, !query.isEmpty else { return }
        searchQuery = query
        searchContent = TabContent(isLoading: true)
        do {
            let json = try await session.client.browse(browseId: channelId, params: params, query: query, client: .web)
            // A newer search replaced this one
            guard !Task.isCancelled, searchQuery == query else { return }
            var content = TabContent()
            content.videos = searchVideos(in: json)
            content.continuation = YouTubeFeedParser.continuation(in: json)
            content.didLoad = true
            searchContent = content
        } catch {
            guard !Self.isCancellation(error), searchQuery == query else { return }
            searchContent = TabContent(errorMessage: "The search couldn’t be done.")
            TopiLog.player.error("Channel search failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMoreSearchResults(using session: YouTubeAccountSession) async {
        guard let content = searchContent,
              let token = content.continuation,
              !content.isLoading,
              !content.isLoadingMore else { return }
        let query = searchQuery
        searchContent?.isLoadingMore = true
        defer { if searchQuery == query { searchContent?.isLoadingMore = false } }
        do {
            let json = try await session.client.browse(continuation: token, client: .web)
            guard !Task.isCancelled, searchQuery == query else { return }
            let known = Set(content.videos.map(\.videoId))
            searchContent?.videos.append(contentsOf: searchVideos(in: json).filter { !known.contains($0.videoId) })
            let next = YouTubeFeedParser.continuation(in: json)
            searchContent?.continuation = next != token ? next : nil
        } catch {
            if Self.isCancellation(error) { return }
            TopiLog.player.debug("Channel search load-more failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clearSearch() {
        searchQuery = ""
        searchContent = nil
    }

    private func searchVideos(in json: [String: Any]) -> [YouTubeVideo] {
        let videos = YouTubeFeedParser.videos(in: json).map(withChannel)
        return TopiSettings.shared.hideShorts ? videos.filter { !$0.isShort } : videos
    }

    private func loadTab(_ kind: Kind, using session: YouTubeAccountSession) async {
        guard let tab = tabs.first(where: { $0.kind == kind }) else { return }
        contents[kind, default: TabContent()].isLoading = true
        contents[kind]?.errorMessage = nil
        defer { contents[kind]?.isLoading = false }
        do {
            let json = try await session.client.browse(browseId: channelId, params: tab.params, client: .web)
            if Task.isCancelled { return }
            var content = TabContent()
            (content.videos, content.playlists) = items(in: json, for: kind)
            if kind == .posts {
                content.posts = YouTubePostsParser.posts(in: json)
            }
            content.continuation = YouTubeFeedParser.continuation(in: json)
            content.didLoad = true
            contents[kind] = content
        } catch {
            if Self.isCancellation(error) { return }
            contents[kind]?.errorMessage = "This tab couldn’t be loaded."
            TopiLog.player.error("Channel tab \(kind.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func items(in json: [String: Any], for kind: Kind) -> ([YouTubeVideo], [YouTubePlaylist]) {
        switch kind {
        case .shorts:
            return (YouTubeFeedParser.videos(in: json).filter(\.isShort).map(withChannel), [])
        case .releases, .podcasts, .playlists:
            return ([], YouTubeFeedParser.playlists(in: json))
        case .posts:
            // A post's video belongs to the post, not to a list
            return ([], [])
        case .videos, .live, .home, .other:
            return (YouTubeFeedParser.videos(in: json).filter { !$0.isShort }.map(withChannel), [])
        }
    }

    /// Channel tabs leave out the channel on each item; fill it in so the
    /// watch page can open the channel again right away.
    private func withChannel(_ video: YouTubeVideo) -> YouTubeVideo {
        var video = video
        video.channelId = video.channelId ?? channelId
        video.channelTitle = video.channelTitle ?? channel?.title
        video.channelAvatarURL = video.channelAvatarURL ?? channel?.thumbnailURL
        return video
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
