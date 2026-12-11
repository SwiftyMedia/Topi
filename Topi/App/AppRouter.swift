//
//  AppRouter.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Observation
import SwiftUI
import SwiftyTube

enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case home
    case shorts
    case subscriptions
    case library
    case search

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .shorts: return "Shorts"
        case .subscriptions: return "Subscriptions"
        case .library: return "Library"
        case .search: return "Search"
        }
    }
}

extension EnvironmentValues {
    /// The tab a view sits in, set on each tab's root.
    @Entry var appTab: AppTab?
}

/// A channel page. Title and avatar are what the opener already knows, shown
/// until the page loads.
struct ChannelRoute: Hashable {
    let channelId: String
    var title: String?
    var avatarURL: String?
}

struct PlaylistRoute: Hashable {
    let playlistId: String
    let title: String
}

/// Every channel you subscribe to, A–Z, and your groups of them
struct AllSubscriptionsRoute: Hashable {}

struct NotificationsRoute: Hashable {}

/// A Shorts pager over a fixed list, starting at `startIndex`.
struct ShortsRoute: Hashable {
    let videos: [YouTubeVideo]
    let startIndex: Int
}

/// Each tab's navigation path, so a page can be pushed from outside the
/// tab's own views: the watch page sits in an overlay above all of them.
///
/// Every push in a tab stack goes by value. A view-based `NavigationLink`
/// can be replaced when a value is pushed on top of it.
@MainActor
@Observable
final class AppRouter {
    /// Starts on the tab picked in Settings
    var selectedTab: AppTab = TopiSettings.shared.startTab {
        didSet {
            if oldValue != selectedTab, oldValue != .search { previousTab = oldValue }
        }
    }
    /// The last tab before Search, where swiping back out of Search goes
    private(set) var previousTab: AppTab = .home

    /// Search has no close button: swiping back from its edge returns to the tab you came from
    func leaveSearch() {
        let hidden = previousTab == .shorts && TopiSettings.shared.hideShorts
        selectedTab = hidden || previousTab == .search ? .home : previousTab
    }
    private var paths: [AppTab: NavigationPath] = [:]

    /// The channel page now on screen, if any. Pages report themselves on
    /// appear, so opening the channel you're already on just collapses the
    /// player instead of stacking a copy.
    private var visibleChannel: (page: UUID, channelId: String)?

    func path(for tab: AppTab) -> Binding<NavigationPath> {
        Binding(
            get: { self.paths[tab] ?? NavigationPath() },
            set: { self.paths[tab] = $0 }
        )
    }

    /// Pushes a page onto the current tab's stack.
    func push(_ value: some Hashable) {
        paths[selectedTab, default: NavigationPath()].append(value)
    }

    /// Opens a channel page in the current tab, minimizing the player first
    /// so the page is visible.
    func openChannel(_ route: ChannelRoute, player: TopiPlayerManager) {
        guard !route.channelId.isEmpty else { return }
        minimize(player)
        guard visibleChannel?.channelId != route.channelId else { return }
        paths[selectedTab, default: NavigationPath()].append(route)
    }

    /// Pushes a page from over the player, minimizing it so the page shows
    func openPage(_ value: some Hashable, player: TopiPlayerManager) {
        minimize(player)
        push(value)
    }

    private func minimize(_ player: TopiPlayerManager) {
        guard player.isExpanded else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            player.isExpanded = false
        }
    }

    func channelPageAppeared(_ page: UUID, channelId: String) {
        visibleChannel = (page, channelId)
    }

    func channelPageDisappeared(_ page: UUID) {
        // The next page can appear before this one disappears.
        if visibleChannel?.page == page {
            visibleChannel = nil
        }
    }
}

extension View {
    /// Pages any tab can push: channels, playlists, a Shorts list.
    /// Apply once, inside each tab's `NavigationStack`.
    func appDestinations() -> some View {
        self
            .navigationDestination(for: ChannelRoute.self) { route in
                ChannelView(route: route)
            }
            .navigationDestination(for: PlaylistRoute.self) { route in
                PlaylistVideosView(playlistId: route.playlistId, title: route.title)
            }
            .navigationDestination(for: ShortsRoute.self) { route in
                ShortsListView(videos: route.videos, startIndex: route.startIndex)
            }
            .navigationDestination(for: AllSubscriptionsRoute.self) { _ in
                AllSubscriptionsView()
            }
            .navigationDestination(for: NotificationsRoute.self) { _ in
                NotificationsView()
            }
            .navigationDestination(for: HashtagRoute.self) { route in
                HashtagView(route: route)
            }
            .navigationDestination(for: PostRoute.self) { route in
                PostDetailView(route: route)
            }
    }
}
