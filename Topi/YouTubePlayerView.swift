import SwiftUI
import SwiftyTube
import UIKit

struct PersistentYouTubePlayerView: View {
    let onCollapse: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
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
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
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
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowSeparator(.hidden)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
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

    private func videoInfoHeader(video: YouTubeVideo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Title on top - fills first row
            Text(video.title.isEmpty ? "Untitled video" : video.title)
                .font(.headline)
                .lineLimit(2)

            // Channel row with avatar, @handle, subscribe
            HStack(spacing: 10) {
                channelAvatar(video: video)
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())

                HStack(spacing: 4) {
                    if let channel = video.channelTitle, !channel.isEmpty {
                        Text("@\(channel)")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                    } label: {
                        Text("Subscribe")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .foregroundStyle(.white)
                }
            }

            // Stats row with views, likes, published date
            HStack(spacing: 12) {
                if let views = video.shortViewCountText ?? video.viewCountText, !views.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "eye")
                            .font(.caption)
                        Text(views)
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                }

                if let published = video.publishedTimeText, !published.isEmpty {
                    Text(published)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    showVideoDetails = true
                } label: {
                    Text("more...")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }

            // Action buttons row
            HStack(spacing: 12) {
                let isLiked = session.isLiked(video.videoId)
                let isDisliked = session.isDisliked(video.videoId)

                Button {
                    Task { await session.toggleLike(for: video) }
                } label: {
                    Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(.title3)
                        .foregroundStyle(isLiked ? Color.accentColor : Color.primary)
                }

                Button {
                    Task { await session.toggleDislike(for: video) }
                } label: {
                    Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .font(.title3)
                        .foregroundStyle(isDisliked ? Color.accentColor : Color.primary)
                }

                Button {
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title3)
                        .foregroundStyle(.primary)
                }

                Button {
                } label: {
                    Image(systemName: "bookmark")
                        .font(.title3)
                        .foregroundStyle(.primary)
                }

                Spacer()
            }
            .buttonStyle(.plain)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "music.note")
                            Text("Music in this video")
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .foregroundStyle(.primary)

                    Button {
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "text.alignleft")
                            Text("Transcript")
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .foregroundStyle(.primary)
                }
                .padding(.horizontal, 1)
            }
        }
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

// MARK: - Shorts Player

struct YouTubePlayerView: View {
    let video: YouTubeVideo
    let isShort: Bool
    let allowsFullscreen: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var model: YouTubePlayerModel
    @State private var player = MpvPlayerController()
    @State private var isFullscreen = false

    init(video: YouTubeVideo, isShort: Bool = false, allowsFullscreen: Bool = true) {
        self.video = video
        self.isShort = isShort
        self.allowsFullscreen = allowsFullscreen
        _model = State(initialValue: YouTubePlayerModel(video: video))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let streamTarget = model.streamTarget {
                MpvPlayerView(controller: player)
                    .task(id: streamTarget) {
                        player.play(target: streamTarget)
                    }
                    .overlay(alignment: .bottom) {
                        controls
                    }
            } else if model.isLoading {
                ProgressView("Preparing video…")
                    .tint(.white)
                    .foregroundStyle(.white)
            } else if let errorMessage = model.errorMessage {
                ContentUnavailableView {
                    Label("Playback unavailable", systemImage: "play.slash")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") {
                        Task { await model.retry() }
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .task {
            await model.load()
        }
        .onChange(of: player.state) { _, state in
            guard case .failed = state else { return }
            Task {
                await model.retry()
            }
        }
        .fullScreenCover(isPresented: $isFullscreen) {
            YouTubePlayerView(video: video, isShort: isShort, allowsFullscreen: false)
                .onAppear {
                    TopiOrientation.setLandscape()
                }
                .onDisappear {
                    TopiOrientation.setPortrait()
                }
        }
    }

    private var controls: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if let channelTitle = video.channelTitle {
                        Text(channelTitle)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .padding(12)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                }

                Text(video.title)
                    .font(.headline)
                    .lineLimit(2)

                HStack {
                    Button {
                        if case .playing = player.state {
                            player.pause()
                        } else {
                            player.resume()
                        }
                    } label: {
                        Image(systemName: player.state == .playing ? "pause.fill" : "play.fill")
                    }
                    if allowsFullscreen {
                        Button {
                            isFullscreen = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                    if case .failed = player.state {
                        Button {
                            Task { await model.retry() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    Spacer()
                    if case .buffering = player.state {
                        ProgressView()
                    }
                }
                .font(.title3)
                if case .loading = player.state {
                    ProgressView("Loading…")
                }
                if case .buffering = player.state {
                    ProgressView("Buffering…")
                }
            }
            .foregroundStyle(.white)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 20) {
                Spacer()

                Button {
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "heart")
                            .font(.title2)
                        Text("Like")
                            .font(.caption2)
                    }
                }

                Button {
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "bubble.right")
                            .font(.title2)
                        Text("Comment")
                            .font(.caption2)
                    }
                }

                Button {
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.title2)
                        Text("Share")
                            .font(.caption2)
                    }
                }

                Button {
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "bookmark")
                            .font(.title2)
                        Text("Save")
                            .font(.caption2)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.trailing, 12)
            .padding(.bottom, 80)
        }
        .background(.black.opacity(0.7))
    }
}

struct YouTubeShortsPlayerView: View {
    let videos: [YouTubeVideo]
    let startIndex: Int

    @Environment(\.dismiss) private var dismiss
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var selectedIndex: Int?

    init(videos: [YouTubeVideo], startIndex: Int) {
        self.videos = videos
        self.startIndex = startIndex
        _selectedIndex = State(initialValue: startIndex)
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(videos.enumerated()), id: \.element.videoId) { index, video in
                    YouTubePlayerView(video: video, isShort: true)
                        .ignoresSafeArea()
                        .containerRelativeFrame(.vertical)
                        .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selectedIndex)
        .background(.black)
        .onChange(of: selectedIndex) { _, index in
            preloadAround(index)
        }
        .onAppear {
            playerManager.pauseForExternalPlayback()
            TopiOrientation.setPortrait()
        }
        .onDisappear {
            TopiOrientation.setPortrait()
        }
    }

    private func preloadAround(_ index: Int?) {
        guard let index else { return }
        let indexes = [index - 1, index + 1].filter { videos.indices.contains($0) }
        for preloadIndex in indexes {
            let preloadVideo = videos[preloadIndex]
            Task {
                let model = YouTubePlayerModel(video: preloadVideo)
                await model.load()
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
