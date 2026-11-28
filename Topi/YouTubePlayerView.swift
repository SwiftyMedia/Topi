import SwiftUI
import SwiftyTube
import UIKit

struct PersistentYouTubePlayerView: View {
    let onCollapse: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    @State private var showControls = true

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
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                }

                Section {
                    ForEach(Array(playerManager.queue.enumerated()), id: \.element.videoId) { index, item in
                        queueRow(item: item, index: index)
                    }
                    .onDelete { offsets in
                        playerManager.removeFromQueue(at: offsets)
                    }
                    .onMove { source, destination in
                        playerManager.moveQueueItems(from: source, to: destination)
                    }
                } header: {
                    HStack {
                        Text("Queue (\(playerManager.queue.count))")
                        Spacer()
                        if !playerManager.upNext.isEmpty {
                            Button("Clear Up Next") {
                                playerManager.clearUpNext()
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                }

                if !playerManager.relatedVideos.isEmpty {
                    Section("Related Videos") {
                        ForEach(playerManager.relatedVideos, id: \.videoId) { related in
                            relatedRow(video: related)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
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
                playerManager.skipToPrevious()
            } label: {
                Image(systemName: "backward.fill")
                    .frame(width: 30, height: 30)
            }
            .disabled(!playerManager.hasPrevious)
            .opacity(playerManager.hasPrevious ? 1 : 0.4)

            Button {
                playerManager.togglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3.weight(.semibold))
                    .frame(width: 34, height: 34)
            }

            Button {
                playerManager.skipToNext()
            } label: {
                Image(systemName: "forward.fill")
                    .frame(width: 30, height: 30)
            }
            .disabled(!playerManager.hasNext)
            .opacity(playerManager.hasNext ? 1 : 0.4)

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
        VStack(alignment: .leading, spacing: 12) {
            Text(video.title.isEmpty ? "Untitled video" : video.title)
                .font(.headline)

            HStack(spacing: 6) {
                if let channel = video.channelTitle, !channel.isEmpty {
                    Text(channel)
                        .fontWeight(.medium)
                }
                if let views = video.shortViewCountText ?? video.viewCountText, !views.isEmpty {
                    Text("• \(views)")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                let isLiked = session.isLiked(video.videoId)
                let isDisliked = session.isDisliked(video.videoId)

                Button {
                    Task { await session.toggleLike(for: video) }
                } label: {
                    Label(isLiked ? "Liked" : "Like", systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .tint(isLiked ? .accentColor : .primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Button {
                    Task { await session.toggleDislike(for: video) }
                } label: {
                    Label(isDisliked ? "Disliked" : "Dislike", systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                }
                .tint(isDisliked ? .accentColor : .primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer()

                Button {
                    onCollapse()
                } label: {
                    Image(systemName: "pip.enter")
                        .padding(8)
                }
                .glassEffect(.regular.interactive(), in: .circle)
            }
            .font(.subheadline.weight(.medium))
            .buttonStyle(.plain)
        }
    }

    private func queueRow(item: YouTubeVideo, index: Int) -> some View {
        let isCurrent = index == playerManager.currentIndex
        return Button {
            playerManager.playFromQueue(at: index)
        } label: {
            HStack(spacing: 12) {
                YouTubeVideoThumbnail(url: item.thumbnailURL.flatMap(URL.init(string:)), placeholder: "play.rectangle")
                    .frame(width: 72, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? "Untitled video" : item.title)
                        .font(.subheadline.weight(isCurrent ? .bold : .regular))
                        .lineLimit(2)
                        .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    if let channel = item.channelTitle {
                        Text(channel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if isCurrent {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func relatedRow(video: YouTubeVideo) -> some View {
        HStack(spacing: 12) {
            Button {
                playerManager.playNow(video)
            } label: {
                HStack(spacing: 12) {
                    YouTubeVideoThumbnail(url: video.thumbnailURL.flatMap(URL.init(string:)), placeholder: "play.rectangle")
                        .frame(width: 88, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title.isEmpty ? "Untitled video" : video.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(2)
                        if let channel = video.channelTitle {
                            Text(channel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    playerManager.playNext(video)
                } label: {
                    Label("Play Next", systemImage: "text.insert")
                }
                Button {
                    playerManager.enqueue(video)
                } label: {
                    Label("Add to Queue", systemImage: "text.append")
                }
                Button {
                    Task { await session.toggleLike(for: video) }
                } label: {
                    let liked = session.isLiked(video.videoId)
                    Label(liked ? "Remove Like" : "Like Video", systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
            } label: {
                Image(systemName: "plus.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var isPlaying: Bool {
        if case .playing = playerManager.player.state { return true }
        return false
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
                    .overlay(alignment: .topTrailing) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.headline)
                                .padding(12)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .padding()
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
        VStack(alignment: .leading, spacing: 12) {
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
