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
    @State private var settings = TopiSettings.shared
    @State private var showControls = true
    @State private var showVideoDetails = false
    @State private var showChannelSheet = false
    @State private var showPlaylistPicker = false
    @State private var liveChat = LiveChatModel()
    @State private var showLiveChat = false
    @State private var showFullscreenChat = false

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
        playerManager.isFullscreen = false
        TopiOrientation.setPortrait()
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

                if !playerManager.relatedVideos.isEmpty {
                    Section {
                        ForEach(playerManager.relatedVideos, id: \.videoId) { related in
                            VideoRowView(video: related) {
                                playerManager.playNow(related)
                            }
                            .listRowInsets(EdgeInsets())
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
        .sheet(isPresented: $showChannelSheet) {
            if let video = playerManager.currentVideo, let channelId = video.channelId {
                ChannelView(
                    channelId: channelId,
                    title: video.channelTitle,
                    avatarURL: video.channelAvatarURL
                )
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
                .contentShape(Rectangle())
                .onTapGesture {
                    guard playerManager.streamTarget != nil else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls.toggle()
                    }
                }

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

    private var transportBar: some View {
        HStack(spacing: 18) {
            Button {
                playerManager.togglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 34, height: 34)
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
                playerManager.isFullscreen.toggle()
                if playerManager.isFullscreen {
                    TopiOrientation.setLandscape()
                } else {
                    TopiOrientation.setPortrait()
                }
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

    private func videoInfoHeader(video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(video.title.isEmpty ? "Untitled video" : video.title)
                .font(.headline)
                .lineLimit(2)

            // Channel + stats meta line under the title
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

            // Channel row: avatar + name + subscribe | icon actions
            HStack(spacing: 10) {
                Button {
                    showChannelSheet = true
                } label: {
                    channelAvatar(video: video)
                        .frame(width: 36, height: 36)
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(video.channelId == nil)

                subscribeButton(video: video)

                if let channelId = video.channelId,
                   !channelId.isEmpty,
                   session.isSubscribed(channelId) {
                    notificationBell(channelId: channelId, videoId: video.videoId)
                }

                Spacer(minLength: 8)

                actionIcons(video: video)
            }
            .padding(.horizontal, 12)
        }
    }

    private func subscribeButton(video: YouTubeVideo) -> some View {
        let isSubscribed = session.isSubscribed(video.channelId)
        let isEnabled = !(video.channelId ?? "").isEmpty

        return Button {
            guard let channelId = video.channelId, !channelId.isEmpty else { return }
            TopiHaptics.impact(.medium)
            Task {
                await session.toggleSubscription(
                    for: channelId,
                    details: ChannelSubscriptionInfo(video: video)
                )
            }
        } label: {
            HStack(spacing: 4) {
                if isSubscribed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(isSubscribed ? "Subscribed" : "Subscribe")
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isSubscribed ? TopiTheme.textSecondary : TopiTheme.onChipSelected)
            .padding(.horizontal, 14)
            .frame(height: TopiTheme.pillHeight)
            .background(isSubscribed ? TopiTheme.chip : TopiTheme.chipSelected, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }

    private func notificationBell(channelId: String, videoId: String) -> some View {
        let preference = session.notificationPreference(for: channelId)
        return Menu {
            ForEach(YouTubeNotificationPreference.allCases, id: \.self) { option in
                Button {
                    Task { await session.setNotificationPreference(option, for: channelId, videoId: videoId) }
                } label: {
                    if preference == option {
                        Label(notificationLabel(option), systemImage: "checkmark")
                    } else {
                        Text(notificationLabel(option))
                    }
                }
            }
        } label: {
            Image(systemName: preference == .all ? "bell.fill" : "bell")
                .font(.system(size: 18))
                .foregroundStyle(Color.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
    }

    private func notificationLabel(_ preference: YouTubeNotificationPreference) -> String {
        switch preference {
        case .all: return "All"
        case .personalized: return "Personalized"
        case .none: return "None"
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

    private func metaLine(video: YouTubeVideo) -> String {
        var parts: [String] = []
        if let channel = video.channelTitle, !channel.isEmpty {
            parts.append(channel)
        }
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

/// The full description panel: title, channel, stats, the description with
/// tappable timestamps and links, then technical details and the transcript.
struct VideoDetailsSheet: View {
    let video: YouTubeVideo
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(\.dismiss) private var dismiss
    @State private var linkedChannelId: String?
    @State private var linkedPlaylistId: String?

    private var details: YouTubeVideoDetails? {
        playerManager.currentVideo?.videoId == video.videoId ? playerManager.videoDetails : nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(video.title.isEmpty ? "Untitled video" : video.title)
                            .font(.headline)
                            .lineLimit(3)

                        HStack(spacing: 12) {
                            channelAvatar(video: video)
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                if let channel = video.channelTitle {
                                    Text(channel)
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                }
                                if let subscribers = details?.subscriberCountText, !subscribers.isEmpty {
                                    Text(subscribers)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else if let channelId = video.channelId,
                                          let handle = session.channelSubscriptions[channelId]?.handle,
                                          !handle.isEmpty {
                                    Text(ChannelHandle.display(handle))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        factoids
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let details, !details.description.isEmpty || !details.hashtags.isEmpty {
                    Section {
                        if !details.hashtags.isEmpty {
                            Text(details.hashtags.joined(separator: " "))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(TopiTheme.link)
                        }
                        if !details.description.isEmpty {
                            VideoDescriptionText(
                                details: details,
                                currentVideoId: video.videoId,
                                onAction: handle
                            )
                        }
                    }
                }

                Section("Details") {
                    if let views = video.viewCountText ?? video.shortViewCountText {
                        HStack {
                            Label("Views", systemImage: "eye")
                            Spacer()
                            Text(views)
                        }
                    }

                    if let published = details?.dateText ?? video.publishedTimeText {
                        HStack {
                            Label("Published", systemImage: "calendar")
                            Spacer()
                            Text(published)
                        }
                    }

                    if let duration = video.durationSeconds {
                        HStack {
                            Label("Duration", systemImage: "clock")
                            Spacer()
                            Text(DurationFormat.playbackTime(TimeInterval(duration)))
                        }
                    }

                    if video.isLive {
                        HStack {
                            Label("Status", systemImage: "livephoto")
                            Spacer()
                            Text("Live")
                                .foregroundStyle(.red)
                        }
                    }

                    if let channelId = video.channelId {
                        HStack {
                            Label("Channel ID", systemImage: "person")
                            Spacer()
                            Text(channelId)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    HStack {
                        Label("Video ID", systemImage: "video")
                        Spacer()
                        Text(video.videoId)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Section {
                    NavigationLink {
                        TranscriptView(videoId: video.videoId)
                    } label: {
                        Label("Transcript", systemImage: "text.alignleft")
                    }
                }
            }
            .navigationTitle("Description")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .navigationDestination(item: $linkedPlaylistId) { playlistId in
                PlaylistVideosView(playlistId: playlistId, title: "Playlist")
            }
        }
        .sheet(isPresented: Binding(
            get: { linkedChannelId != nil },
            set: { if !$0 { linkedChannelId = nil } }
        )) {
            if let channelId = linkedChannelId {
                ChannelView(channelId: channelId, title: nil, avatarURL: nil)
            }
        }
    }

    /// YouTube's three stat tiles: likes, views, upload date.
    @ViewBuilder
    private var factoids: some View {
        let tiles: [(value: String, label: String)] = [
            playerManager.likeCountText.map { ($0, "Likes") },
            (video.viewCountText ?? video.shortViewCountText).map { (Self.compactViews($0), "Views") },
            (details?.dateText ?? details?.relativeDateText).map { ($0, "Uploaded") }
        ].compactMap { $0 }

        if !tiles.isEmpty {
            HStack(alignment: .top, spacing: 0) {
                ForEach(tiles, id: \.label) { tile in
                    VStack(spacing: 2) {
                        Text(tile.value)
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(tile.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 4)
        }
    }

    /// "3,809,648 views" → "3,809,648" (the tile label already says Views).
    private static func compactViews(_ text: String) -> String {
        text.replacingOccurrences(of: " views", with: "")
            .replacingOccurrences(of: " view", with: "")
    }

    private func handle(_ action: DescriptionLinkAction) {
        switch action {
        case .seek(let seconds):
            playerManager.seek(to: Double(seconds))
            dismiss()
        case .playVideo(let videoId, let startSeconds):
            playerManager.playNow(
                YouTubeVideo(videoId: videoId, title: ""),
                startAt: startSeconds.map(Double.init)
            )
            dismiss()
        case .openChannel(let channelId):
            linkedChannelId = channelId
        case .openPlaylist(let playlistId):
            linkedPlaylistId = playlistId
        case .openURL:
            // Handled by the system before reaching here.
            break
        }
    }

    @ViewBuilder
    private func channelAvatar(video: YouTubeVideo) -> some View {
        if let avatarURL = video.channelAvatarURL, let url = URL(string: avatarURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Circle()
                        .fill(.quaternary)
                        .overlay {
                            Image(systemName: "person.fill")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                }
            }
        } else {
            Circle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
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
