//
//  YouTubeSearchView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// Search laid out like Trop's: a field and filters on top, results grouped by kind, a swipe from the edge to leave
struct YouTubeSearchView: View {
    /// A query to search once on appear.
    var initialQuery: String?

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = YouTubeSearchModel()
    @State private var query = ""
    @FocusState private var isFieldFocused: Bool

    /// Videos the All view shows before the other kinds; the rest come after them
    private let leadingVideoCount = 3
    private static let topID = "top"

    var body: some View {
        VStack(spacing: 0) {
            topBar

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
                    .background(TopiTheme.background)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .background(TopiTheme.background.ignoresSafeArea())
        // Pushed pages still say "< Search"
        .navigationTitle("Search")
        .toolbar(.hidden, for: .navigationBar)
        // The strip sits in the page margin and takes the touch, so the row under the finger isn't tapped too
        .overlay(alignment: .leading) {
            Color.clear
                .frame(width: TopiTheme.pagePadding)
                .contentShape(Rectangle())
                .gesture(backSwipe)
        }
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
        .onAppear { focusIfIdle() }
        .onChange(of: router.selectedTab) { focusIfIdle() }
    }

    /// Suggestions cover the results while you're typing, and stand in for
    /// them before the first search.
    private var showsSuggestions: Bool {
        isFieldFocused || !model.hasSearched
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(TopiTheme.textSecondary)
                TextField("Search YouTube", text: $query)
                    .focused($isFieldFocused)
                    .submitLabel(.search)
                    // YouTube does its own "Did you mean", and keeps the query as typed.
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { submit(query) }
                if !query.isEmpty {
                    Button {
                        query = ""
                        isFieldFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .glassEffect(.regular.interactive(), in: .capsule)

            SearchFiltersButton(options: model.options) { options in
                Task { await model.setOptions(options, using: session) }
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 8)
        .frame(maxWidth: TopiLayout.readableWidth)
        .frame(maxWidth: .infinity)
    }

    /// No close button: a swipe in from the left edge goes back to the tab you came from, as in Trop
    private var backSwipe: some Gesture {
        DragGesture(minimumDistance: 10)
            .onEnded { value in
                let isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                guard isHorizontal, value.translation.width > 80 || value.predictedEndTranslation.width > 200 else { return }
                isFieldFocused = false
                router.leaveSearch()
            }
    }

    /// Opening Search to an empty page puts the cursor in the field
    private func focusIfIdle() {
        guard router.selectedTab == .search, !model.hasSearched, query.isEmpty else { return }
        isFieldFocused = true
    }

    private func submit(_ text: String, correctsSpelling: Bool = true) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        query = text
        isFieldFocused = false
        Task { await model.search(text, correctsSpelling: correctsSpelling, using: session) }
    }

    private func show(_ type: YouTubeSearchFilter?) {
        var options = model.options
        options.type = type
        Task { await model.setOptions(options, using: session) }
    }

    // MARK: - Results

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                    Color.clear
                        .frame(height: 0)
                        .id(Self.topID)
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
                // Mixed results (channels, shelves) stay one column, centered in a wide window
                .frame(maxWidth: TopiLayout.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable {
                await model.refresh(using: session)
            }
            // A new filter starts at the top, not partway down the old results
            .onChange(of: model.options) {
                proxy.scrollTo(Self.topID, anchor: .top)
            }
        }
    }

    @ViewBuilder
    private var resultRows: some View {
        if model.isLoading && model.entries.isEmpty {
            ProgressView("Searching…")
                .frame(maxWidth: .infinity)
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
            noResults
        } else {
            switch model.options.type {
            case nil:
                allSections
            case .shorts where !TopiSettings.shared.hideShorts:
                shortsGrid
            case .video:
                rows(model.videoEntries)
            default:
                rows(model.visibleEntries)
            }
            loadMoreFooter
        }
    }

    private var noResults: some View {
        ContentUnavailableView {
            Label("No results", systemImage: "magnifyingglass")
        } description: {
            if !model.options.isDefault {
                Text("Try removing some filters.")
            }
        }
        .padding(.top, 40)
    }

    /// The All view, a section per kind: the channel searched for, a few videos, Shorts,
    /// channels, playlists, YouTube's own shelves, then the rest of the videos
    @ViewBuilder
    private var allSections: some View {
        let sections = model.sections
        if sections.isEmpty {
            noResults
        } else {
            if let channel = sections.topChannel {
                SearchTopChannelCard(channel: channel)
            }

            if !sections.videos.isEmpty {
                sectionHeader("Videos", type: .video)
                ForEach(sections.videos.prefix(leadingVideoCount), id: \.videoId) { video in
                    videoRow(video)
                }
            }

            if !sections.shorts.isEmpty, !TopiSettings.shared.hideShorts {
                sectionHeader("Shorts", type: .shorts)
                shortsRow(sections.shorts)
            }

            if !sections.channels.isEmpty {
                sectionHeader("Channels", type: .channel)
                channelsRow(sections.channels)
            }

            if !sections.playlists.isEmpty {
                sectionHeader("Playlists", type: .playlist)
                ForEach(sections.playlists.prefix(3), id: \.playlistId) { playlist in
                    PlaylistRowView(playlist: playlist, showsChannel: true)
                }
            }

            ForEach(Array(sections.shelves.enumerated()), id: \.offset) { _, shelf in
                SearchVideoShelf(shelf: shelf) { open($0) }
            }

            if sections.videos.count > leadingVideoCount {
                sectionHeader("More videos", type: nil)
                ForEach(sections.videos.dropFirst(leadingVideoCount), id: \.videoId) { video in
                    videoRow(video)
                }
            }
        }
    }

    /// A section's title; with a kind, it's a button to that kind's filter, as in Trop
    @ViewBuilder
    private func sectionHeader(_ title: String, type: YouTubeSearchFilter?) -> some View {
        let label = HStack(spacing: 4) {
            Text(title)
                .font(.topiSection)
            if type != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.top, 8)
        .accessibilityAddTraits(.isHeader)

        if let type {
            Button {
                show(type)
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows only \(type.title.lowercased())")
        } else {
            label
        }
    }

    private func rows(_ entries: [YouTubeSearchModel.Entry]) -> some View {
        ForEach(entries) { entry in
            row(for: entry.item)
        }
    }

    /// Reaching the bottom loads the next page, again each time one lands while it's still in view
    @ViewBuilder
    private var loadMoreFooter: some View {
        if model.isLoadingMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        Color.clear
            .frame(height: 1)
            .task(id: model.entries.count) {
                await model.loadMore(using: session)
            }
    }

    private func videoRow(_ video: YouTubeVideo) -> some View {
        // On an iPad, thumbnail beside the title, as on YouTube's own wide search
        VideoRowView(video: video, style: sizeClass == .regular ? .compact : .feed) { open(video) }
    }

    /// Shorts in a sideways row; a tile opens the pager over all of them
    private func shortsRow(_ shorts: [YouTubeVideo]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 8) {
                ForEach(Array(shorts.enumerated()), id: \.element.videoId) { index, video in
                    NavigationLink(value: ShortsRoute(videos: shorts, startIndex: index)) {
                        ShortsTile(video: video, showsTitle: true)
                            .frame(width: 150)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }

    private func channelsRow(_ channels: [YouTubeChannel]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 16) {
                ForEach(channels, id: \.self) { channel in
                    SearchChannelTile(channel: channel)
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
    }

    /// The Shorts filter as a two-column grid; a tile opens the pager over
    /// every Short found so far.
    private var shortsGrid: some View {
        let shorts = model.visibleShorts
        return LazyVGrid(columns: TopiLayout.tileColumns(compact: 2, minimum: 170, spacing: 8, sizeClass: sizeClass), spacing: 8) {
            ForEach(Array(shorts.enumerated()), id: \.offset) { index, video in
                NavigationLink(value: ShortsRoute(videos: shorts, startIndex: index)) {
                    ShortsTile(video: video, showsTitle: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
    }

    @ViewBuilder
    private func row(for item: YouTubeSearchItem) -> some View {
        switch item {
        case .video(let video):
            videoRow(video)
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
