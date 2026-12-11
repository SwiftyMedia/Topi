//
//  SubscriptionsView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct SubscriptionsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @State private var model = SubscriptionsModel()
    @State private var filter = SubscriptionsFilter.all
    /// The group the feed is narrowed to, on top of the filter
    @State private var groupId: UUID?
    @State private var editorTarget: SubscriptionGroupEditor.Target?

    private var groups: SubscriptionGroups { .shared }

    /// The picked group, while it still exists
    private var activeGroup: SubscriptionGroup? {
        groups.group(id: groupId)
    }

    var body: some View {
        NavigationStack(path: router.path(for: .subscriptions)) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TopiTheme.background.ignoresSafeArea())
                .navigationTitle("Subscriptions")
                .navigationBarTitleDisplayMode(.large)
                .toolbar { TabRootToolbar(isSignedIn: session.isSignedIn) }
                .appDestinations()
        }
        .task(id: session.state) {
            if session.isSignedIn {
                await model.refresh(using: session)
            } else {
                model.clear()
                SubscribedChannelsModel.shared.clear()
            }
        }
        .sheet(item: $editorTarget) { target in
            SubscriptionGroupEditor(target: target)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .loading, .signingIn:
            TopiLoadingView()
        case .signedOut:
            TopiMessageView(
                title: "Never miss an upload",
                systemImage: "rectangle.stack.badge.play",
                message: "Sign in to see the latest from the channels you subscribe to.",
                actionTitle: "Sign In"
            ) {
                session.requestSignIn()
            }
        case .signedIn:
            if model.isLoading && model.videos.isEmpty {
                TopiLoadingView()
            } else if let errorMessage = model.errorMessage, model.videos.isEmpty {
                TopiMessageView(
                    title: "Couldn’t load subscriptions",
                    systemImage: "wifi.exclamationmark",
                    message: errorMessage,
                    actionTitle: "Try Again"
                ) {
                    Task { await model.refresh(using: session) }
                }
            } else if model.videos.isEmpty {
                TopiMessageView(
                    title: "No new uploads",
                    systemImage: "bell.slash",
                    message: "New videos from your subscriptions will appear here."
                )
            } else {
                feed
            }
        }
    }

    private var feed: some View {
        let loaded = inActiveGroup(FeedPreferences.visible(model.videos))
        let active = activeFilter
        let videos = active.apply(to: loaded)
        let isNarrowed = active != .all || activeGroup != nil
        return ScrollView {
            LazyVStack(spacing: TopiTheme.feedSpacing) {
                channelStrip

                filterChips
                    .padding(.bottom, -8)

                if videos.isEmpty {
                    TopiMessageView(
                        title: activeGroup.map { "Nothing new from \($0.name)" } ?? active.emptyTitle,
                        systemImage: "line.3.horizontal.decrease.circle",
                        message: "Pull to refresh, or pick another filter."
                    )
                    .padding(.top, 40)
                    .onAppear {
                        // The filter may match nothing loaded yet; look further
                        if isNarrowed, !model.videos.isEmpty {
                            Task { await model.loadMore(using: session) }
                        }
                    }
                }

                VideoGrid {
                    ForEach(videos, id: \.videoId) { video in
                        VideoRowView(video: video) {
                            playerManager.playNow(video)
                        }
                        .dimmedIfWatched(video)
                        .onAppear {
                            if video.videoId == videos.last?.videoId {
                                Task { await model.loadMore(using: session) }
                            }
                        }
                    }
                }

                if model.isLoadingMore {
                    ProgressView()
                        .padding(.vertical, 12)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await model.refresh(using: session)
        }
    }

    /// Quick filters YouTube dropped, then your groups; a group narrows any filter, hold one to edit it
    private var filterChips: some View {
        TopiChipRow {
            ForEach(SubscriptionsFilter.offered) { option in
                Button(option.title) {
                    TopiHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) { filter = option }
                }
                .buttonStyle(.topiChip(selected: activeFilter == option))
            }

            ForEach(groups.groups) { group in
                let isSelected = activeGroup?.id == group.id
                Button {
                    TopiHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) { groupId = isSelected ? nil : group.id }
                } label: {
                    Label(group.name, systemImage: "folder")
                }
                .buttonStyle(.topiChip(selected: isSelected))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .contextMenu {
                    Button {
                        editorTarget = .existing(group.id)
                    } label: {
                        Label("Edit Group", systemImage: "pencil")
                    }
                }
            }

            Button {
                editorTarget = .new(channelIds: [])
            } label: {
                Image(systemName: "folder.badge.plus")
            }
            .buttonStyle(.topiChip)
            .accessibilityLabel("New Group")
        }
    }

    private func inActiveGroup(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        guard let group = activeGroup else { return videos }
        let channelIds = Set(group.channelIds)
        return videos.filter { $0.channelId.map(channelIds.contains) ?? false }
    }

    /// The chip picked, or All while Settings hides what it shows
    private var activeFilter: SubscriptionsFilter {
        SubscriptionsFilter.offered.contains(filter) ? filter : .all
    }

    /// Channels with new uploads, newest first, each opening its channel, then All for the full list
    private var channelStrip: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(recentChannels, id: \.channelId) { channel in
                    Button {
                        router.openChannel(channel, player: playerManager)
                    } label: {
                        VStack(spacing: 6) {
                            AvatarView(urlString: channel.avatarURL, size: 60)
                            Text(channel.title ?? "")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TopiTheme.textSecondary)
                                .lineLimit(1)
                                .frame(width: 68)
                        }
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink(value: AllSubscriptionsRoute()) {
                    VStack(spacing: 6) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 60, height: 60)
                            .glassEffect(.regular.interactive(), in: .circle)
                        Text("All")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("All Subscriptions")
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }

    private var recentChannels: [ChannelRoute] {
        var seen = Set<String>()
        var channels: [ChannelRoute] = []
        for video in inActiveGroup(model.videos) {
            guard let channelId = video.channelId, !channelId.isEmpty,
                  !ContentFilter.shared.isBlocked(channelId: channelId),
                  seen.insert(channelId).inserted else { continue }
            channels.append(ChannelRoute(channelId: channelId, title: video.channelTitle, avatarURL: video.channelAvatarURL))
        }
        // A row of blank circles says nothing; show it only with pictures.
        return channels.contains { $0.avatarURL != nil } ? channels : []
    }
}

/// The chips above the subscriptions feed
enum SubscriptionsFilter: String, CaseIterable, Identifiable {
    case all
    case today
    case unwatched
    case videos
    case shorts
    case live

    var id: String { rawValue }

    /// Shorts and Live drop out while Settings hides them
    @MainActor
    static var offered: [SubscriptionsFilter] {
        let settings = TopiSettings.shared
        return allCases.filter { option in
            switch option {
            case .shorts: return !settings.hideShorts
            case .live: return !settings.hideLive
            default: return true
            }
        }
    }

    var title: String {
        switch self {
        case .all: return "All"
        case .today: return "Today"
        case .unwatched: return "Unwatched"
        case .videos: return "Videos"
        case .shorts: return "Shorts"
        case .live: return "Live"
        }
    }

    var emptyTitle: String {
        switch self {
        case .all: return "Nothing here"
        case .today: return "Nothing new today"
        case .unwatched: return "You’re all caught up"
        case .videos: return "No videos"
        case .shorts: return "No Shorts"
        case .live: return "No one’s live right now"
        }
    }

    @MainActor
    func apply(to videos: [YouTubeVideo]) -> [YouTubeVideo] {
        switch self {
        case .all:
            return videos
        case .today:
            return videos.filter { $0.isLive || Self.isFromToday($0.publishedTimeText) }
        case .unwatched:
            return videos.filter { !FeedPreferences.isStarted($0) }
        case .videos:
            return videos.filter { !$0.isShort && !$0.isLive }
        case .shorts:
            return videos.filter(\.isShort)
        case .live:
            return videos.filter(\.isLive)
        }
    }

    /// YouTube's English "3 hours ago", "Streamed 20 minutes ago"
    private static func isFromToday(_ text: String?) -> Bool {
        guard let text = text?.lowercased() else { return false }
        return ["second", "minute", "hour"].contains { text.contains($0) }
    }
}
