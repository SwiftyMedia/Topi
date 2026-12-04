//
//  ChannelView.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import SwiftUI
import SwiftyTube

/// A channel page, pushed in whichever tab opened it: banner, avatar and
/// stats, Subscribe, then the Videos / Shorts / Live / Playlists tabs.
struct ChannelView: View {
    let route: ChannelRoute

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @State private var model: ChannelModel
    @State private var pageID = UUID()

    init(route: ChannelRoute) {
        self.route = route
        _model = State(initialValue: ChannelModel(channelId: route.channelId))
    }

    private var title: String {
        model.channel?.title ?? route.title ?? "Channel"
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                header

                if !model.tabs.isEmpty {
                    Section {
                        tabContent
                    } header: {
                        tabBar
                    }
                } else {
                    landingContent
                }
            }
            .padding(.bottom, 24)
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let shareURL {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share channel")
                }
            }
        }
        .refreshable { await model.reload(using: session) }
        .task { await model.load(using: session) }
        .task(id: model.selectedKind) { await model.loadSelectedTabIfNeeded(using: session) }
        .onAppear { router.channelPageAppeared(pageID, channelId: route.channelId) }
        .onDisappear { router.channelPageDisappeared(pageID) }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner

            // The picture rises into the banner; Subscribe sits opposite it.
            HStack(alignment: .bottom, spacing: 8) {
                AvatarView(urlString: model.channel?.thumbnailURL ?? route.avatarURL, size: 84)
                    .padding(3)
                    .background(TopiTheme.background, in: Circle())
                    .padding(.top, hasBanner ? -44 : 8)

                Spacer(minLength: 8)

                if session.isSubscribed(route.channelId) {
                    NotificationBellMenu(channelId: route.channelId, videoId: model.anyVideoId)
                }
                SubscribeButton(
                    channelId: route.channelId,
                    details: ChannelSubscriptionInfo(
                        title: model.channel?.title ?? route.title,
                        thumbnailURL: model.channel?.thumbnailURL ?? route.avatarURL,
                        handle: model.channel?.handle
                    )
                )
            }
            .padding(.horizontal, TopiTheme.pagePadding - 3)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 24, weight: .bold))
                    .lineLimit(2)

                if let stats = statsLine {
                    Text(stats)
                        .font(.topiMeta)
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(2)
                }

                if let description = model.channel?.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !description.isEmpty {
                    ExpandableText(text: description, lineLimit: 2)
                        .font(.topiMeta)
                        .foregroundStyle(TopiTheme.textSecondary)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.top, 10)
        }
        .padding(.bottom, 8)
    }

    private var hasBanner: Bool { bannerURL != nil }

    private var bannerURL: URL? {
        model.bannerURL.flatMap(Self.phoneSizedBanner).flatMap(URL.init(string:))
    }

    @ViewBuilder
    private var banner: some View {
        if let bannerURL {
            // The middle of the full banner: what YouTube keeps on every device.
            Color.clear
                .aspectRatio(3.4, contentMode: .fit)
                .overlay {
                    RemoteImage(url: bannerURL)
                }
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, TopiTheme.background.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 40)
                }
        }
    }

    /// "@handle · 1.2M subscribers · 300 videos"
    private var statsLine: String? {
        let parts = [
            model.channel?.handle.map { "@\($0)" },
            model.channel?.subscriberCountText,
            model.channel?.videoCountText
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var shareURL: URL? {
        if let handle = model.channel?.handle {
            return URL(string: "https://www.youtube.com/@\(handle)")
        }
        return URL(string: "https://www.youtube.com/channel/\(route.channelId)")
    }

    /// Banners come cropped to a 6:1 strip at up to 2560 wide. Asking for
    /// the uncropped image at 1280 gives a taller banner that's still sharp.
    nonisolated private static func phoneSizedBanner(_ url: String) -> String {
        var url = url.replacingOccurrences(of: #"=w\d+-"#, with: "=w1280-", options: .regularExpression)
        url = url.replacingOccurrences(of: #"fcrop64=1,[0-9a-fA-F]+-"#, with: "", options: .regularExpression)
        return url
    }

    // MARK: - Tabs

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 22) {
                ForEach(model.tabs, id: \.kind) { tab in
                    let isSelected = tab.kind == model.selectedKind
                    Button {
                        model.select(tab.kind)
                    } label: {
                        VStack(spacing: 9) {
                            Text(tab.title)
                                .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.primary : TopiTheme.textSecondary)
                                .fixedSize()
                            Capsule()
                                .fill(isSelected ? Color.primary : .clear)
                                .frame(height: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .padding(.top, 10)
        .background(TopiTheme.background)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(TopiTheme.divider)
                .frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        if let content = model.selectedContent, !content.isEmpty {
            switch model.selectedKind {
            case .shorts:
                ChannelShortsGrid(videos: content.videos) {
                    Task { await model.loadMore(using: session) }
                }
            case .releases, .podcasts, .playlists:
                ForEach(content.playlists, id: \.playlistId) { playlist in
                    PlaylistRowView(playlist: playlist)
                        .onAppear {
                            if playlist.playlistId == content.playlists.last?.playlistId {
                                Task { await model.loadMore(using: session) }
                            }
                        }
                }
                .padding(.top, 6)
            default:
                videoRows(content.videos)
            }

            if content.isLoadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
        } else if let error = model.selectedContent?.errorMessage {
            unavailable(title: "Couldn’t load this tab", message: error, systemImage: "wifi.exclamationmark") {
                Task { await model.loadSelectedTabIfNeeded(using: session) }
            }
        } else if model.selectedContent?.didLoad == true {
            ContentUnavailableView("Nothing here yet", systemImage: "play.slash")
                .padding(.top, 24)
        } else {
            loadingIndicator
        }
    }

    /// For a channel with none of the supported tabs: the landing page's
    /// videos, or the load state.
    @ViewBuilder
    private var landingContent: some View {
        if !model.homeVideos.isEmpty {
            videoRows(model.homeVideos)
        } else if let error = model.errorMessage {
            unavailable(title: "Couldn’t load channel", message: error, systemImage: "tv") {
                Task { await model.reload(using: session) }
            }
        } else if model.isLoading || model.channel == nil {
            loadingIndicator
        } else {
            ContentUnavailableView("No videos", systemImage: "play.slash")
                .padding(.top, 24)
        }
    }

    private func videoRows(_ videos: [YouTubeVideo]) -> some View {
        ForEach(videos, id: \.videoId) { video in
            VideoRowView(video: video, showsChannel: false) {
                playerManager.playNow(video)
            }
            .padding(.top, 12)
            .onAppear {
                if video.videoId == videos.last?.videoId {
                    Task { await model.loadMore(using: session) }
                }
            }
        }
    }

    private var loadingIndicator: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 48)
    }

    private func unavailable(
        title: String,
        message: String,
        systemImage: String,
        retry: @escaping () -> Void
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            Button("Try Again", action: retry)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(TopiTheme.onChipSelected)
                .padding(.horizontal, 20)
                .frame(height: TopiTheme.pillHeight)
                .background(TopiTheme.chipSelected, in: Capsule())
        }
        .padding(.top, 24)
    }
}

// MARK: - Shorts grid

/// Three columns of 9:16 tiles with the view count, like YouTube's. A tile
/// opens a Shorts pager over the whole grid.
private struct ChannelShortsGrid: View {
    let videos: [YouTubeVideo]
    let onReachEnd: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(videos.enumerated()), id: \.element.videoId) { index, video in
                NavigationLink(value: ShortsRoute(videos: videos, startIndex: index)) {
                    ShortsTile(video: video)
                }
                .buttonStyle(.plain)
                .onAppear {
                    if index == videos.count - 1 { onReachEnd() }
                }
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.top, 12)
    }
}
