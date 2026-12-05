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
    @State private var showLiveChat = false
    /// Fullscreen has its own; the portrait player is never locked.
    @State private var isLocked = false
    /// The portrait player follows a swipe down before it minimizes.
    @State private var dragOffset: CGFloat = 0
    /// Height of the page under the video, down to the screen's bottom edge.
    @State private var belowVideoHeight: CGFloat = 0

    var body: some View {
        if let video = playerManager.currentVideo {
            portraitPlayer(video: video)
                .onChange(of: playerManager.player.state) { _, state in
                    if case .failed = state {
                        playerManager.retryCurrent()
                    }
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
            FullscreenPlayerScreen(liveChat: playerManager.liveChatModel, onCollapse: onCollapse, onSetFullscreen: setFullscreen)
                .environment(playerManager)
                .environment(session)
                .environment(router)
        )
    }

    private func portraitPlayer(video: YouTubeVideo) -> some View {
        VStack(spacing: 0) {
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
                        LiveChatPreview(model: playerManager.liveChatModel) { showLiveChat = true }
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
            LiveChatSheet(model: playerManager.liveChatModel)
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

            MpvPlayerView(controller: playerManager.player, isRendering: isActive)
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
            PlayerControlsOverlay(
                video: video,
                showControls: $showControls,
                isLocked: $isLocked,
                fullscreenPanel: $fullscreenPanel,
                onCollapse: onCollapse,
                onSetFullscreen: onSetFullscreen
            )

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

    /// Turns an iPad upright (Shorts); an iPhone is upright already.
    static func setPortrait() {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
    }
}
