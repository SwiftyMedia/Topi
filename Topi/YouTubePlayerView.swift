import SwiftUI
import SwiftyTube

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

            if let streamURL = model.streamURL {
                MpvPlayerView(controller: player)
                    .task(id: streamURL) {
                        player.play(url: streamURL)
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
                        Task { await model.load() }
                    }
                }
                .foregroundStyle(.white)
            }
        }
        .task {
            await model.load()
        }
        .fullScreenCover(isPresented: $isFullscreen) {
            YouTubePlayerView(video: video, isShort: isShort, allowsFullscreen: false)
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
                Spacer()
                if case .buffering = player.state {
                    ProgressView()
                }
            }
            .font(.title3)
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
    @State private var selectedIndex: Int

    init(videos: [YouTubeVideo], startIndex: Int) {
        self.videos = videos
        self.startIndex = startIndex
        _selectedIndex = State(initialValue: startIndex)
    }

    var body: some View {
        TabView(selection: $selectedIndex) {
            ForEach(Array(videos.enumerated()), id: \.element.videoId) { index, video in
                YouTubePlayerView(video: video, isShort: true)
                    .tag(index)
                    .ignoresSafeArea()
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(.black)
    }
}
