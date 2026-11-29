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
            .onDisappear {
                if playerManager.isFullscreen {
                    playerManager.isFullscreen = false
                    TopiOrientation.setPortrait()
                }
            }
        }
    }

    private func fullscreenPlayer(video: YouTubeVideo) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            videoSurface(video: video)
                .ignoresSafeArea()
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

                Section {
                    CommentsView(video: video, commentsContinuation: playerManager.commentsContinuation)
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 12, trailing: 12))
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
        .sheet(isPresented: $showVideoDetails) {
            if let video = playerManager.currentVideo {
                VideoDetailsSheet(video: video)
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
                    VStack {
                        topBar
                        Spacer()
                        transportBar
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
                    playerManager.isFullscreen = false
                    TopiOrientation.setPortrait()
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

            speedMenu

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
                channelAvatar(video: video)
                    .frame(width: 36, height: 36)
                    .clipShape(Circle())

                subscribeButton(video: video)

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
            Task { await session.toggleSubscription(for: channelId) }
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
            iconButton(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                       active: isLiked) {
                Task { await session.toggleLike(for: video) }
            }
            iconButton(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                       active: isDisliked) {
                Task { await session.toggleDislike(for: video) }
            }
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
                session.toggleSave(for: video)
            }
            iconButton(systemName: "ellipsis") {
                showVideoDetails = true
            }
        }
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

struct VideoDetailsSheet: View {
    let video: YouTubeVideo
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(\.dismiss) private var dismiss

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
                                if let handle = video.channelTitle {
                                    Text("@\(handle)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Section("Details") {
                    if let views = video.viewCountText ?? video.shortViewCountText {
                        HStack {
                            Label("Views", systemImage: "eye")
                            Spacer()
                            Text(views)
                        }
                    }

                    if let published = video.publishedTimeText {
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
            .navigationTitle("Video Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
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
