import SwiftUI
import SwiftyTube

struct YouTubeShortsView: View {
    @State private var model = YouTubeShortsModel()
    @State private var selectedIndex: Int?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Shorts")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        TopBarActionCluster()
                    }
                }
        }
        .task {
            if !model.shorts.isEmpty {
                selectedIndex = 0
                return
            }
            await model.load()
            if !model.shorts.isEmpty {
                selectedIndex = 0
            }
        }
        .fullScreenCover(isPresented: selectedIndexBinding) {
            if let selectedIndex {
                YouTubeShortsPlayerView(videos: model.shorts, startIndex: selectedIndex)
            }
        }
    }

    private var selectedIndexBinding: Binding<Bool> {
        Binding(
            get: { selectedIndex != nil },
            set: { isPresented in
                if !isPresented {
                    selectedIndex = nil
                }
            }
        )
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.shorts.isEmpty {
            ProgressView("Loading Shorts…")
        } else if let errorMessage = model.errorMessage, model.shorts.isEmpty {
            ContentUnavailableView {
                Label("Couldn’t load Shorts", systemImage: "wifi.exclamationmark")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Try Again") {
                    Task { await model.load() }
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(.white)
            }
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 16) {
                    ForEach(Array(model.shorts.enumerated()), id: \.element.videoId) { index, video in
                        YouTubeShortCard(video: video) {
                            selectedIndex = index
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .refreshable {
                await model.load()
            }
        }
    }
}

private struct YouTubeShortCard: View {
    let video: YouTubeVideo
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .bottomLeading) {
            AsyncImage(url: thumbnailURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay {
                            Image(systemName: "play.rectangle.fill")
                                .font(.largeTitle)
                        }
                }
            }

            LinearGradient(
                colors: [.clear, .black.opacity(0.8)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(video.title.isEmpty ? "Untitled Short" : video.title)
                    .font(.headline)
                    .lineLimit(3)
                if let channelTitle = video.channelTitle {
                    Text(channelTitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .foregroundStyle(.white)
            .padding(16)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .frame(height: 560)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

    private var thumbnailURL: URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }
}
