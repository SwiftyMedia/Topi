//
//  HashtagView.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

struct HashtagRoute: Hashable {
    /// Without the "#"
    let tag: String
    /// The `FEhashtag` params from the link, when it had them
    var params: String?
}

/// A hashtag's page: "#tag", how many videos use it, and the videos
struct HashtagView: View {
    let route: HashtagRoute

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var model = HashtagModel()

    var body: some View {
        content
            .background(TopiTheme.background.ignoresSafeArea())
            .navigationTitle("#\(route.tag)")
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.loadIfNeeded(route, client: session.client) }
    }

    @ViewBuilder
    private var content: some View {
        if let page = model.page {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(page)
                    VideoGrid(spacing: 0) {
                        ForEach(FeedPreferences.visible(page.videos), id: \.videoId) { video in
                            VideoRowView(video: video) {
                                playerManager.playNow(video)
                            }
                            .dimmedIfWatched(video)
                        }
                    }
                    if let continuation = page.continuation {
                        // Pages from the end of the list, so it keeps going when filters hide a page's last rows
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .task(id: continuation) { await model.loadMore(client: session.client) }
                    }
                }
                .padding(.bottom, 24)
            }
            .refreshable { await model.load(route, client: session.client) }
        } else if let error = model.errorMessage {
            TopiMessageView(
                title: "Couldn’t load #\(route.tag)",
                systemImage: "number",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await model.load(route, client: session.client) }
            }
        } else {
            TopiLoadingView()
        }
    }

    private func header(_ page: YouTubeHashtagPage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(page.title)
                .font(.largeTitle.bold())
                .lineLimit(2)
            if let stats = page.statsText {
                Text(stats)
                    .font(.subheadline)
                    .foregroundStyle(TopiTheme.textSecondary)
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.top, 8)
        .padding(.bottom, 16)
    }
}

@MainActor
@Observable
final class HashtagModel {
    private(set) var page: YouTubeHashtagPage?
    private(set) var errorMessage: String?
    private(set) var isLoadingMore = false

    func loadIfNeeded(_ route: HashtagRoute, client: InnerTubeClient) async {
        guard page == nil else { return }
        await load(route, client: client)
    }

    func load(_ route: HashtagRoute, client: InnerTubeClient) async {
        errorMessage = nil
        do {
            var params = route.params
            if params == nil {
                let encoded = route.tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? route.tag
                let resolved = try await client.resolveURL("https://www.youtube.com/hashtag/\(encoded)", client: .web)
                params = YouTubeHashtagParser.browseParams(inResolved: resolved)
            }
            guard let params else {
                errorMessage = "YouTube has no page for this hashtag."
                return
            }
            let json = try await client.browse(browseId: YouTubeHashtagParser.browseId, params: params, client: .web)
            page = YouTubeHashtagParser.page(in: json, tag: route.tag)
        } catch {
            if page == nil { errorMessage = error.localizedDescription }
        }
    }

    func loadMore(client: InnerTubeClient) async {
        guard let token = page?.continuation, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let json = try? await client.browse(continuation: token, client: .web) else { return }
        let known = Set(page?.videos.map(\.videoId) ?? [])
        page?.videos.append(contentsOf: YouTubeFeedParser.videos(in: json).filter { !known.contains($0.videoId) })
        let next = YouTubeFeedParser.continuation(in: json)
        page?.continuation = next == token ? nil : next
    }
}
