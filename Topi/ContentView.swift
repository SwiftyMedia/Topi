import SwiftUI

struct ContentView: View {
    @State private var selectedTab = AppTab.home
    @State private var session = YouTubeAccountSession()
    @State private var playerManager = TopiPlayerManager()

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(value: AppTab.home) {
                YouTubeLoginView()
            } label: {
                Label("Home", systemImage: "house.fill")
                    .labelStyle(.iconOnly)
            }

            Tab(value: AppTab.shorts) {
                YouTubeShortsView()
            } label: {
                Label("Shorts", systemImage: "play.rectangle.fill")
                    .labelStyle(.iconOnly)
            }

            Tab(value: AppTab.subscriptions) {
                SubscriptionsView()
            } label: {
                Label("Subscriptions", systemImage: "bell.fill")
                    .labelStyle(.iconOnly)
            }

            Tab(value: AppTab.library) {
                LibraryView()
            } label: {
                Label("Library", systemImage: "play.rectangle.stack.fill")
                    .labelStyle(.iconOnly)
            }
        }
        .tint(.primary)
        .tabBarMinimizeBehavior(.never)
        .tabViewBottomAccessory(isEnabled: playerManager.currentVideo != nil && !playerManager.isExpanded) {
            MiniPlayerBar {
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
        }
        .overlay {
            if playerManager.isExpanded && playerManager.currentVideo != nil {
                PersistentYouTubePlayerView {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        playerManager.isExpanded = false
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .environment(session)
        .environment(playerManager)
        .task {
            playerManager.attach(session: session)
            await session.loadSavedSessionIfNeeded()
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

    private func tabLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
    }
}

private enum AppTab: Hashable {
    case home
    case shorts
    case subscriptions
    case library
}
