//
//  NotificationsView.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube's notification inbox, newest first; opening marks read as in Trop, but new ones keep their dot
struct NotificationsView: View {
    @Environment(NotificationsModel.self) private var model
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL

    /// Unread when they showed here
    @State private var unreadOnOpen: Set<String> = []
    /// Loaded once per visit, so coming back from a pushed page keeps the pages and scroll
    @State private var hasLoaded = false
    /// Not under a pushed page or on another tab
    @State private var isOnScreen = false

    var body: some View {
        content
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                isOnScreen = true
                markSeen()
            }
            .onDisappear { isOnScreen = false }
            .task(id: session.isSignedIn) {
                guard session.isSignedIn, !hasLoaded else { return }
                await model.load(session: session)
                // Cancelled by leaving early, so the next appearance tries again
                if !Task.isCancelled { hasLoaded = true }
            }
            // Ones arriving while it's open count as seen too
            .onChange(of: model.items) {
                if isOnScreen { markSeen() }
            }
    }

    private func markSeen() {
        unreadOnOpen.formUnion(model.items.filter { !$0.isRead }.map(\.id))
        model.markAllSeen()
    }

    @ViewBuilder
    private var content: some View {
        if !session.isSignedIn {
            ContentUnavailableView {
                Label("Sign in for notifications", systemImage: "bell")
            } description: {
                Text("New uploads from your subscriptions and replies to your comments show up here.")
            } actions: {
                Button("Sign In") { session.requestSignIn() }
                    .buttonStyle(TopiProminentStyle())
            }
        } else {
            switch model.status {
            case .idle, .loading:
                TopiLoadingView()
            case .failed(let message):
                TopiMessageView(
                    title: "Couldn’t load notifications",
                    systemImage: "bell.slash",
                    message: message,
                    actionTitle: "Try Again"
                ) {
                    Task { await model.load(session: session) }
                }
            case .ready:
                if model.items.isEmpty {
                    ContentUnavailableView(
                        "No Notifications",
                        systemImage: "bell",
                        description: Text("You’re all caught up.")
                    )
                } else {
                    list
                }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, notification in
                // Each heading as on youtube.com, as a row so it scrolls away instead of covering rows
                if let title = notification.section, index == 0 || model.items[index - 1].section != title {
                    Text(title)
                        .font(.headline)
                        .padding(.top, 8)
                        .listRowSeparator(.hidden)
                        .accessibilityAddTraits(.isHeader)
                }
                Button {
                    open(notification)
                } label: {
                    NotificationRow(notification: notification, isUnread: unreadOnOpen.contains(notification.id))
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: TopiTheme.pagePadding))
                .contextMenu { rowMenu(notification) }
                .swipeActions(edge: .trailing) {
                    if notification.hideRequest != nil {
                        Button("Hide", systemImage: "eye.slash") { hide(notification) }
                            .tint(.gray)
                    }
                }
                .onAppear {
                    if notification.id == model.items.last?.id, model.canLoadMore {
                        Task { await model.loadMore(session: session) }
                    }
                }
            }
            if model.isLoadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .refreshable { await model.load(session: session) }
    }

    /// youtube.com's ⋮ menu for a row: hide it, or turn off what it's from
    @ViewBuilder
    private func rowMenu(_ notification: YouTubeNotification) -> some View {
        if notification.hideRequest != nil {
            Button("Hide Notification", systemImage: "eye.slash") { hide(notification) }
        }
        ForEach(notification.optOuts ?? [], id: \.self) { optOut in
            Button(optOut.title, systemImage: "bell.slash") {
                Task {
                    let done = await model.optOut(optOut, session: session)
                    ToastCenter.shared.show(
                        done ? "Turned off" : "Notifications couldn’t be turned off",
                        systemImage: done ? "bell.slash" : nil
                    )
                }
            }
        }
    }

    private func hide(_ notification: YouTubeNotification) {
        Task {
            if await !model.hide(notification, session: session) {
                ToastCenter.shared.show("The notification couldn’t be hidden")
            }
        }
    }

    private func open(_ notification: YouTubeNotification) {
        unreadOnOpen.remove(notification.id)
        model.markOpened(notification, session: session)
        NotificationOpener(session: session, playerManager: playerManager, router: router, openURL: openURL)
            .open(notification)
    }
}

/// Takes a notification to what it's about, from the inbox or a tapped system notification
struct NotificationOpener {
    let session: YouTubeAccountSession
    let playerManager: TopiPlayerManager
    let router: AppRouter
    let openURL: OpenURLAction

    /// Opens it in Topi; with no screen for it, YouTube is asked where its web address goes, else the browser
    func open(_ notification: YouTubeNotification) {
        if let target = notification.target, show(target) { return }
        var webAddress = notification.webURL
        if case .url(let string) = notification.target { webAddress = webAddress ?? string }
        guard let webAddress, let url = URL(string: webAddress) else { return }
        guard url.host?.lowercased().hasSuffix("youtube.com") == true else {
            openURL(url)
            return
        }
        Task {
            let resolved = try? await session.client.resolveURL(webAddress, client: .web)
            if let target = resolved.flatMap(YouTubeNotificationsParser.target(inResolved:)), show(target) { return }
            openURL(url)
        }
    }

    /// False when Topi has no screen for it
    private func show(_ target: YouTubeNotification.Target) -> Bool {
        switch target {
        case .video(let videoId, let startSeconds):
            playerManager.playNow(YouTubeVideo(videoId: videoId, title: ""), startAt: startSeconds.map(Double.init))
        case .short(let videoId):
            let route = ShortsRoute(videos: [YouTubeVideo(videoId: videoId, title: "", isShort: true)], startIndex: 0)
            router.openPage(route, player: playerManager)
        case .browse(let browseId, _) where browseId.hasPrefix("UC"):
            router.openChannel(ChannelRoute(channelId: browseId), player: playerManager)
        case .browse(let browseId, _) where browseId.hasPrefix("VL"):
            router.openPage(PlaylistRoute(playlistId: String(browseId.dropFirst(2)), title: ""), player: playerManager)
        case .browse("FEpost_detail", let params?):
            router.openPage(PostRoute(params: params), player: playerManager)
        case .url, .browse:
            return false
        }
        return true
    }
}

/// Dot, who it's from, what happened and when, and the video it's about
private struct NotificationRow: View {
    let notification: YouTubeNotification
    let isUnread: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(isUnread ? TopiTheme.accent : Color.clear)
                .frame(width: 8, height: 8)
                .padding(.top, 18)
                .accessibilityHidden(true)

            AvatarView(urlString: notification.avatarURL, size: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(notification.message)
                    .font(.subheadline)
                    .fontWeight(isUnread ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if let time = notification.sentTimeText {
                    Text(time)
                        .font(.caption)
                        .foregroundStyle(TopiTheme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let thumbnail = notification.thumbnailURL {
                YouTubeVideoThumbnail(url: URL(string: thumbnail), placeholder: "play.rectangle")
                    .aspectRatio(16 / 9, contentMode: .fill)
                    .frame(width: 96, height: 54)
                    .clipShape(.rect(cornerRadius: 8))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isUnread ? "Unread" : "")
    }
}
