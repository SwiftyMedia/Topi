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
            Tab(value: AppTab.home) {
                YouTubeLoginView()
            } label: {
                Image(systemName: "house")
            }

            Tab(value: AppTab.shorts) {
                YouTubeShortsView()
            } label: {
                Image(systemName: "play.rectangle")
            }

            Tab(value: AppTab.subscriptions) {
                SubscriptionsView()
            } label: {
                Image(systemName: "play.square.stack")
            }

            Tab(value: AppTab.library) {
                NavigationStack(path: router.path(for: .library)) {
                    LibraryView()
                        .appDestinations()
                }
            } label: {
                Image(systemName: "person.crop.circle")
                    .accessibilityLabel("You")
            }

            Tab(value: AppTab.search) {
                NavigationStack(path: router.path(for: .search)) {
                    YouTubeSearchView()
                        .appDestinations()
                }
            } label: {
                Image(systemName: "magnifyingglass")
            }

        }
        .tint(.primary)
        .tabBarMinimizeBehavior(.never)
        .overlay {
            if playerManager.isExpanded && playerManager.currentVideo != nil {
                PersistentYouTubePlayerView {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        playerManager.isExpanded = false
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if playerManager.currentVideo != nil {
                FloatingMiniPlayer {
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
        .toastHost(bottomPadding: playerManager.currentVideo != nil && !playerManager.isExpanded ? 220 : 90)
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
        .sheet(isPresented: $session.isShowingWebLogin, onDismiss: {
            if case .signingIn = session.state {
                session.cancelSignIn()
            }
        }) {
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
}
