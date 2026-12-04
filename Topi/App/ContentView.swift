//
//  ContentView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI

struct ContentView: View {
    @State private var router = AppRouter()
    @State private var session = YouTubeAccountSession()
    @State private var playerManager = TopiPlayerManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $router.selectedTab) {
            // Icons only: the symbols say enough, and the bar stays slim.
            Tab(value: AppTab.home) {
                YouTubeLoginView()
                    .environment(\.appTab, .home)
            } label: {
                TabIcon(title: "Home", systemImage: "house")
            }

            Tab(value: AppTab.shorts) {
                YouTubeShortsView()
                    .environment(\.appTab, .shorts)
            } label: {
                TabIcon(title: "Shorts", systemImage: "play.rectangle.on.rectangle")
            }

            Tab(value: AppTab.subscriptions) {
                SubscriptionsView()
                    .environment(\.appTab, .subscriptions)
            } label: {
                TabIcon(title: "Subscriptions", systemImage: "rectangle.stack.badge.play")
            }

            Tab(value: AppTab.library) {
                NavigationStack(path: router.path(for: .library)) {
                    LibraryView()
                        .appDestinations()
                }
                .environment(\.appTab, .library)
            } label: {
                TabIcon(title: "Library", systemImage: "books.vertical")
            }

            // Search sits apart at the trailing end, where the thumb rests.
            Tab(value: AppTab.search, role: .search) {
                NavigationStack(path: router.path(for: .search)) {
                    YouTubeSearchView()
                        .appDestinations()
                }
                .environment(\.appTab, .search)
            }
        }
        .tint(.primary)
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay {
            if playerManager.isExpanded && playerManager.currentVideo != nil {
                PersistentYouTubePlayerView {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        playerManager.isExpanded = false
                    }
                }
                // The overlay sits outside the tab view, so it needs its own tint.
                .tint(.primary)
                .transition(.move(edge: .bottom))
            } else if playerManager.currentVideo != nil {
                FloatingMiniPlayer(isHidden: floatingPlayerHidden) {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        playerManager.isExpanded = true
                    }
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        // Above the tab bar, and above the mini player when it's showing.
        .toastHost(bottomPadding: showsFloatingPlayer ? 220 : 90)
        .environment(session)
        .environment(playerManager)
        .environment(router)
        .task {
            playerManager.attach(session: session)
            await session.loadSavedSessionIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            // Save cookies YouTube rotated during this session before the
            // app can be suspended or killed.
            if phase != .active {
                Task { await session.persistRotatedAuth() }
            }
        }
        .sheet(isPresented: $session.isShowingAccountSheet) {
            AccountSettingsView()
                .environment(session)
                .environment(playerManager)
        }
        .sheet(isPresented: $session.isShowingWebLogin, onDismiss: cancelPendingSignIn) {
            NavigationStack {
                YouTubeLoginWebView { loginSession in
                    Task { await session.finishLogin(with: loginSession) }
                }
                .ignoresSafeArea()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            session.cancelSignIn()
                        }
                    }
                }
            }
        }
    }

    /// Shorts have their own player, so the floating one hides over them,
    /// going by the selected tab so it's settled in the same frame. It's
    /// hidden in place rather than removed, so it comes back paused, where
    /// you left it, with no rebuild.
    private var floatingPlayerHidden: Bool {
        playerManager.isShowingShorts(in: router.selectedTab)
    }

    private var showsFloatingPlayer: Bool {
        playerManager.currentVideo != nil && !playerManager.isExpanded && !floatingPlayerHidden
    }

    private func cancelPendingSignIn() {
        if case .signingIn = session.state {
            session.cancelSignIn()
        }
    }
}

/// A tab bar icon with its name kept for VoiceOver.
private struct TabIcon: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .accessibilityLabel(Text(title))
    }
}
