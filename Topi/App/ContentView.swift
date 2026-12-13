//
//  ContentView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct ContentView: View {
    @State private var router = AppRouter()
    @State private var session = YouTubeAccountSession.shared
    @State private var playerManager = TopiPlayerManager()
    @State private var settings = TopiSettings.shared
    @State private var notifications = NotificationsModel.shared
    /// Set on going to the background, for the inbox check on return
    @State private var wasInBackground = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        TabView(selection: $router.selectedTab) {
            // Icons only: the symbols say enough, and the bar stays slim.
            Tab(value: AppTab.home) {
                HomeView()
                    .tabRoot(.home)
            } label: {
                TabIcon(title: "Home", systemImage: "house")
            }

            if !settings.hideShorts {
                Tab(value: AppTab.shorts) {
                    YouTubeShortsView()
                        .tabRoot(.shorts)
                } label: {
                    TabIcon(title: "Shorts", systemImage: "play.rectangle.on.rectangle")
                }
            }

            Tab(value: AppTab.subscriptions) {
                SubscriptionsView()
                    .tabRoot(.subscriptions)
            } label: {
                TabIcon(title: "Subscriptions", systemImage: "rectangle.stack.badge.play")
            }

            Tab(value: AppTab.library) {
                NavigationStack(path: router.path(for: .library)) {
                    LibraryView()
                        .appDestinations()
                }
                .tabRoot(.library)
            } label: {
                TabIcon(title: "Library", systemImage: "books.vertical")
            }

            // A plain tab, not `role: .search`, which splits it into its own circle; one bar, as in Trop
            Tab(value: AppTab.search) {
                NavigationStack(path: router.path(for: .search)) {
                    YouTubeSearchView()
                        .appDestinations()
                }
                .tabRoot(.search)
            } label: {
                TabIcon(title: "Search", systemImage: "magnifyingglass")
            }
        }
        // The selected tab in red, as in Trop; `tabRoot` keeps the pages themselves black and white
        .tint(TopiTheme.accent)
        // iPad: a top tab bar that opens into a sidebar; iPhone keeps its bottom bar
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.never)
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
        .environment(notifications)
        // For the keyboard shortcuts in the menu bar
        .focusedSceneValue(\.topiPlayer, playerManager)
        .focusedSceneValue(\.topiRouter, router)
        .focusedSceneValue(\.topiSession, session)
        .task {
            applyTheme(settings.theme)
            playerManager.attach(session: session)
            TopiDownloads.shared.attach(session: session)
            await session.client.updateLocale(settings.youtubeLocale)
            await session.loadSavedSessionIfNeeded()
        }
        // The bell's count follows the account, cleared on sign-out or a switch, and is checked again on return
        .task(id: session.state) {
            await notifications.refresh(session: session)
            if session.isSignedIn {
                await NotificationAlerts.shared.askForPermissionIfNeeded()
            }
        }
        // A tapped system notification, including one that launched Topi
        .onChange(of: notifications.pendingOpen, initial: true) { _, notification in
            guard let notification else { return }
            notifications.pendingOpen = nil
            NotificationOpener(session: session, playerManager: playerManager, router: router, openURL: openURL)
                .open(notification)
        }
        .onChange(of: settings.theme) { _, theme in
            applyTheme(theme)
        }
        .onChange(of: settings.effectiveRegion) {
            Task { await session.client.updateLocale(settings.youtubeLocale) }
        }
        .onChange(of: settings.hideShorts) { _, hidden in
            if hidden, router.selectedTab == .shorts {
                router.selectedTab = .home
            }
        }
        .onChange(of: scenePhase) { oldPhase, phase in
            playerManager.scenePhaseChanged(from: oldPhase, to: phase)
            // Save cookies YouTube rotated during this session before the
            // app can be suspended or killed.
            if phase != .active {
                Task { await session.persistRotatedAuth() }
                if phase == .background { wasInBackground = true }
            } else if wasInBackground {
                // iOS usually returns through inactive, so the old phase can't tell
                wasInBackground = false
                TopiDownloads.shared.becameActive()
                Task { await notifications.refresh(session: session) }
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

    /// Set on the window rather than with `preferredColorScheme`, so menus,
    /// alerts and sheets follow it too, and System hands back to the device.
    private func applyTheme(_ theme: AppearanceTheme) {
        let style: UIUserInterfaceStyle = switch theme {
        case .system: .unspecified
        case .dark: .dark
        case .light: .light
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    private func cancelPendingSignIn() {
        if case .signingIn = session.state {
            session.cancelSignIn()
        }
    }
}

private extension View {
    /// A tab's page: tells it which tab it's in, and undoes the bar's red tint inside it
    func tabRoot(_ tab: AppTab) -> some View {
        environment(\.appTab, tab)
            .tint(.primary)
    }
}

/// A tab bar icon with its name kept for VoiceOver; the iPad's tab bar and sidebar show the name too
private struct TabIcon: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            Label(title, systemImage: systemImage)
        } else {
            Image(systemName: systemImage)
                .accessibilityLabel(Text(title))
        }
    }
}
