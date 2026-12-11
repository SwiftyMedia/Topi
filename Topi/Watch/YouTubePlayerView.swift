//
//  YouTubePlayerView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube
import UIKit

struct PersistentYouTubePlayerView: View {
    let onCollapse: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var settings = TopiSettings.shared
    @State private var showControls = true
    @State private var showVideoDetails = false
    @State private var showPlaylistPicker = false
    /// Fullscreen has its own; the portrait player is never locked.
    @State private var isLocked = false
    /// The portrait player follows a swipe down before it minimizes.
    @State private var dragOffset: CGFloat = 0
    /// Comments or live chat, filling the page under the video
    @State private var openPanel: WatchPagePanel?
    @State private var commentsModel = CommentsViewModel()
    /// Wide enough for the side column of related videos
    @State private var isWide = false

    var body: some View {
        if let video = playerManager.currentVideo {
            portraitPlayer(video: video)
                .onChange(of: playerManager.player.state) { _, state in
                    if case .failed = state {
                        playerManager.retryCurrent()
                    }
                }
                .onChange(of: video.videoId) {
                    openPanel = nil
                }
                .onChange(of: playerManager.wantsFullscreen, initial: true) { _, wants in
                    guard wants else { return }
                    playerManager.wantsFullscreen = false
                    setFullscreen(true)
                }
        }
    }

    /// Fullscreen opens as its own landscape screen over the app; see
    /// `FullscreenPlayerPresenter`. Leaving it is `isFullscreen = false`,
    /// which takes that screen away.
    private func setFullscreen(_ fullscreen: Bool) {
        guard playerManager.isFullscreen != fullscreen else { return }
        playerManager.isFullscreen = fullscreen
        guard fullscreen else { return }
        FullscreenPlayerPresenter.present(
            FullscreenPlayerScreen(
                liveChat: playerManager.liveChatModel,
                comments: commentsModel,
                onCollapse: onCollapse,
                onSetFullscreen: setFullscreen
            )
                .environment(playerManager)
                .environment(session)
                .environment(router)
        )
    }

    private func portraitPlayer(video: YouTubeVideo) -> some View {
        Group {
            if isWide {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        playerBox(video: video)
                        wideDetails(video: video)
                    }
                    Divider()
                        .ignoresSafeArea(edges: .bottom)
                    List {
                        if playerManager.playlist != nil {
                            PlaylistPanelSection()
                        }
                        upNextSections
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .frame(width: Self.sideColumnWidth)
                }
            } else {
                VStack(spacing: 0) {
                    playerBox(video: video)
                    detailsList(video: video, includesUpNext: true)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.size.width >= Self.twoColumnWidth
        } action: { wide in
            isWide = wide
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .offset(y: dragOffset)
        .sheet(isPresented: $showVideoDetails) {
            if let video = playerManager.currentVideo {
                VideoDetailsSheet(video: video)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showPlaylistPicker) {
            if let video = playerManager.currentVideo {
                PlaylistPickerSheet(video: video)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }
}

/// What fills the watch page under the video
private enum WatchPagePanel {
    case comments
    case chat
}

extension PersistentYouTubePlayerView {
    /// From this width (iPad landscape, the larger iPad upright) related videos move into a column beside the video
    private static let twoColumnWidth: CGFloat = 900
    private static let sideColumnWidth: CGFloat = 380

    private func playerBox(video: YouTubeVideo) -> some View {
        ZStack {
            Color.black
            PlayerVideoLayers(
                video: video,
                isActive: !playerManager.isFullscreen,
                showControls: $showControls,
                dragOffset: $dragOffset,
                isLocked: $isLocked,
                onCollapse: onCollapse,
                onSetFullscreen: setFullscreen
            )
            // Under fullscreen the controls would take its layout.
            if !playerManager.isFullscreen {
                PlayerControlsLayer(
                    video: video,
                    showControls: $showControls,
                    isLocked: $isLocked,
                    fullscreenPanel: .constant(nil),
                    onCollapse: onCollapse,
                    onSetFullscreen: setFullscreen
                )
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipped()
        .background(Color.black.ignoresSafeArea(edges: .top))
    }

    /// Title, channel, chapters, chat and comments; on a phone, Up Next and related videos follow
    private func detailsList(video: YouTubeVideo, includesUpNext: Bool) -> some View {
        List {
            Section {
                videoInfoHeader(video: video)
                    .listRowInsets(EdgeInsets(top: 14, leading: 0, bottom: 16, trailing: 0))
                    .listRowSeparator(.hidden)
            }

            if !playerManager.chapters.isEmpty {
                Section {
                    chaptersRow
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
                        .listRowSeparator(.hidden)
                }
            }

            if includesUpNext, playerManager.playlist != nil {
                PlaylistPanelSection()
            }

            if playerManager.liveChat != nil {
                Section {
                    LiveChatPreview(model: playerManager.liveChatModel) { open(.chat) }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
                        .listRowSeparator(.hidden)
                }
            }

            if showsComments(video) {
                Section {
                    CommentsView(
                        video: video,
                        commentsContinuation: playerManager.commentsContinuation,
                        model: commentsModel,
                        disabledMessage: video.isLive ? playerManager.chatUnavailableMessage : nil
                    ) {
                        open(.comments)
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 20, trailing: 16))
                    .listRowSeparator(.hidden)
                }
            }

            if includesUpNext {
                upNextSections
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .accessibilityHidden(openPanel != nil)
        .overlay {
            panel(video: video)
        }
    }

    /// While live, chat takes the place of comments; replays get both
    private func showsComments(_ video: YouTubeVideo) -> Bool {
        !video.isLive || playerManager.liveChat == nil
    }

    /// Beside Up Next there's room to spare, so comments fill the column under the details and page in as it scrolls
    @ViewBuilder
    private func wideDetails(video: YouTubeVideo) -> some View {
        if showsComments(video) {
            CommentsSheetView(
                videoId: video.videoId,
                commentsContinuation: playerManager.commentsContinuation,
                model: commentsModel,
                placement: .inline,
                disabledMessage: video.isLive ? playerManager.chatUnavailableMessage : nil,
                pageTop: AnyView(detailsTop(video: video))
            )
            .accessibilityHidden(openPanel != nil)
            .overlay {
                panel(video: video)
            }
        } else {
            detailsList(video: video, includesUpNext: false)
        }
    }

    /// Title, channel, actions, chapters and chat, spaced as the list's rows are
    private func detailsTop(video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            videoInfoHeader(video: video)
                .padding(.top, 14)
                .padding(.bottom, 16)
            if !playerManager.chapters.isEmpty {
                chaptersRow
                    .padding(.bottom, 12)
            }
            if playerManager.liveChat != nil {
                LiveChatPreview(model: playerManager.liveChatModel) { open(.chat) }
                    .padding(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The queue, then related videos, paging in as the end comes into view
    @ViewBuilder
    private var upNextSections: some View {
        if !playerManager.queue.isEmpty {
            UpNextSection()
        }

        let relatedVideos = playerManager.visibleRelatedVideos
        if !relatedVideos.isEmpty {
            Section {
                if sizeClass == .regular, !isWide {
                    relatedPairs(relatedVideos)
                } else {
                    ForEach(relatedVideos, id: \.videoId) { related in
                        VideoRowView(video: related) {
                            playerManager.playNow(related)
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: TopiTheme.feedSpacing, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .onAppear {
                            // Reaching the end loads the next batch.
                            if related.videoId == relatedVideos.last?.videoId {
                                Task { await playerManager.loadMoreRelated() }
                            }
                        }
                    }
                }

                if playerManager.isLoadingMoreRelated {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }
        }
    }

    /// Two to a row on an upright iPad, so a thumbnail isn't the width of the screen
    private func relatedPairs(_ videos: [YouTubeVideo]) -> some View {
        let pairs = stride(from: 0, to: videos.count, by: 2).map { Array(videos[$0..<min($0 + 2, videos.count)]) }
        return ForEach(pairs, id: \.first?.videoId) { pair in
            HStack(alignment: .top, spacing: 0) {
                ForEach(pair, id: \.videoId) { related in
                    VideoRowView(video: related) {
                        playerManager.playNow(related)
                    }
                    .frame(maxWidth: .infinity)
                }
                if pair.count == 1 {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding / 2)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: TopiTheme.feedSpacing, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .onAppear {
                if pair.last?.videoId == videos.last?.videoId {
                    Task { await playerManager.loadMoreRelated() }
                }
            }
        }
    }

    private func open(_ panel: WatchPagePanel) {
        withAnimation(.snappy) { openPanel = panel }
    }

    private func closePanel() {
        withAnimation(.snappy) { openPanel = nil }
    }

    /// Comments and chat share one panel, sliding up over the page
    @ViewBuilder
    private func panel(video: YouTubeVideo) -> some View {
        Group {
            switch openPanel {
            case .comments:
                CommentsSheetView(
                    videoId: video.videoId,
                    commentsContinuation: playerManager.commentsContinuation,
                    model: commentsModel,
                    placement: .underVideo,
                    onClose: closePanel
                )
            case .chat where playerManager.liveChat != nil:
                LiveChatPanel(
                    model: playerManager.liveChatModel,
                    placement: .underVideo,
                    onClose: closePanel,
                    onSignIn: { session.requestSignIn() }
                )
            case .chat, nil:
                EmptyView()
            }
        }
        .transition(.move(edge: .bottom))
    }
}

// MARK: - Video info and actions

extension PersistentYouTubePlayerView {
    private func videoInfoHeader(video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Title and stats open the full description.
            Button {
                showVideoDetails = true
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    VideoTitleText(video: video)
                        .font(.topiWatchTitle)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        Text(metaLine(video: video))
                            .foregroundStyle(TopiTheme.textSecondary)
                            .lineLimit(1)
                        Text("more")
                            .fontWeight(.semibold)
                    }
                    .font(.topiMeta)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, TopiTheme.pagePadding)

            channelRow(video: video)
                .padding(.horizontal, TopiTheme.pagePadding)

            WatchActionChips(
                video: video,
                likeCountText: playerManager.likeCountText,
                onSaveToPlaylist: { showPlaylistPicker = true }
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Avatar, name and subscriber count (which open the channel), then the
    /// bell and Subscribe. The name is what gives way when space runs short.
    private func channelRow(video: YouTubeVideo) -> some View {
        HStack(spacing: 12) {
            Button {
                guard let channelId = video.channelId else { return }
                router.openChannel(
                    ChannelRoute(channelId: channelId, title: video.channelTitle, avatarURL: video.channelAvatarURL),
                    player: playerManager
                )
            } label: {
                HStack(spacing: 12) {
                    AvatarView(urlString: video.channelAvatarURL, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        if let channel = video.channelTitle, !channel.isEmpty {
                            Text(channel)
                                .font(.system(size: 15, weight: .semibold))
                        }
                        if let subscribers = playerManager.videoDetails?.subscriberCountText, !subscribers.isEmpty {
                            Text(subscribers)
                                .font(.system(size: 12))
                                .foregroundStyle(TopiTheme.textSecondary)
                        }
                    }
                    .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(video.channelId == nil)

            Spacer(minLength: 8)

            if let channelId = video.channelId,
               !channelId.isEmpty,
               session.isSubscribed(channelId) {
                NotificationBellMenu(channelId: channelId, videoId: video.videoId)
            }

            SubscribeButton(channelId: video.channelId, details: ChannelSubscriptionInfo(video: video))
        }
    }

    /// Its own view: the position it follows changes every tick, which would redraw the whole page
    private var chaptersRow: some View {
        WatchChaptersRow()
    }

    /// Views and publish date (the real one when known); the channel and likes show elsewhere
    private func metaLine(video: YouTubeVideo) -> String {
        var parts: [String] = []
        if let views = video.shortViewCountText ?? video.viewCountText, !views.isEmpty {
            parts.append(views)
        }
        if let date = playerManager.videoDetails?.dateText, !date.isEmpty {
            parts.append(date)
        } else if let published = video.publishedTimeText, !published.isEmpty {
            parts.append(published)
        }
        return parts.joined(separator: " · ")
    }
}

/// The chapter chips, with the one playing selected; only its index follows playback
private struct WatchChaptersRow: View {
    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        ChapterChips(chapters: playerManager.chapters, activeIndex: activeIndex)
            .equatable()
    }

    private var activeIndex: Int? {
        let position = playerManager.player.positionSeconds
        return playerManager.chapters.lastIndex { Double($0.startSeconds) <= position }
    }
}

/// Redrawn only when the chapters or the one playing change, not on every position tick
private struct ChapterChips: View, Equatable {
    let chapters: [YouTubeChapter]
    let activeIndex: Int?

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                    Button {
                        playerManager.seek(to: Double(chapter.startSeconds))
                    } label: {
                        HStack(spacing: 6) {
                            Text(Self.shortTime(chapter.startSeconds))
                                .monospacedDigit()
                                .opacity(0.7)
                            Text(chapter.title)
                        }
                    }
                    .buttonStyle(.topiChip(selected: index == activeIndex))
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activeIndex == rhs.activeIndex && lhs.chapters == rhs.chapters
    }

    private static func shortTime(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

/// The picture (mpv, or AVPlayer during picture in picture and AirPlay)
/// and the gesture surface over it, for the portrait player and fullscreen.
struct PlayerVideoLayers: View {
    let video: YouTubeVideo
    /// Off for the copy out of sight (the portrait player while fullscreen
    /// is up, fullscreen as it goes): it stops drawing and lets the other
    /// copy have the picture in picture view.
    let isActive: Bool
    @Binding var showControls: Bool
    @Binding var dragOffset: CGFloat
    @Binding var isLocked: Bool
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        ZStack {
            if playerManager.streamTarget == nil {
                // The thumbnail holds the space while the stream loads.
                YouTubeVideoThumbnail(
                    url: video.thumbnailURL.flatMap(URL.init(string:)),
                    placeholder: "play.rectangle"
                )
                .overlay(Color.black.opacity(0.5))
                .clipped()
                .allowsHitTesting(false)
            }

            MpvPlayerView(controller: playerManager.player, showsVideo: isActive)
                .opacity(playerManager.streamTarget != nil ? 1 : 0)

            // One AVPlayer view, so it lives in one copy at a time.
            if isActive {
                HandoffVideoView(handoff: playerManager.handoff)
            }
            HandoffPlaceholder(handoff: playerManager.handoff)
                .allowsHitTesting(false)

            if playerManager.isAudioOnly, playerManager.streamTarget != nil {
                AudioOnlyArtwork(video: video)
                    .allowsHitTesting(false)
            }

            PlayerGestureSurface(
                showControls: $showControls,
                dragOffset: $dragOffset,
                isLocked: $isLocked,
                onCollapse: onCollapse,
                onSetFullscreen: onSetFullscreen
            )

            if isActive, playerManager.isShowingStats {
                // Steps aside while the controls are up, so neither covers the other
                let controlsUp = showControls && !isLocked
                PlayerStatsPanel(videoId: video.videoId)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .opacity(controlsUp ? 0 : 1)
                    .allowsHitTesting(!controlsUp)
                    .animation(.easeInOut(duration: 0.2), value: controlsUp)
                    .transition(.opacity)
            }
        }
    }
}

/// The controls over the video, and YouTube's thin progress line while
/// they're hidden.
struct PlayerControlsLayer: View {
    let video: YouTubeVideo
    @Binding var showControls: Bool
    @Binding var isLocked: Bool
    @Binding var fullscreenPanel: FullscreenPanel?
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        ZStack(alignment: .bottom) {
            if playerManager.isFullscreen {
                FullscreenControlsOverlay(
                    video: video,
                    showControls: $showControls,
                    isLocked: $isLocked,
                    fullscreenPanel: $fullscreenPanel,
                    onSetFullscreen: onSetFullscreen
                )
            } else {
                PlayerControlsOverlay(
                    video: video,
                    showControls: $showControls,
                    onCollapse: onCollapse,
                    onSetFullscreen: onSetFullscreen
                )
            }

            if !playerManager.isFullscreen, !(showControls && !isLocked),
               playerManager.streamTarget != nil, showsSeekBar {
                PlayerProgressLine(player: playerManager.player)
                    .transition(.opacity)
            }
        }
    }

    /// Live streams have no fixed timeline to scrub.
    private var showsSeekBar: Bool {
        !video.isLive && playerManager.player.durationSeconds > 0
    }
}

@MainActor
enum TopiOrientation {
    /// What the app allows, read by the app delegate: portrait on iPhone,
    /// so the app comes back upright from fullscreen however the phone is
    /// held, and landscape too while the fullscreen screen is up.
    static var supported: UIInterfaceOrientationMask = normal

    static var normal: UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
    }
}
