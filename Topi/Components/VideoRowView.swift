//
//  VideoRowView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube-style feed card: edge-to-edge 16:9 thumbnail with a duration
/// badge, then channel avatar, title, meta line and a ⋮ menu. The compact
/// style puts a small thumbnail beside the text, for playlist pages.
struct VideoRowView: View {
    enum Style {
        case feed
        case compact
    }

    let video: YouTubeVideo
    /// Off on the channel's own page, where avatar and name would repeat.
    var showsChannel = true
    var style: Style = .feed
    let onSelect: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showPlaylistPicker = false

    private var channelAvatarURL: String? {
        video.channelAvatarURL ?? ChannelAvatarStore.shared.avatarURL(for: video.channelId)
    }

    var body: some View {
        if session.isNotInterested(video.videoId) {
            RemovedVideoRow(videoId: video.videoId)
        } else {
            card
        }
    }

    private var card: some View {
        Group {
            switch style {
            case .feed: feedLayout
            case .compact: compactLayout
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .contentShape(Rectangle())
        .contextMenu {
            menuActions
        } preview: {
            VideoThumbnailImage(video: video)
                .aspectRatio(16 / 9, contentMode: .fill)
                .frame(width: 320, height: 180)
        }
        .sheet(isPresented: $showPlaylistPicker) {
            PlaylistPickerSheet(video: video)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var feedLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onSelect) {
                thumbnail
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottom) {
                        if !video.isLive {
                            WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds, youTubePercent: video.watchedPercent)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TopiTheme.thumbRadius, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if let badge = video.badgeText {
                            DurationBadge(text: badge, isLive: video.isLive)
                                .padding(8)
                        }
                    }
            }
            .buttonStyle(.plain)
            .topiPointerLift(cornerRadius: TopiTheme.thumbRadius)

            HStack(alignment: .top, spacing: 12) {
                if showsChannel {
                    Button {
                        guard let channelId = video.channelId else { return }
                        router.openChannel(
                            ChannelRoute(
                                channelId: channelId,
                                title: video.channelTitle,
                                avatarURL: channelAvatarURL
                            ),
                            player: playerManager
                        )
                    } label: {
                        AvatarView(urlString: channelAvatarURL)
                    }
                    .buttonStyle(.plain)
                    .disabled(video.channelId == nil)
                    .task(id: video.channelId) { requestChannelAvatar() }
                    .accessibilityLabel(video.channelTitle ?? "Channel")
                }

                Button(action: onSelect) {
                    VStack(alignment: .leading, spacing: 4) {
                        VideoTitleText(video: video)
                            .font(.topiTitle)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let subtitle = video.metaLine(includingChannel: showsChannel) {
                            Text(subtitle)
                                .font(.topiMeta)
                                .foregroundStyle(TopiTheme.textSecondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)

                menuButton
            }
        }
    }

    /// Thumbnail on the left; title, channel (with its picture) and views
    /// on the right.
    private var compactLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onSelect) {
                thumbnail
                    .frame(width: compactThumbWidth, height: compactThumbWidth * 9 / 16)
                    .overlay(alignment: .bottom) {
                        if !video.isLive {
                            WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds, youTubePercent: video.watchedPercent)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TopiTheme.smallThumbRadius, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if let badge = video.badgeText {
                            DurationBadge(text: badge, isLive: video.isLive)
                                .padding(5)
                        }
                    }
            }
            .buttonStyle(.plain)
            .topiPointerLift(cornerRadius: TopiTheme.smallThumbRadius)

            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 6) {
                    VideoTitleText(video: video)
                        .font(.system(size: sizeClass == .regular ? 16 : 14, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if showsChannel, let channel = video.channelTitle, !channel.isEmpty {
                        HStack(spacing: 6) {
                            AvatarView(urlString: channelAvatarURL, size: 18)
                            Text(channel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(TopiTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .task(id: video.channelId) { requestChannelAvatar() }
                    }

                    if let meta = video.metaLine(includingChannel: false) {
                        Text(meta)
                            .font(.system(size: 12))
                            .foregroundStyle(TopiTheme.textTertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)

            menuButton
        }
    }

    /// A list row's thumbnail; on an iPad the row has room for one you can make out
    private var compactThumbWidth: CGFloat {
        sizeClass == .regular ? 280 : 160
    }

    private var menuButton: some View {
        Menu {
            menuActions
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TopiTheme.textSecondary)
                .rotationEffect(.degrees(90))
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
        }
        .hoverEffect(.highlight)
        .padding(.trailing, -8)
        .accessibilityLabel("More actions")
    }

    /// Some lists (Watch later, liked videos) leave out the channel picture.
    private func requestChannelAvatar() {
        guard video.channelAvatarURL == nil, let channelId = video.channelId else { return }
        ChannelAvatarStore.shared.request(channelId, using: session)
    }

    private var thumbnail: some View {
        VideoThumbnailImage(video: video)
    }

    @ViewBuilder
    private var menuActions: some View {
        Button {
            onSelect()
        } label: {
            Label("Play", systemImage: "play.fill")
        }

        Button {
            confirmQueued(playerManager.playNext(video), message: "Video will play next")
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }

        Button {
            confirmQueued(playerManager.addToQueue(video), message: "Added to queue")
        } label: {
            Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
        }

        Divider()

        Button {
            saveToWatchLater()
        } label: {
            Label("Save to Watch Later", systemImage: "clock")
        }

        Button {
            showPlaylistPicker = true
        } label: {
            Label("Save to Playlist", systemImage: "text.badge.plus")
        }

        Divider()

        Button {
            Task { await session.toggleLike(for: video) }
        } label: {
            let liked = session.isLiked(video.videoId)
            Label(
                liked ? "Remove Like" : "Like Video",
                systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup"
            )
        }

        if let shareURL {
            ShareLink(item: shareURL) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }

        markWatchedButton

        Section {
            if video.notInterested != nil {
                Button {
                    Task { await session.markNotInterested(video) }
                } label: {
                    Label("Not Interested", systemImage: "eye.slash")
                }
            }

            BlockChannelButton(channelId: video.channelId, name: video.channelTitle)
        }
    }

    @ViewBuilder
    private var markWatchedButton: some View {
        if !video.isLive {
            let watched = FeedPreferences.isWatched(video)
            Button {
                let store = PlaybackProgressStore.shared
                if watched {
                    store.markUnwatched(video.videoId)
                    ToastCenter.shared.show("Marked as unwatched", systemImage: "eye")
                } else {
                    store.markFinished(video.videoId)
                    ToastCenter.shared.show("Marked as watched", systemImage: "checkmark.circle")
                }
            } label: {
                Label(
                    watched ? "Mark as Unwatched" : "Mark as Watched",
                    systemImage: watched ? "eye" : "checkmark.circle"
                )
            }
        }
    }

    private func confirmQueued(_ result: TopiPlayerManager.QueueResult, message: String) {
        switch result {
        case .queued:
            ToastCenter.shared.show(message, systemImage: "text.line.first.and.arrowtriangle.forward")
        case .alreadyPlaying:
            ToastCenter.shared.show("This video is already playing")
        case .playing:
            break
        }
    }

    private func saveToWatchLater() {
        guard session.isSignedIn else {
            session.requestSignIn()
            return
        }
        Task {
            do {
                try await session.addVideoToPlaylist(video, playlistId: YouTubeFeeds.watchLaterPlaylistId)
                ToastCenter.shared.show("Saved to Watch later", systemImage: "clock")
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show("Couldn’t save to Watch later", systemImage: "exclamationmark.circle")
            }
        }
    }

    private var shareURL: URL? {
        URL(string: "https://www.youtube.com/watch?v=\(video.videoId)")
    }
}

/// Stands in for a video marked "Not interested", like YouTube's
/// "Video removed" notice.
private struct RemovedVideoRow: View {
    let videoId: String

    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        HStack {
            Label("Video removed", systemImage: "eye.slash")
                .foregroundStyle(TopiTheme.textSecondary)
            Spacer()
            if session.notInterestedVideos[videoId]?.undoToken != nil {
                Button("Undo") {
                    Task { await session.undoNotInterested(videoId) }
                }
                .fontWeight(.semibold)
                .foregroundStyle(TopiTheme.link)
                .buttonStyle(.plain)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 16)
        .topiGlassCard(cornerRadius: 14)
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 8)
    }
}

/// YouTube's red bar under a thumbnail showing how much was watched.
struct WatchProgressBar: View {
    let videoId: String
    let durationSeconds: Int?
    /// YouTube's own bar, for videos watched elsewhere
    var youTubePercent: Int?

    var body: some View {
        if let fraction = FeedPreferences.fraction(
            videoId: videoId, durationSeconds: durationSeconds, youTubePercent: youTubePercent
        ), fraction > 0.01 {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.35))
                    Rectangle()
                        .fill(TopiTheme.liveRed)
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 3)
            .accessibilityLabel("Watched \(Int((fraction * 100).rounded())) percent")
        }
    }
}
