//
//  YouTubeSearchView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct YouTubeSearchView: View {
    /// Query submitted from the home tab's `.searchable` field; searched
    /// once on appear.
    var initialQuery: String? = nil

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var model = YouTubeSearchModel()
    @State private var query = ""

    var body: some View {
        content
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search YouTube")
            .onSubmit(of: .search) {
                Task { await model.search(query: query, using: session) }
            }
            .task {
                if let initialQuery, !initialQuery.isEmpty {
                    query = initialQuery
                    await model.search(query: initialQuery, using: session)
                }
            }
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
                    Task { await model.search(query: query, using: session) }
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
                        VideoRowView(video: video) {
                            playerManager.playNow(video)
                        }
                        .onAppear {
                            if video.videoId == model.results.last?.videoId {
                                Task { await model.loadMore(using: session) }
                            }
                        }
                    }

                    if model.isLoadingMore {
                        ProgressView()
                            .padding(.vertical, 12)
                    }
                }
                .padding(.vertical, 12)
            }
            .background(TopiTheme.background.ignoresSafeArea())
            .refreshable {
                await model.search(query: query, using: session)
            }
        }
    }
}
