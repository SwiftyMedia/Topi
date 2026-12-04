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
    @State private var showFullscreenChat = false
    /// The portrait player follows a swipe down before it minimizes.
    @State private var dragOffset: CGFloat = 0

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
            ZStack {
                Color.black
                videoSurface(video: video)
            }
            .ignoresSafeArea()

            if showFullscreenChat, playerManager.liveChat != nil {
                LiveChatSidePanel(model: liveChat) {
                    withAnimation(.easeInOut(duration: 0.25)) { showFullscreenChat = false }
                } onSignIn: {
                    exitFullscreen()
                    session.requestSignIn()
                }
                .frame(width: 320)
                .transition(.move(edge: .trailing))
            }
        }
        .background(Color.black.ignoresSafeArea())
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
            TopiOrientation.setPortrait()
        }
    }

    private func portraitPlayer(video: YouTubeVideo) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                videoSurface(video: video)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.black.ignoresSafeArea(edges: .top))

            List {
                Section {
                    videoInfoHeader(video: video)
                        .listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
                }

                if let details = playerManager.videoDetails {
                    Section {
                        VideoDescriptionPreview(details: details) {
                            showVideoDetails = true
                        }
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 8, trailing: 12))
                    }
                }

                if !playerManager.chapters.isEmpty {
                    Section {
                        chaptersRow
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                    }
                }

                if playerManager.playlist != nil {
                    PlaylistPanelSection()
                }

                if playerManager.liveChat != nil {
                    Section {
                        LiveChatPreview(model: liveChat) { showLiveChat = true }
                            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 12))
                    }
                }

                // While live, chat takes the place of comments; replays get both.
                if !video.isLive || playerManager.liveChat == nil {
                    Section {
                        CommentsView(
                            video: video,
                            commentsContinuation: playerManager.commentsContinuation,
                            disabledMessage: video.isLive ? playerManager.chatUnavailableMessage : nil
                        )
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 12))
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
                            .listRowInsets(EdgeInsets())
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

    @ViewBuilder
    private func videoSurface(video: YouTubeVideo) -> some View {
        ZStack {
            MpvPlayerView(controller: playerManager.player)
                .opacity(playerManager.streamTarget != nil ? 1 : 0)

            // AVPlayer's picture, during picture in picture and AirPlay.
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
                onCollapse: onCollapse,
                onSetFullscreen: setFullscreen
            )

            if playerManager.streamTarget != nil {
                if showControls {
                    VStack(spacing: 0) {
                        topBar
                        Spacer()
                        if video.isLive {
                            LiveBadge()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                        } else if showsSeekBar(for: video) {
                            PlayerSeekBar(
                                player: playerManager.player,
                                chapters: playerManager.chapters,
                                onSeek: { playerManager.seek(to: $0) }
                            )
                            .padding(.horizontal, 16)
                            .padding(.bottom, 6)
                        }
                        transportBar
                    }
                    .background {
                        // Scrim so the white controls and the seek bar's
                        // time label stay readable over bright frames.
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.4), location: 0),
                                .init(color: .clear, location: 0.3),
                                .init(color: .clear, location: 0.4),
                                .init(color: .black.opacity(0.65), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)
                    }
                    .transition(.opacity)
                } else if showsSeekBar(for: video) {
                    VStack {
                        Spacer()
                        PlayerProgressLine(player: playerManager.player)
                    }
                    .transition(.opacity)
                }
            } else if playerManager.isLoadingStream {
                ProgressView("Preparing video…")
                    .tint(.white)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        topBar
                    }
            } else if let errorMessage = playerManager.streamError {
                VStack(spacing: 12) {
                    Image(systemName: "play.slash")
                        .font(.title)
                    Text(errorMessage)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                    Button("Try Again") {
                        playerManager.retryCurrent()
                    }
                    .buttonStyle(.glassProminent)
                }
                .foregroundStyle(.white)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    topBar
                }
            }
        }
    }

    private var topBar: some View {
        HStack {
            if !playerManager.isFullscreen {
                Button {
                    onCollapse()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .glassEffect(.regular.interactive(), in: .circle)
            }

            Spacer()

            AirPlayRoutePicker()
                .frame(width: 34, height: 34)
                .glassEffect(.regular, in: .circle)
                .accessibilityLabel("AirPlay")

            if playerManager.handoff.supportsPictureInPicture {
                pictureInPictureButton
            }

            PlayerOptionsMenu()

            Button {
                if playerManager.isFullscreen {
                    exitFullscreen()
                } else {
                    playerManager.dismissPlayer()
                }
            } label: {
                Image(systemName: playerManager.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "xmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .foregroundStyle(.white)
        .padding(12)
    }

    private var pictureInPictureButton: some View {
        let handoff = playerManager.handoff
        return Button {
            playerManager.togglePictureInPicture()
        } label: {
            Group {
                if handoff.preparing == .pictureInPicture {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: handoff.isPictureInPictureActive ? "pip.exit" : "pip.enter")
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(width: 34, height: 34)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(!handoff.isPictureInPictureActive && !playerManager.canStartPictureInPicture)
        .accessibilityLabel(handoff.isPictureInPictureActive ? "Stop picture in picture" : "Picture in picture")
    }

    private var transportBar: some View {
        HStack(spacing: 18) {
            if playerManager.hasPreviousVideo {
                Button {
                    playerManager.playPreviousVideo()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Previous video")
            }

            Button {
                playerManager.togglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 34, height: 34)
            }

            if playerManager.hasNextVideo {
                Button {
                    playerManager.playNextVideo()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("Next video")
            }

            if case .buffering = playerManager.player.state {
                ProgressView()
                    .tint(.white)
            } else if case .loading = playerManager.player.state {
                ProgressView()
                    .tint(.white)
            }

            if !playerManager.captionTracks.isEmpty {
                captionsMenu
            }

            qualityMenu

            if playerManager.currentVideo?.isLive != true {
                speedMenu
            }

            if playerManager.isFullscreen, playerManager.liveChat != nil {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showFullscreenChat.toggle() }
                } label: {
                    Image(systemName: showFullscreenChat
                          ? "bubble.left.and.bubble.right.fill"
                          : "bubble.left.and.bubble.right")
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel(showFullscreenChat ? "Hide chat" : "Show chat")
            }

            Button {
                setFullscreen(!playerManager.isFullscreen)
            } label: {
                Image(systemName: playerManager.isFullscreen
                      ? "arrow.down.right.and.arrow.up.left"
                      : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 30, height: 30)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.bottom, 10)
    }

    private var captionsMenu: some View {
        Menu {
            Button {
                playerManager.selectCaptionTrack(nil)
            } label: {
                if playerManager.selectedCaptionTrack == nil {
                    Label("Off", systemImage: "checkmark")
                } else {
                    Text("Off")
                }
            }

            ForEach(playerManager.captionTracks, id: \.self) { track in
                Button {
                    playerManager.selectCaptionTrack(track)
                } label: {
                    if track == playerManager.selectedCaptionTrack {
                        Label(captionLabel(track), systemImage: "checkmark")
                    } else {
                        Text(captionLabel(track))
                    }
                }
            }
        } label: {
            Image(systemName: playerManager.selectedCaptionTrack == nil
                  ? "captions.bubble"
                  : "captions.bubble.fill")
                .frame(width: 30, height: 30)
        }
    }

    private func captionLabel(_ track: YouTubeCaptionTrack) -> String {
        let name = track.name ?? track.languageCode ?? "Captions"
        return track.isAutoGenerated ? "\(name) (auto)" : name
    }

    private var qualityMenu: some View {
        Menu {
            ForEach(TopiVideoQuality.allCases) { option in
                Button {
                    settings.videoQuality = option
                    playerManager.reloadStreamAtCurrentPosition()
                } label: {
                    if settings.videoQuality == option {
                        Label(option.rawValue, systemImage: "checkmark")
                    } else {
                        Text(option.rawValue)
                    }
                }
            }
        } label: {
            Text(settings.videoQuality.rawValue)
                .font(.caption.weight(.semibold))
                .frame(minWidth: 30, minHeight: 30)
        }
    }

    private var speedMenu: some View {
        Menu {
            ForEach(TopiPlaybackSpeed.allCases) { option in
                Button {
                    settings.playbackSpeed = option.rawValue
                    playerManager.applyPlaybackSpeed()
                } label: {
                    if abs(settings.playbackSpeed - option.rawValue) < 0.01 {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            Text(TopiPlaybackSpeed.label(for: settings.playbackSpeed))
                .font(.caption.weight(.semibold))
                .frame(minWidth: 30, minHeight: 30)
        }
    }
}

// MARK: - Video info and actions

extension PersistentYouTubePlayerView {
    private func videoInfoHeader(video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(video.title.isEmpty ? "Untitled video" : video.title)
                    .font(.headline)
                    .lineLimit(2)

                // Stats under the title
                HStack(spacing: 4) {
                    Text(metaLine(video: video))
                        .font(.system(size: 13))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                    Button {
                        showVideoDetails = true
                    } label: {
                        Text("more...")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(TopiTheme.link)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)

            channelRow(video: video)
                .padding(.horizontal, 12)

            // The actions get their own row: next to the channel, Subscribed,
            // the bell and these were wider than the screen.
            actionIcons(video: video)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Avatar and name (which open the channel), then the bell and Subscribe.
    /// The name is what gives way when space runs short.
    private func channelRow(video: YouTubeVideo) -> some View {
        HStack(spacing: 10) {
            Button {
                guard let channelId = video.channelId else { return }
                router.openChannel(
                    ChannelRoute(channelId: channelId, title: video.channelTitle, avatarURL: video.channelAvatarURL),
                    player: playerManager
                )
            } label: {
                HStack(spacing: 10) {
                    channelAvatar(video: video)
                        .frame(width: 36, height: 36)
                        .clipShape(Circle())
                    if let channel = video.channelTitle, !channel.isEmpty {
                        Text(channel)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                    }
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
                        Text("\(Self.shortTime(chapter.startSeconds)) \(chapter.title)")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(isActive ? TopiTheme.onChipSelected : Color.primary)
                            .padding(.horizontal, 12)
                            .frame(height: TopiTheme.chipHeight)
                            .background(
                                isActive ? TopiTheme.chipSelected : TopiTheme.chip,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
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

    /// Views, likes and age; the channel name is in the channel row below.
    private func metaLine(video: YouTubeVideo) -> String {
        var parts: [String] = []
        if let views = video.shortViewCountText ?? video.viewCountText, !views.isEmpty {
            parts.append(views)
        }
        if let likes = playerManager.likeCountText, !likes.isEmpty {
            parts.append("\(likes) likes")
        }
        if let published = video.publishedTimeText, !published.isEmpty {
            parts.append(published)
        }
        return parts.joined(separator: " • ")
    }

    private func actionIcons(video: YouTubeVideo) -> some View {
        let isLiked = session.isLiked(video.videoId)
        let isDisliked = session.isDisliked(video.videoId)
        let isSaved = session.isSaved(video.videoId)
        let shareURL = URL(string: "https://www.youtube.com/watch?v=\(video.videoId)")

        return HStack(spacing: 12) {
            likeDislikeCapsule(isLiked: isLiked, isDisliked: isDisliked, video: video)
            if let shareURL {
                ShareLink(item: shareURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.primary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
            }
            iconButton(systemName: isSaved ? "bookmark.fill" : "bookmark",
                       active: isSaved) {
                TopiHaptics.selection()
                showPlaylistPicker = true
            }
            iconButton(systemName: "ellipsis") {
                showVideoDetails = true
            }
        }
    }

    /// YouTube's combined like/dislike pill: one capsule, divider, counts.
    private func likeDislikeCapsule(isLiked: Bool, isDisliked: Bool, video: YouTubeVideo) -> some View {
        HStack(spacing: 0) {
            Button {
                TopiHaptics.selection()
                Task { await session.toggleLike(for: video) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(.system(size: 17))
                    if let likes = playerManager.likeCountText, !likes.isEmpty {
                        Text(likes)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(isLiked ? TopiTheme.link : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(TopiTheme.divider)
                .frame(width: 1, height: 20)

            Button {
                TopiHaptics.selection()
                Task { await session.toggleDislike(for: video) }
            } label: {
                Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.system(size: 17))
                    .foregroundStyle(isDisliked ? TopiTheme.link : Color.primary)
                    .frame(width: 40, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .background(TopiTheme.chip, in: Capsule())
    }

    private func iconButton(
        systemName: String,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20))
                .foregroundStyle(active ? TopiTheme.link : Color.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var isPlaying: Bool {
        if case .playing = playerManager.player.state { return true }
        return false
    }

    /// Live streams have no fixed timeline to scrub.
    private func showsSeekBar(for video: YouTubeVideo) -> Bool {
        !video.isLive && playerManager.player.durationSeconds > 0
    }

    @ViewBuilder
    private func channelAvatar(video: YouTubeVideo) -> some View {
        if let avatarURL = video.channelAvatarURL, let url = URL(string: avatarURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    fallbackAvatar
                }
            }
        } else {
            fallbackAvatar
        }
    }

    private var fallbackAvatar: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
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
