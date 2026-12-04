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
    @State private var settings = TopiSettings.shared
    @State private var showControls = true
    @State private var showVideoDetails = false
    @State private var showPlaylistPicker = false
    @State private var liveChat = LiveChatModel()
    @State private var showLiveChat = false
    @State private var fullscreenPanel: FullscreenPanel?
    /// Fullscreen lock: gestures and controls are off until it's undone.
    @State private var isLocked = false
    /// The portrait player follows a swipe down before it minimizes.
    @State private var dragOffset: CGFloat = 0
    /// Height of the page under the video, down to the screen's bottom edge.
    @State private var belowVideoHeight: CGFloat = 0

    var body: some View {
        if let video = playerManager.currentVideo {
            Group {
                if playerManager.isFullscreen {
                    fullscreenPlayer(video: video)
                } else {
                    portraitPlayer(video: video)
                }
            }
            .onChange(of: playerManager.player.state) { _, state in
                if case .failed = state {
                    playerManager.retryCurrent()
                }
            }
            .task(id: playerManager.liveChat) {
                // Runs while the expanded player is up, portrait or fullscreen.
                guard let source = playerManager.liveChat else {
                    liveChat.reset()
                    return
                }
                await liveChat.run(source: source, client: session.client) {
                    playerManager.playbackPosition
                }
            }
            .onDisappear {
                if playerManager.isFullscreen {
                    playerManager.isFullscreen = false
                    TopiOrientation.setPortrait()
                }
            }
        }
    }

    private func fullscreenPlayer(video: YouTubeVideo) -> some View {
        HStack(spacing: 0) {
            // The picture runs edge to edge; the controls keep clear of the
            // Dynamic Island and the home indicator.
            ZStack {
                ZStack {
                    Color.black
                    videoLayers(video: video)
                }
                .ignoresSafeArea()

                controlsLayer(video: video)
            }

            if let fullscreenPanel {
                Group {
                    switch fullscreenPanel {
                    case .chat where playerManager.liveChat != nil:
                        LiveChatSidePanel(model: liveChat) {
                            closeFullscreenPanel()
                        } onSignIn: {
                            exitFullscreen()
                            session.requestSignIn()
                        }
                    case .suggestions:
                        FullscreenSuggestionsPanel(onClose: closeFullscreenPanel)
                    default:
                        EmptyView()
                    }
                }
                .frame(width: 320)
                .transition(.move(edge: .trailing))
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func closeFullscreenPanel() {
        withAnimation(.easeInOut(duration: 0.25)) { fullscreenPanel = nil }
    }

    private func exitFullscreen() {
        setFullscreen(false)
    }

    private func setFullscreen(_ fullscreen: Bool) {
        guard playerManager.isFullscreen != fullscreen else { return }
        playerManager.isFullscreen = fullscreen
        if fullscreen {
            TopiOrientation.setLandscape()
        } else {
            isLocked = false
            fullscreenPanel = nil
            playerManager.setZoomToFill(false)
            TopiOrientation.setPortrait()
        }
    }

    private func portraitPlayer(video: YouTubeVideo) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                videoLayers(video: video)
                controlsLayer(video: video)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipped()
            .background(Color.black.ignoresSafeArea(edges: .top))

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

                if playerManager.playlist != nil {
                    PlaylistPanelSection()
                }

                if playerManager.liveChat != nil {
                    Section {
                        LiveChatPreview(model: liveChat) { showLiveChat = true }
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
                            .listRowSeparator(.hidden)
                    }
                }

                // While live, chat takes the place of comments; replays get both.
                if !video.isLive || playerManager.liveChat == nil {
                    Section {
                        CommentsView(
                            video: video,
                            commentsContinuation: playerManager.commentsContinuation,
                            disabledMessage: video.isLive ? playerManager.chatUnavailableMessage : nil,
                            panelHeight: belowVideoHeight
                        )
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 20, trailing: 16))
                        .listRowSeparator(.hidden)
                    }
                }

                if !playerManager.queue.isEmpty {
                    UpNextSection()
                }

                if !playerManager.relatedVideos.isEmpty {
                    Section {
                        ForEach(playerManager.relatedVideos, id: \.videoId) { related in
                            VideoRowView(video: related) {
                                playerManager.playNow(related)
                            }
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: TopiTheme.feedSpacing, trailing: 0))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .onAppear {
                                // Reaching the end loads the next batch.
                                if related.videoId == playerManager.relatedVideos.last?.videoId {
                                    Task { await playerManager.loadMoreRelated() }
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
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // Panels like comments open over exactly this area, under the video.
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height + proxy.safeAreaInsets.bottom
            } action: { height in
                belowVideoHeight = height
            }
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .offset(y: dragOffset)
        .sheet(isPresented: $showLiveChat) {
            LiveChatSheet(model: liveChat)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .sheet(isPresented: $showVideoDetails) {
            if let video = playerManager.currentVideo {
                VideoDetailsSheet(video: video)
            }
        }
        .sheet(isPresented: $showPlaylistPicker) {
            if let video = playerManager.currentVideo {
                PlaylistPickerSheet(video: video)
            }
        }
    }

    /// The picture (mpv, or AVPlayer during picture in picture and AirPlay)
    /// and the gesture surface over it.
    @ViewBuilder
    private func videoLayers(video: YouTubeVideo) -> some View {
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

            MpvPlayerView(controller: playerManager.player)
                .opacity(playerManager.streamTarget != nil ? 1 : 0)

            HandoffVideoView(handoff: playerManager.handoff)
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
                onSetFullscreen: setFullscreen
            )
        }
    }

    private func controlsLayer(video: YouTubeVideo) -> some View {
        ZStack(alignment: .bottom) {
            PlayerControlsOverlay(
                video: video,
                showControls: $showControls,
                isLocked: $isLocked,
                fullscreenPanel: $fullscreenPanel,
                onCollapse: onCollapse,
                onSetFullscreen: setFullscreen
            )

            // YouTube's thin progress line while the controls are hidden.
            if !playerManager.isFullscreen, !(showControls && !isLocked),
               playerManager.streamTarget != nil, showsSeekBar(for: video) {
                PlayerProgressLine(player: playerManager.player)
                    .transition(.opacity)
            }
        }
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
                    Text(video.title.isEmpty ? "Untitled video" : video.title)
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

    private var chaptersRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(playerManager.chapters.enumerated()), id: \.offset) { index, chapter in
                    let isActive = isChapterActive(chapter, at: index)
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
                    .buttonStyle(.topiChip(selected: isActive))
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }

    private func isChapterActive(_ chapter: YouTubeChapter, at index: Int) -> Bool {
        let position = playerManager.player.positionSeconds
        let start = Double(chapter.startSeconds)
        let end = index + 1 < playerManager.chapters.count
            ? Double(playerManager.chapters[index + 1].startSeconds)
            : .greatestFiniteMagnitude
        return position >= start && position < end
    }

    private static func shortTime(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    /// Views and when it was published, with the real date when it's known;
    /// the channel is in the row below and likes are on the like button.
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

    /// Live streams have no fixed timeline to scrub.
    private func showsSeekBar(for video: YouTubeVideo) -> Bool {
        !video.isLive && playerManager.player.durationSeconds > 0
    }
}

@MainActor
enum TopiOrientation {
    static func setLandscape() {
        set(.landscapeRight)
    }

    static func setPortrait() {
        set(.portrait)
    }

    private static func set(_ mask: UIInterfaceOrientationMask) {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
    }
}
