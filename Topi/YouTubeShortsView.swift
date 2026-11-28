import SwiftUI
import SwiftyTube

struct YouTubeShortsView: View {
    @State private var model = YouTubeShortsModel()

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Shorts")
                .toolbarTitleDisplayMode(.inline)
        }
        .task {
            await model.load()
        }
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
            }
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 16) {
                    ForEach(model.shorts, id: \.videoId) { video in
                        YouTubeShortCard(video: video)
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

    var body: some View {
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
