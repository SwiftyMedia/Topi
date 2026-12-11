//
//  PlaylistViews.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// The user's playlists (from `FEplaylist_aggregation`), YouTube's
/// "Playlists" page, as a grid of cards. Tapping one opens its videos.
struct PlaylistsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var playlists: [YouTubePlaylist] = []
    @State private var isLoading = false
    @State private var loadError: String?

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var columns: [GridItem] {
        TopiLayout.tileColumns(compact: 2, minimum: 200, spacing: 14, sizeClass: sizeClass)
    }

    var body: some View {
        Group {
            if !session.isSignedIn {
                TopiMessageView(
                    title: "Sign in for Playlists",
                    systemImage: "music.note.list",
                    message: "Sign in with your YouTube account to see your playlists.",
                    actionTitle: "Sign In"
                ) {
                    session.requestSignIn()
                }
            } else if isLoading && playlists.isEmpty {
                TopiLoadingView()
            } else if let loadError, playlists.isEmpty {
                TopiMessageView(
                    title: "Couldn’t load playlists",
                    systemImage: "wifi.exclamationmark",
                    message: loadError,
                    actionTitle: "Try Again"
                ) {
                    Task { await load() }
                }
            } else if playlists.isEmpty {
                TopiMessageView(
                    title: "No playlists",
                    systemImage: "music.note.list",
                    message: "Playlists you create on YouTube will appear here."
                )
            } else {
                grid
            }
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.state) {
            guard session.isSignedIn else {
                playlists = []
                return
            }
            await load()
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(playlists.count == 1 ? "1 playlist" : "\(playlists.count) playlists")
                    .font(.topiMeta)
                    .foregroundStyle(TopiTheme.textSecondary)

                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(playlists, id: \.playlistId) { playlist in
                        NavigationLink(value: PlaylistRoute(
                            playlistId: playlist.playlistId,
                            title: playlist.title
                        )) {
                            PlaylistCard(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Play All", systemImage: "play.fill") { play(playlist, shuffled: false) }
                            Button("Shuffle", systemImage: "shuffle") { play(playlist, shuffled: true) }
                        }
                    }
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await load()
        }
    }

    private func play(_ playlist: YouTubePlaylist, shuffled: Bool) {
        Task {
            let started = await playerManager.playPlaylist(
                id: playlist.playlistId,
                title: playlist.title,
                shuffled: shuffled
            )
            if !started {
                ToastCenter.shared.show("This playlist couldn’t be played")
            }
        }
    }

    private func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            playlists = try await session.userPlaylists()
                .filter {
                    let id = $0.playlistId.hasPrefix("VL")
                        ? String($0.playlistId.dropFirst(2))
                        : $0.playlistId
                    return id != YouTubeFeeds.watchLaterPlaylistId
                        && !id.hasPrefix("VLLM")
                        && id != "WL"
                }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            loadError = "Playlists couldn’t be loaded."
            TopiLog.library.error("Playlists load failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// One playlist in the grid: a stacked 16:9 cover with the video count on
/// it, then the title.
private struct PlaylistCard: View {
    let playlist: YouTubePlaylist

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    RemoteImage(
                        url: playlist.thumbnailURL.flatMap(URL.init(string:)),
                        placeholderSymbol: "music.note.list"
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .topiPointerLift(cornerRadius: 12)
                .overlay(alignment: .bottomTrailing) {
                    if let count = countNumber {
                        Label(count, systemImage: "list.bullet")
                            .font(.topiBadge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(TopiTheme.badge, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(6)
                    }
                }
                .padding(.top, 6)
                .background(alignment: .top) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(TopiTheme.textSecondary.opacity(0.35))
                        .frame(height: 12)
                        .padding(.horizontal, 10)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title.isEmpty ? "Untitled playlist" : playlist.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let count = playlist.videoCountText, !count.isEmpty {
                    Text(count)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
    }

    /// "12" from "12 videos"; nil when there's no number in it.
    private var countNumber: String? {
        let digits = playlist.videoCountText?.split(separator: " ").first.map(String.init)
        guard let digits, digits.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }
        return digits
    }
}

/// Videos inside one playlist — also used for Watch Later (`WL`).
struct PlaylistVideosView: View {
    let playlistId: String
    let title: String

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var model = PlaylistModel()

    var body: some View {
        Group {
            if session.isSignedIn, !model.videos.isEmpty {
                PlaylistPage(
                    title: title,
                    systemImage: systemImage,
                    videos: model.videos,
                    totalCount: model.totalCount,
                    hasMore: model.continuation != nil,
                    isLoadingMore: model.isLoadingMore,
                    onPlay: play(from:shuffled:),
                    onReachEnd: { Task { await model.loadMore(using: session) } },
                    onRefresh: { await model.load(playlistId: playlistId, using: session, refresh: true) }
                )
            } else {
                emptyState
                    .background(TopiTheme.background.ignoresSafeArea())
                    .navigationTitle(title)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.state) {
            guard session.isSignedIn else { return }
            await model.load(playlistId: playlistId, using: session)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !session.isSignedIn {
            TopiMessageView(
                title: "Sign in required",
                systemImage: "person.crop.circle",
                message: "Sign in with your YouTube account to view this playlist.",
                actionTitle: "Sign In"
            ) {
                session.requestSignIn()
            }
        } else if let error = model.errorMessage, !model.isLoading {
            TopiMessageView(
                title: "Couldn’t load playlist",
                systemImage: "wifi.exclamationmark",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await model.load(playlistId: playlistId, using: session) }
            }
        } else if model.hasLoaded, !model.isLoading {
            TopiMessageView(
                title: "Empty playlist",
                systemImage: systemImage,
                message: "Videos added to this playlist will appear here."
            )
        } else {
            TopiLoadingView()
        }
    }

    private var systemImage: String {
        switch playlistId {
        case YouTubeFeeds.watchLaterPlaylistId, "VL" + YouTubeFeeds.watchLaterPlaylistId: "clock"
        case YouTubeFeeds.likedVideosPlaylistId, "VL" + YouTubeFeeds.likedVideosPlaylistId: "hand.thumbsup"
        default: "list.bullet"
        }
    }

    /// Plays the playlist from a video, and on through the rest of it.
    private func play(from index: Int, shuffled: Bool = false) {
        playerManager.playPlaylist(
            id: playlistId,
            title: title,
            videos: model.videos,
            startAt: index,
            continuation: model.continuation,
            shuffled: shuffled
        )
    }
}

@MainActor
@Observable
final class PlaylistModel {
    private(set) var videos: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    /// True once a load has finished, so an empty playlist can say so.
    private(set) var hasLoaded = false
    /// The playlist's size as YouTube states it ("923 videos").
    private(set) var totalCount: Int?

    /// The next page, handed to the player so playback can go past it.
    private(set) var continuation: String?
    private var loadedPlaylistId: String?

    func load(playlistId: String, using session: YouTubeAccountSession, refresh: Bool = false) async {
        // A refresh keeps the current list on screen until the new one arrives.
        if refresh {
            loadedPlaylistId = nil
        }
        guard loadedPlaylistId != playlistId || videos.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            var id = playlistId
            if id.hasPrefix("VL") { id = String(id.dropFirst(2)) }
            let json = try await session.client.browse(
                browseId: YouTubeFeeds.playlistBrowseId(id),
                client: .web
            )
            if Task.isCancelled { return }
            videos = YouTubeFeedParser.videos(in: json).filter { !$0.isShort }
            continuation = YouTubeFeedParser.continuation(in: json)
            totalCount = YouTubeFeedParser.playlistVideoCount(in: json)
            loadedPlaylistId = playlistId
            hasLoaded = true
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "The playlist couldn’t be loaded."
            TopiLog.library.error("Playlist load failed for \(playlistId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMore(using session: YouTubeAccountSession) async {
        guard let token = continuation, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let json = try await session.client.browse(continuation: token, client: .web)
            if Task.isCancelled { return }
            let newVideos = YouTubeFeedParser.videos(in: json).filter { !$0.isShort }
            let existing = Set(videos.map(\.videoId))
            videos.append(contentsOf: newVideos.filter { !existing.contains($0.videoId) })
            let next = YouTubeFeedParser.continuation(in: json)
            continuation = (next != token) ? next : nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            TopiLog.library.error("Playlist continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
