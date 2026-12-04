//
//  LibraryView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// The library's own pages. Pushed by value, like everything in a tab stack.
enum LibraryRoute: Hashable {
    case history
    case likes
    case playlists
    case saved
    case subscriptions
}

struct LibraryView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var model = LibraryModel()
    @State private var loadedForState: YouTubeAccountSession.State?

    var body: some View {
        List {
                Section {
                    profileHeader
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                }

                Section("History") {
                    NavigationLink(value: LibraryRoute.history) {
                        Label("Watch History", systemImage: "clock.arrow.circlepath")
                    }
                }

                Section("Library") {
                    NavigationLink(value: LibraryRoute.likes) {
                        Label("Liked Videos", systemImage: "hand.thumbsup")
                    }

                    NavigationLink(value: PlaylistRoute(
                        playlistId: YouTubeFeeds.watchLaterPlaylistId,
                        title: "Watch Later"
                    )) {
                        Label("Watch Later", systemImage: "clock")
                    }

                    NavigationLink(value: LibraryRoute.playlists) {
                        Label("Your Playlists", systemImage: "play.square.stack")
                    }

                    NavigationLink(value: LibraryRoute.saved) {
                        Label("Saved Videos", systemImage: "bookmark")
                    }

                    NavigationLink(value: LibraryRoute.subscriptions) {
                        Label("Subscriptions", systemImage: "person.2")
                    }
                }
        }
        .navigationTitle("You")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: LibraryRoute.self) { route in
            switch route {
            case .history:
                HistoryListView(model: model, onPlayVideo: { video in
                    playerManager.playNow(video)
                })
            case .likes:
                LikesListView(model: model)
            case .playlists:
                PlaylistsView()
            case .saved:
                SavedListView(onPlayVideo: { video in
                    playerManager.playNow(video)
                })
            case .subscriptions:
                SubscribedChannelsView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    session.isShowingAccountSheet = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Account and settings")
            }
        }
        .task(id: session.state) {
            // As a tab this view reappears on every tab switch; only refetch
            // when the account actually changed. Pull to refresh in the lists
            // still reloads on demand.
            let state = session.state
            guard loadedForState != state else { return }
            if session.isSignedIn {
                async let h: () = model.refreshHistory(using: session)
                async let l: () = model.refreshLikes(using: session)
                _ = await (h, l)
            } else {
                model.clearRemote()
            }
            // A tab switch mid-load cancels the task; load again next time.
            if !Task.isCancelled {
                loadedForState = state
            }
        }
    }

    /// YouTube's "You" header: avatar, display name and handle; tapping it
    /// opens the account sheet (or sign-in when signed out).
    private var profileHeader: some View {
        Button {
            if session.isSignedIn {
                session.isShowingAccountSheet = true
            } else {
                session.requestSignIn()
            }
        } label: {
            HStack(spacing: 14) {
                profileAvatar
                    .frame(width: 56, height: 56)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.account?.name ?? "Guest")
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)

                    if let handle = session.account?.channelHandle, !handle.isEmpty {
                        Text(ChannelHandle.display(handle))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if !session.isSignedIn {
                        Text("Not signed in")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if !session.isSignedIn {
                    Text("Sign In")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var profileAvatar: some View {
        if let thumbnailUrl = session.account?.thumbnailUrl,
           let url = URL(string: thumbnailUrl) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    profileAvatarFallback
                }
            }
        } else {
            profileAvatarFallback
        }
    }

    private var profileAvatarFallback: some View {
        Circle()
            .fill(TopiTheme.chip)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.title2)
                    .foregroundStyle(TopiTheme.textSecondary)
            }
    }
}

struct HistoryListView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Bindable var model: LibraryModel
    let onPlayVideo: (YouTubeVideo) -> Void

    var body: some View {
        let items = model.mergedHistory(local: session.localHistory)
        Group {
            if model.isLoadingHistory && items.isEmpty {
                ProgressView("Loading watch history…")
                    .frame(maxHeight: .infinity)
            } else if let error = model.historyError, items.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load history", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refreshHistory(using: session) }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if items.isEmpty {
                ContentUnavailableView {
                    Label("No watch history", systemImage: "clock")
                } description: {
                    Text(session.isSignedIn
                         ? "Videos you watch will appear here."
                         : "Videos you watch in Topi appear here. Sign in to sync your YouTube history.")
                } actions: {
                    if !session.isSignedIn {
                        Button("Sign In") {
                            session.requestSignIn()
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                        .foregroundStyle(.white)
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        if !session.isSignedIn {
                            HStack {
                                Text("Showing local watch history")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Sign In to Sync") {
                                    session.requestSignIn()
                                }
                                .font(.footnote.weight(.semibold))
                            }
                        }

                        ForEach(items, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                onPlayVideo(video)
                            }
                            .onAppear {
                                if video.videoId == items.last?.videoId {
                                    Task { await model.loadMoreHistory(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMoreHistory {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .refreshable {
                    await model.refreshHistory(using: session)
                }
            }
        }
        .navigationTitle("Watch History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !session.localHistory.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear Local", role: .destructive) {
                        session.clearLocalHistory()
                    }
                }
            }
        }
    }
}

struct SavedListView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    let onPlayVideo: (YouTubeVideo) -> Void

    var body: some View {
        Group {
            if session.savedVideos.isEmpty {
                ContentUnavailableView {
                    Label("No saved videos", systemImage: "bookmark")
                } description: {
                    Text("Tap the bookmark icon on a video to save it here.")
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        ForEach(session.savedVideos, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                onPlayVideo(video)
                            }
                            .contextMenu {
                                Button("Remove", systemImage: "bookmark.slash", role: .destructive) {
                                    session.toggleSave(for: video)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .navigationTitle("Saved Videos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LikesListView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Bindable var model: LibraryModel

    var body: some View {
        Group {
            if !session.isSignedIn {
                ContentUnavailableView {
                    Label("Sign in for Liked Videos", systemImage: "hand.thumbsup.fill")
                } description: {
                    Text("Sign in with your YouTube account to view and manage your liked videos.")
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
            } else if model.isLoadingLikes && model.likedVideos.isEmpty {
                ProgressView("Loading liked videos…")
                    .frame(maxHeight: .infinity)
            } else if let error = model.likesError, model.likedVideos.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load liked videos", systemImage: "hand.thumbsup")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refreshLikes(using: session) }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if model.likedVideos.isEmpty {
                ContentUnavailableView(
                    "No liked videos",
                    systemImage: "hand.thumbsup",
                    description: Text("Videos you like will appear here.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        PlaylistPlayButtons {
                            playLikes(from: 0)
                        } onShuffle: {
                            playLikes(from: 0, shuffled: true)
                        }

                        ForEach(Array(model.likedVideos.enumerated()), id: \.element.videoId) { index, video in
                            VideoRowView(video: video) {
                                playLikes(from: index)
                            }
                            .onAppear {
                                if video.videoId == model.likedVideos.last?.videoId {
                                    Task { await model.loadMoreLikes(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMoreLikes {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .refreshable {
                    await model.refreshLikes(using: session)
                }
            }
        }
        .navigationTitle("Liked Videos")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Opening this before the You tab's load finished cancels that
            // load; fetch here so the list isn't left empty.
            if model.likedVideos.isEmpty, model.likesError == nil {
                await model.refreshLikes(using: session)
            }
        }
    }

    /// Liked videos are the "LL" playlist: play on through them.
    private func playLikes(from index: Int, shuffled: Bool = false) {
        playerManager.playPlaylist(
            id: YouTubeFeeds.likedVideosPlaylistId,
            title: "Liked Videos",
            videos: model.likedVideos,
            startAt: index,
            continuation: model.likesContinuation,
            shuffled: shuffled
        )
    }
}
