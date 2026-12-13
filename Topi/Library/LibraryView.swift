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
    case downloads
}

struct LibraryView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var model = LibraryModel()
    @State private var downloads = TopiDownloads.shared
    @State private var loadedForState: YouTubeAccountSession.State?
    @State private var isConfirmingSignOut = false
    @State private var isSigningOut = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    private let tileColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        VStack(spacing: 0) {
            // No account picture here: the account card below is the account.
            TabHeader("Library") {
                Button {
                    session.isShowingAccountSheet = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
            library
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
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
            case .downloads:
                DownloadsView()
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

    private var library: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                // A wide screen fits the account and the three lists in one row, not a card stretched across it
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        accountCard
                            .frame(width: 300)
                        tiles
                    }
                    VStack(spacing: 28) {
                        accountCard
                        LazyVGrid(columns: tileColumns, spacing: 10) {
                            tiles
                        }
                    }
                }
                .padding(.horizontal, TopiTheme.pagePadding)

                // Saved videos, which play without a connection; there once anything is downloaded
                if !downloads.items.isEmpty {
                    let pending = downloads.pendingItems.count
                    carousel(
                        title: "Downloads",
                        videos: downloads.finishedItems.prefix(15).map(downloads.displayVideo(for:)),
                        route: .downloads,
                        emptyMessage: pending == 1 ? "1 video downloading." : "\(pending) videos downloading."
                    ) { video in
                        // The saved thumbnail stays out of the watch history
                        playerManager.playNow(downloads.playableFile(for: video.videoId)?.video ?? video)
                    }
                }

                carousel(
                    title: "History",
                    videos: Array(model.mergedHistory(local: session.localHistory).prefix(15)),
                    route: .history,
                    emptyMessage: "Videos you watch will show up here."
                ) { video in
                    playerManager.playNow(video)
                }

                if session.isSignedIn {
                    carousel(
                        title: "Liked videos",
                        videos: Array(model.likedVideos.prefix(15)),
                        route: .likes,
                        emptyMessage: model.isLoadingLikes ? nil : "Videos you like will show up here."
                    ) { video in
                        playerManager.playNow(video)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        // Here, not on the card: the card is built twice above
        .confirmationDialog(
            "Sign out of YouTube?",
            isPresented: $isConfirmingSignOut,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                Task {
                    isSigningOut = true
                    await session.signOut()
                    isSigningOut = false
                }
            }
        } message: {
            Text("Your local watch history stays on this device.")
        }
        .refreshable {
            guard session.isSignedIn else { return }
            async let h: () = model.refreshHistory(using: session)
            async let l: () = model.refreshLikes(using: session)
            _ = await (h, l)
        }
    }

    /// The account, like Trop's: picture and name, with Logout on the
    /// right (Login when signed out). The card itself doesn't open anything.
    private var accountCard: some View {
        HStack(spacing: 14) {
            AvatarView(urlString: session.account?.thumbnailUrl, size: 48)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.isSignedIn ? (session.account?.name ?? "YouTube") : "Guest")
                    .font(.headline)
                    .lineLimit(1)
                if TopiSettings.shared.isHistoryPaused {
                    Label("History paused", systemImage: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if session.isSignedIn {
                Button {
                    isConfirmingSignOut = true
                } label: {
                    if isSigningOut {
                        ProgressView()
                    } else {
                        Text("Logout")
                    }
                }
                .buttonStyle(.glass)
                .tint(TopiTheme.accent)
                .disabled(isSigningOut)
            } else {
                Button("Login") {
                    session.requestSignIn()
                }
                .buttonStyle(.glassProminent)
                .tint(TopiTheme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .topiGlassCard()
    }

    @ViewBuilder
    private var tiles: some View {
        Group {
            NavigationLink(value: PlaylistRoute(
                playlistId: YouTubeFeeds.watchLaterPlaylistId,
                title: "Watch later"
            )) {
                LibraryTile(title: "Watch later", systemImage: "clock.fill", tint: .orange)
            }
            NavigationLink(value: LibraryRoute.likes) {
                LibraryTile(title: "Liked", systemImage: "hand.thumbsup.fill", tint: TopiTheme.accent)
            }
            NavigationLink(value: LibraryRoute.playlists) {
                LibraryTile(title: "Playlists", systemImage: "music.note.list", tint: .blue)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func carousel(
        title: String,
        videos: [YouTubeVideo],
        route: LibraryRoute,
        emptyMessage: String?,
        onPlay: @escaping (YouTubeVideo) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.topiSection)
                Spacer()
                NavigationLink(value: route) {
                    Text("See all")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TopiTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, TopiTheme.pagePadding)

            if videos.isEmpty {
                if let emptyMessage {
                    Text(emptyMessage)
                        .font(.topiMeta)
                        .foregroundStyle(TopiTheme.textSecondary)
                        .padding(.horizontal, TopiTheme.pagePadding)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(videos, id: \.videoId) { video in
                            Button {
                                onPlay(video)
                            } label: {
                                CarouselVideoCard(video: video, width: sizeClass == .regular ? 240 : 168)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, TopiTheme.pagePadding)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

/// A big tap target for one of the library's lists; on an iPad the icon sits beside the name, so the tile isn't mostly empty
private struct LibraryTile: View {
    let title: String
    let systemImage: String
    let tint: Color

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let layout = sizeClass == .regular
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .topiGlassCard(interactive: true)
        .topiPointerLift(cornerRadius: 16)
    }
}

/// A video in a sideways row: thumbnail, then title and channel under it.
struct CarouselVideoCard: View {
    let video: YouTubeVideo
    var width: CGFloat = 168

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VideoThumbnailImage(video: video)
            .frame(width: width, height: width * 9 / 16)
            .overlay(alignment: .bottom) {
                if !video.isLive {
                    WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds, youTubePercent: video.watchedPercent)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: TopiTheme.smallThumbRadius, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let badge = video.badgeText {
                    DurationBadge(text: badge, isLive: video.isLive)
                        .padding(5)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                VideoTitleText(video: video)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let channel = video.channelTitle, !channel.isEmpty {
                    Text(channel)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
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
                    .buttonStyle(.topiProminent)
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
                        .buttonStyle(.topiProminent)
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: TopiTheme.feedSpacing) {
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

                        VideoGrid {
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

struct LikesListView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Bindable var model: LibraryModel

    var body: some View {
        Group {
            if session.isSignedIn, !model.likedVideos.isEmpty {
                PlaylistPage(
                    title: "Liked videos",
                    systemImage: "hand.thumbsup",
                    videos: model.likedVideos,
                    totalCount: model.likesTotalCount,
                    hasMore: model.likesContinuation != nil,
                    isLoadingMore: model.isLoadingMoreLikes,
                    onPlay: playLikes(from:shuffled:),
                    onReachEnd: { Task { await model.loadMoreLikes(using: session) } },
                    onRefresh: { await model.refreshLikes(using: session) }
                )
            } else {
                emptyState
                    .background(TopiTheme.background.ignoresSafeArea())
                    .navigationTitle("Liked videos")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Opening this before the Library tab's load finished cancels
            // that load; fetch here so the list isn't left empty.
            if model.likedVideos.isEmpty, model.likesError == nil {
                await model.refreshLikes(using: session)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !session.isSignedIn {
            TopiMessageView(
                title: "Sign in for Liked Videos",
                systemImage: "hand.thumbsup.fill",
                message: "Sign in with your YouTube account to view and manage your liked videos.",
                actionTitle: "Sign In"
            ) {
                session.requestSignIn()
            }
        } else if model.isLoadingLikes {
            TopiLoadingView()
        } else if let error = model.likesError {
            TopiMessageView(
                title: "Couldn’t load liked videos",
                systemImage: "hand.thumbsup",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await model.refreshLikes(using: session) }
            }
        } else {
            TopiMessageView(
                title: "No liked videos",
                systemImage: "hand.thumbsup",
                message: "Videos you like will appear here."
            )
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
