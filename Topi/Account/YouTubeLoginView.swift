//
//  YouTubeLoginView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct YouTubeLoginView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @State private var model = YouTubeLoginModel()

    @State private var filter: HomeFilter = .all

    var body: some View {
        NavigationStack(path: router.path(for: .home)) {
            VStack(spacing: 0) {
                TabHeader("Home") { AccountButton() }
                homeView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(TopiTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations()
        }
        .task(id: session.state) {
            switch session.state {
            case .signedOut, .signedIn:
                await model.refreshHome(using: session)
            case .loading, .signingIn:
                break
            }
        }
    }

    @ViewBuilder
    private var homeView: some View {
        switch session.state {
        case .loading, .signingIn:
            TopiLoadingView()
        case .signedOut, .signedIn:
            if model.isLoadingRecommendations && model.recommendations.isEmpty {
                TopiLoadingView()
            } else if let recommendationError = model.recommendationError,
                      model.recommendations.isEmpty {
                TopiMessageView(
                    title: "Couldn’t load your feed",
                    systemImage: "wifi.exclamationmark",
                    message: recommendationError,
                    actionTitle: "Try Again"
                ) {
                    Task { await model.refreshHome(using: session) }
                }
            } else {
                feed
            }
        }
    }

    private var feed: some View {
        let videos = filter.apply(to: FeedPreferences.visible(model.recommendations))
        return ScrollView {
            LazyVStack(spacing: TopiTheme.feedSpacing, pinnedViews: []) {
                filterChips
                    .padding(.bottom, -8)

                if videos.isEmpty {
                    TopiMessageView(
                        title: filter.emptyTitle,
                        systemImage: "line.3.horizontal.decrease.circle",
                        message: model.isGuestFeed && filter == .all
                            ? "Search for something to watch. Home fills in from what you watch."
                            : "Pull to refresh, or pick another filter."
                    )
                    .padding(.top, 60)
                }

                ForEach(videos, id: \.videoId) { video in
                    VideoRowView(video: video) {
                        playerManager.playNow(video)
                    }
                    .dimmedIfWatched(video)
                    .onAppear {
                        if video.videoId == videos.last?.videoId {
                            Task { await model.loadMoreHome(using: session) }
                        }
                    }
                }

                if model.isLoadingMoreRecommendations {
                    ProgressView()
                        .padding(.vertical, 12)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await model.refreshHome(using: session)
        }
    }

    /// Quick filters over the feed: hide Shorts, only live, only new.
    private var filterChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(HomeFilter.allCases) { option in
                    Button(option.title) {
                        TopiHaptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) { filter = option }
                    }
                    .buttonStyle(.topiChip(selected: filter == option))
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }
}

/// The chips above the home feed.
enum HomeFilter: String, CaseIterable, Identifiable {
    case all
    case videos
    case live
    case unwatched

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .videos: return "Videos"
        case .live: return "Live"
        case .unwatched: return "New to you"
        }
    }

    var emptyTitle: String {
        switch self {
        case .all: return "Nothing here yet"
        case .videos: return "No videos yet"
        case .live: return "No one’s live right now"
        case .unwatched: return "You’ve seen all of these"
        }
    }

    @MainActor
    func apply(to videos: [YouTubeVideo]) -> [YouTubeVideo] {
        switch self {
        case .all:
            return videos
        case .videos:
            return videos.filter { !$0.isShort && !$0.isLive }
        case .live:
            return videos.filter(\.isLive)
        case .unwatched:
            let store = PlaybackProgressStore.shared
            return videos.filter {
                store.watchedFraction(for: $0.videoId, durationSeconds: $0.durationSeconds) == nil
            }
        }
    }
}
