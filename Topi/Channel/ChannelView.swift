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
    @State private var isDescriptionExpanded = false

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
        .background(TopiTheme.background)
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
        VStack(alignment: .leading, spacing: 14) {
            if let bannerURL = model.bannerURL.flatMap(Self.phoneSizedBanner), let url = URL(string: bannerURL) {
                // Banners come cropped to about 6:1.
                Color.clear
                    .aspectRatio(6, contentMode: .fit)
                    .overlay {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                TopiTheme.chip
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TopiTheme.thumbRadius))
            }

            HStack(spacing: 14) {
                avatar
                    .frame(width: 72, height: 72)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .lineLimit(2)
                    if let handle = model.channel?.handle {
                        Text("@\(handle)")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                    }
                    if let stats = statsLine {
                        Text(stats)
                            .font(.system(size: 13))
                            .foregroundStyle(TopiTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }

            if let description = model.channel?.description?.trimmingCharacters(in: .whitespacesAndNewlines),
               !description.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isDescriptionExpanded.toggle() }
                } label: {
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text(description)
                            .font(.system(size: 13))
                            .foregroundStyle(TopiTheme.textSecondary)
                            .lineLimit(isDescriptionExpanded ? nil : 2)
                            .multilineTextAlignment(.leading)
                        Image(systemName: isDescriptionExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                SubscribeButton(
                    channelId: route.channelId,
                    details: ChannelSubscriptionInfo(
                        title: model.channel?.title ?? route.title,
                        thumbnailURL: model.channel?.thumbnailURL ?? route.avatarURL,
                        handle: model.channel?.handle
                    ),
                    fillsWidth: true
                )
                if session.isSubscribed(route.channelId) {
                    NotificationBellMenu(channelId: route.channelId, videoId: model.anyVideoId)
                }
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var avatar: some View {
        if let urlString = model.channel?.thumbnailURL ?? route.avatarURL, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    avatarPlaceholder
                }
            }
        } else {
            avatarPlaceholder
        }
    }

    private var avatarPlaceholder: some View {
        Circle()
            .fill(TopiTheme.chip)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
    }

    private var statsLine: String? {
        let parts = [model.channel?.subscriberCountText, model.channel?.videoCountText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    private var shareURL: URL? {
        if let handle = model.channel?.handle {
            return URL(string: "https://www.youtube.com/@\(handle)")
        }
        return URL(string: "https://www.youtube.com/channel/\(route.channelId)")
    }

    /// Banners are served 2560 wide; half that is plenty on a phone.
    private static func phoneSizedBanner(_ url: String) -> String {
        url.replacingOccurrences(of: "=w2560-", with: "=w1280-")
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
                    ChannelPlaylistRow(playlist: playlist)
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
                    tile(video)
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

    private func tile(_ video: YouTubeVideo) -> some View {
        Color.clear
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: video.thumbnailURL ?? "https://i.ytimg.com/vi/\(video.videoId)/oar2.jpg")) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        TopiTheme.chip
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let views = video.viewCountText {
                    Text(views)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .lineLimit(1)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(video.title.isEmpty ? "Short" : video.title)
            .accessibilityValue(video.viewCountText ?? "")
    }
}

// MARK: - Playlist row

private struct ChannelPlaylistRow: View {
    let playlist: YouTubePlaylist

    var body: some View {
        NavigationLink(value: PlaylistRoute(playlistId: playlist.playlistId, title: playlist.title)) {
            HStack(alignment: .top, spacing: 12) {
                thumbnail
                    .frame(width: TopiTheme.rowThumbWidth)

                VStack(alignment: .leading, spacing: 4) {
                    Text(playlist.title.isEmpty ? "Untitled playlist" : playlist.title)
                        .font(.system(size: 15))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let count = playlist.videoCountText {
                        Text(count)
                            .font(.system(size: 12))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A 16:9 thumbnail with a second card peeking out above it, the way
    /// YouTube marks a playlist.
    private var thumbnail: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: playlist.thumbnailURL.flatMap(URL.init(string:))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        TopiTheme.chip
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                if let count = playlist.videoCountText, count.rangeOfCharacter(from: .decimalDigits) != nil {
                    Label(count, systemImage: "list.bullet")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(TopiTheme.badge, in: RoundedRectangle(cornerRadius: 4))
                        .padding(6)
                }
            }
            .padding(.top, 4)
            .background(alignment: .top) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(TopiTheme.textSecondary.opacity(0.35))
                    .frame(height: 8)
                    .padding(.horizontal, 8)
            }
    }
}
