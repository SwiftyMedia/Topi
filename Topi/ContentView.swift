import SwiftUI

struct ContentView: View {
    @State private var selectedTab = AppTab.home

    var body: some View {
        TabView(selection: $selectedTab) {
            YouTubeLoginView()
                .tabItem {
                    Image(systemName: "house.fill")
                }
            .tag(AppTab.home)

            NavigationStack {
                EmptyTabView(title: "Shorts", systemImage: "play.rectangle.on.rectangle.fill")
            }
            .tabItem {
                Image(systemName: "play.rectangle.fill")
            }
            .tag(AppTab.shorts)

            NavigationStack {
                EmptyTabView(title: "Search", systemImage: "magnifyingglass")
            }
            .tabItem {
                Image(systemName: "magnifyingglass")
            }
            .tag(AppTab.search)

            NavigationStack {
                EmptyTabView(title: "Subscriptions", systemImage: "bell.fill")
            }
            .tabItem {
                Image(systemName: "bell.fill")
            }
            .tag(AppTab.subscriptions)
        }
        .tint(.primary)
    }
}

private enum AppTab: Hashable {
    case home
    case shorts
    case search
    case subscriptions
}

private struct EmptyTabView: View {
    let title: String
    let systemImage: String

    var body: some View {
        ContentUnavailableView(title, systemImage: systemImage)
            .navigationTitle(title)
    }
}
