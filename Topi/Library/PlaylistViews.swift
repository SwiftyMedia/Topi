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
/// "Playlists" page. Tapping a row opens its videos.
struct PlaylistsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @State private var playlists: [YouTubePlaylist] = []
    @State private var isLoading = false
    @State private var loadError: String?

    var body: some View {
        Group {
            if !session.isSignedIn {
                ContentUnavailableView {
                    Label("Sign in for Playlists", systemImage: "play.square.stack")
                } description: {
                    Text("Sign in with your YouTube account to see your playlists.")
                } actions: {
                    signInButton
                }
            } else if isLoading && playlists.isEmpty {
                ProgressView("Loading playlists…")
                    .frame(maxHeight: .infinity)
            } else if let loadError, playlists.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load playlists", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(loadError)
                } actions: {
                    Button("Try Again") {
                        Task { await load() }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if playlists.isEmpty {
                ContentUnavailableView {
                    Label("No playlists", systemImage: "play.square.stack")
                } description: {
                    Text("Playlists you create on YouTube will appear here.")
                }
            } else {
                List {
                    ForEach(playlists, id: \.playlistId) { playlist in
                        NavigationLink(value: PlaylistRoute(
                            playlistId: playlist.playlistId,
                            title: playlist.title
                        )) {
                            playlistRow(playlist)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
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

    private var signInButton: some View {
        Button("Sign In") {
            session.requestSignIn()
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
        .foregroundStyle(.white)
    }

    private func playlistRow(_ playlist: YouTubePlaylist) -> some View {
        HStack(spacing: 12) {
            playlistThumbnail(playlist.thumbnailURL)
                .frame(width: 100, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                if let count = playlist.videoCountText, !count.isEmpty {
                    Text(count)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func playlistThumbnail(_ thumbnailURL: String?) -> some View {
        if let thumbnailURL, let url = URL(string: thumbnailURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    thumbnailPlaceholder
                }
            }
        } else {
            thumbnailPlaceholder
        }
    }

    private var thumbnailPlaceholder: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(.quaternary)
            .overlay {
                Image(systemName: "play.square.stack")
                    .foregroundStyle(.secondary)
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

/// Videos inside one playlist — also used for Watch Later (`WL`).
struct PlaylistVideosView: View {
    let playlistId: String
    let title: String

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var model = PlaylistModel()

    var body: some View {
        Group {
            if !session.isSignedIn {
                ContentUnavailableView {
                    Label("Sign in required", systemImage: "person.crop.circle")
                } description: {
                    Text("Sign in with your YouTube account to view this playlist.")
                } actions: {
                    Button("Sign In") {
                        session.requestSignIn()
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if model.isLoading && model.videos.isEmpty {
                ProgressView("Loading playlist…")
                    .frame(maxHeight: .infinity)
            } else if let error = model.errorMessage, model.videos.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load playlist", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        Task { await model.load(playlistId: playlistId, using: session) }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if model.videos.isEmpty {
                ContentUnavailableView {
                    Label("Empty playlist", systemImage: "play.square.stack")
                } description: {
                    Text("Videos added to this playlist will appear here.")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        PlaylistPlayButtons {
                            play(from: 0)
                        } onShuffle: {
                            play(from: 0, shuffled: true)
                        }

                        ForEach(Array(model.videos.enumerated()), id: \.element.videoId) { index, video in
                            VideoRowView(video: video) {
                                play(from: index)
                            }
                            .onAppear {
                                if video.videoId == model.videos.last?.videoId {
                                    Task { await model.loadMore(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMore {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .background(TopiTheme.background.ignoresSafeArea())
                .refreshable {
                    await model.load(playlistId: playlistId, using: session, refresh: true)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.state) {
            guard session.isSignedIn else { return }
            await model.load(playlistId: playlistId, using: session)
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

    /// The next page, handed to the player so playback can go past it.
    private(set) var continuation: String?
    private var loadedPlaylistId: String?

    func load(playlistId: String, using session: YouTubeAccountSession, refresh: Bool = false) async {
        if refresh {
            videos = []
            continuation = nil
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
            loadedPlaylistId = playlistId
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
