import SwiftUI
import SwiftyTube

struct YouTubeSearchView: View {
    @State private var model = YouTubeSearchModel()
    @State private var query = ""
    @State private var selectedVideo: YouTubeVideo?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Search")
                .searchable(text: $query, prompt: "Search YouTube")
                .onSubmit(of: .search) {
                    Task { await model.search(query: query) }
                }
        }
        .fullScreenCover(isPresented: selectedVideoBinding) {
            if let selectedVideo {
                YouTubePlayerView(video: selectedVideo)
            }
        }
    }

    private var selectedVideoBinding: Binding<Bool> {
        Binding(
            get: { selectedVideo != nil },
            set: { isPresented in
                if !isPresented {
                    selectedVideo = nil
                }
            }
        )
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.results.isEmpty {
            ProgressView("Searching…")
        } else if let errorMessage = model.errorMessage, model.results.isEmpty {
            ContentUnavailableView {
                Label("Couldn’t search YouTube", systemImage: "magnifyingglass")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Try Again") {
                    Task { await model.search(query: query) }
                }
            }
        } else if !model.hasSearched {
            ContentUnavailableView {
                Label("Search YouTube", systemImage: "magnifyingglass")
            } description: {
                Text("Find videos from your account and across YouTube.")
            }
        } else if model.results.isEmpty {
            ContentUnavailableView("No results", systemImage: "magnifyingglass")
        } else {
            ScrollView {
                LazyVStack(spacing: 20) {
                    ForEach(model.results, id: \.videoId) { video in
                        YouTubeSearchResultRow(video: video) {
                            selectedVideo = video
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            .refreshable {
                await model.search(query: query)
            }
        }
    }
}

private struct YouTubeSearchResultRow: View {
    let video: YouTubeVideo
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                YouTubeVideoThumbnail(url: thumbnailURL, placeholder: "play.rectangle")
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                Text(video.title.isEmpty ? "Untitled video" : video.title)
                    .font(.headline)
                    .lineLimit(2)

                if let channelTitle = video.channelTitle {
                    Text(channelTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    private var thumbnailURL: URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }
}
