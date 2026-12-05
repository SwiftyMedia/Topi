//
//  YouTubeSearchView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct YouTubeSearchView: View {
    /// A query to search once on appear.
    var initialQuery: String?

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @State private var model = YouTubeSearchModel()
    @State private var query = ""
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        ZStack {
            if model.hasSearched {
                results
            }
            if showsSuggestions {
                SearchSuggestionsList(
                    text: query,
                    suggestions: model.suggestions,
                    recents: model.recents,
                    onSearch: { submit($0) },
                    onFill: { query = $0 + " " }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(TopiTheme.background.ignoresSafeArea())
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search YouTube")
        .searchFocused($isFieldFocused)
        // YouTube does its own "Did you mean", and keeps the query as typed.
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .onSubmit(of: .search) { submit(query) }
        .task(id: SuggestionRequest(text: query, isEditing: isFieldFocused)) {
            guard isFieldFocused else { return }
            await model.updateSuggestions(for: query)
        }
        .task {
            if let initialQuery, !initialQuery.isEmpty, !model.hasSearched {
                query = initialQuery
                await model.search(initialQuery, using: session)
            }
        }
    }

    /// Suggestions cover the results while you're typing, and stand in for
    /// them before the first search.
    private var showsSuggestions: Bool {
        isFieldFocused || !model.hasSearched
    }

    private func submit(_ text: String, correctsSpelling: Bool = true) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        query = text
        isFieldFocused = false
        Task { await model.search(text, correctsSpelling: correctsSpelling, using: session) }
    }

    // MARK: - Results

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 16, pinnedViews: [.sectionHeaders]) {
                Section {
                    if let correction = model.correction {
                        SearchCorrectionBanner(correction: correction) { text, correctsSpelling in
                            submit(text, correctsSpelling: correctsSpelling)
                        }
                    }
                    resultRows
                } header: {
                    SearchFilterBar(options: model.options) { options in
                        Task { await model.setOptions(options, using: session) }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(TopiTheme.background.ignoresSafeArea())
        .refreshable {
            await model.refresh(using: session)
        }
    }

    @ViewBuilder
    private var resultRows: some View {
        if model.isLoading && model.entries.isEmpty {
            ProgressView("Searching…")
                .padding(.top, 80)
        } else if let errorMessage = model.errorMessage, model.entries.isEmpty {
            ContentUnavailableView {
                Label("Couldn’t search YouTube", systemImage: "magnifyingglass")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Try Again") {
                    Task { await model.refresh(using: session) }
                }
            }
            .padding(.top, 40)
        } else if model.entries.isEmpty {
            ContentUnavailableView {
                Label("No results", systemImage: "magnifyingglass")
            } description: {
                if !model.options.isDefault {
                    Text("Try removing some filters.")
                }
            }
            .padding(.top, 40)
        } else if model.options.type == .shorts, !TopiSettings.shared.hideShorts {
            shortsGrid
        } else {
            ForEach(visibleEntries) { entry in
                row(for: entry.item)
                    .onAppear {
                        if entry.id == visibleEntries.last?.id {
                            Task { await model.loadMore(using: session) }
                        }
                    }
            }
            if model.isLoadingMore {
                ProgressView()
                    .padding(.vertical, 12)
            }
        }
    }

    /// Results without Shorts when they're hidden in Settings. The last
    /// result still loads more, so the list keeps going.
    private var visibleEntries: [YouTubeSearchModel.Entry] {
        guard TopiSettings.shared.hideShorts else { return model.entries }
        return model.entries.filter { entry in
            switch entry.item {
            case .video(let video): return !video.isShort
            case .shelf(let shelf): return !shelf.videos.allSatisfy(\.isShort)
            case .channel, .playlist: return true
            }
        }
    }

    /// The Shorts filter as a two-column grid; a tile opens the pager over
    /// every Short found so far.
    private var shortsGrid: some View {
        let shorts = model.entries.flatMap { entry -> [YouTubeVideo] in
            switch entry.item {
            case .video(let video): [video]
            case .shelf(let shelf): shelf.videos
            case .channel, .playlist: []
            }
        }
        return VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(Array(shorts.enumerated()), id: \.offset) { index, video in
                    NavigationLink(value: ShortsRoute(videos: shorts, startIndex: index)) {
                        ShortsTile(video: video, showsTitle: true)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if index == shorts.count - 1 {
                            Task { await model.loadMore(using: session) }
                        }
                    }
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            if model.isLoadingMore {
                ProgressView()
                    .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private func row(for item: YouTubeSearchItem) -> some View {
        switch item {
        case .video(let video):
            VideoRowView(video: video) { open(video) }
        case .channel(let channel):
            SearchChannelRow(channel: channel)
        case .playlist(let playlist):
            PlaylistRowView(playlist: playlist, showsChannel: true)
        case .shelf(let shelf):
            if shelf.videos.allSatisfy(\.isShort) {
                SearchShortsShelf(shelf: shelf)
            } else {
                SearchVideoShelf(shelf: shelf) { open($0) }
            }
        }
    }

    /// Shorts open in the Shorts pager; everything else in the player.
    private func open(_ video: YouTubeVideo) {
        if video.isShort {
            router.push(ShortsRoute(videos: [video], startIndex: 0))
        } else {
            playerManager.playNow(video)
        }
    }
}

private struct SuggestionRequest: Equatable {
    let text: String
    let isEditing: Bool
}
