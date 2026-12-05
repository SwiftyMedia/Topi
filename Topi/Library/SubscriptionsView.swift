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

    var body: some View {
        NavigationStack(path: router.path(for: .subscriptions)) {
            VStack(spacing: 0) {
                TabHeader("Subscriptions") { AccountButton() }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(TopiTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations()
        }
        .task(id: session.state) {
            if session.isSignedIn {
                await model.refresh(using: session)
            } else {
                model.clear()
            }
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
        let videos = FeedPreferences.visible(model.videos)
        return ScrollView {
            LazyVStack(spacing: TopiTheme.feedSpacing) {
                if !recentChannels.isEmpty {
                    channelStrip
                }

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

    /// Channels with new uploads, newest first; each opens its channel.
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
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }

    private var recentChannels: [ChannelRoute] {
        var seen = Set<String>()
        var channels: [ChannelRoute] = []
        for video in model.videos {
            guard let channelId = video.channelId, !channelId.isEmpty,
                  seen.insert(channelId).inserted else { continue }
            channels.append(ChannelRoute(channelId: channelId, title: video.channelTitle, avatarURL: video.channelAvatarURL))
        }
        // A row of blank circles says nothing; show it only with pictures.
        return channels.contains { $0.avatarURL != nil } ? channels : []
    }
}
