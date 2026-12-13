//
//  PlaylistViews.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// The user's playlists (from `FEplaylist_aggregation`), YouTube's
/// "Playlists" page, as a grid of cards. Tapping one opens its videos.
struct PlaylistsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var playlists: [YouTubePlaylist] = []
    @State private var isLoading = false
    @State private var loadError: String?

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var columns: [GridItem] {
        TopiLayout.tileColumns(compact: 2, minimum: 200, spacing: 14, sizeClass: sizeClass)
    }

    var body: some View {
        Group {
            if !session.isSignedIn {
                TopiMessageView(
                    title: "Sign in for Playlists",
                    systemImage: "music.note.list",
                    message: "Sign in with your YouTube account to see your playlists.",
                    actionTitle: "Sign In"
                ) {
                    session.requestSignIn()
                }
            } else if isLoading && playlists.isEmpty {
                TopiLoadingView()
            } else if let loadError, playlists.isEmpty {
                TopiMessageView(
                    title: "Couldn’t load playlists",
                    systemImage: "wifi.exclamationmark",
                    message: loadError,
                    actionTitle: "Try Again"
                ) {
                    Task { await load() }
                }
            } else if playlists.isEmpty {
                TopiMessageView(
                    title: "No playlists",
                    systemImage: "music.note.list",
                    message: "Playlists you create on YouTube will appear here."
                )
            } else {
                grid
            }
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: session.state) {
            guard session.isSignedIn else {
                playlists = []
                return
            }
            await load()
        }
        .onChange(of: session.playlistsVersion) {
            Task { await load() }
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(playlists.count == 1 ? "1 playlist" : "\(playlists.count) playlists")
                    .font(.topiMeta)
                    .foregroundStyle(TopiTheme.textSecondary)

                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(playlists, id: \.playlistId) { playlist in
                        NavigationLink(value: PlaylistRoute(
                            playlistId: playlist.playlistId,
                            title: playlist.title
                        )) {
                            PlaylistCard(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Play All", systemImage: "play.fill") { play(playlist, shuffled: false) }
                            Button("Shuffle", systemImage: "shuffle") { play(playlist, shuffled: true) }
                        }
                    }
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await load()
        }
    }

    private func play(_ playlist: YouTubePlaylist, shuffled: Bool) {
        Task {
            let started = await playerManager.playPlaylist(
                id: playlist.playlistId,
                title: playlist.title,
                shuffled: shuffled
            )
            if !started {
                ToastCenter.shared.show("This playlist couldn’t be played")
            }
        }
    }

    private func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            playlists = try await session.userPlaylists()
                .filter {
                    let id = $0.playlistId.hasPrefix("VL")
                        ? String($0.playlistId.dropFirst(2))
                        : $0.playlistId
                    return id != YouTubeFeeds.watchLaterPlaylistId
                        && !id.hasPrefix("VLLM")
                        && id != "WL"
                }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            loadError = "Playlists couldn’t be loaded."
            TopiLog.library.error("Playlists load failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// One playlist in the grid: a stacked 16:9 cover with the video count on
/// it, then the title.
private struct PlaylistCard: View {
    let playlist: YouTubePlaylist

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    RemoteImage(
                        url: playlist.thumbnailURL.flatMap(URL.init(string:)),
                        placeholderSymbol: "music.note.list"
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .topiPointerLift(cornerRadius: 12)
                .overlay(alignment: .bottomTrailing) {
                    if let count = countNumber {
                        Label(count, systemImage: "list.bullet")
                            .font(.topiBadge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(TopiTheme.badge, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(6)
                    }
                }
                .padding(.top, 6)
                .background(alignment: .top) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(TopiTheme.textSecondary.opacity(0.35))
                        .frame(height: 12)
                        .padding(.horizontal, 10)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title.isEmpty ? "Untitled playlist" : playlist.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let count = playlist.videoCountText, !count.isEmpty {
                    Text(count)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
    }

    /// "12" from "12 videos"; nil when there's no number in it.
    private var countNumber: String? {
        let digits = playlist.videoCountText?.split(separator: " ").first.map(String.init)
        guard let digits, digits.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }
        return digits
    }
}

/// Videos inside one playlist — also used for Watch Later (`WL`).
struct PlaylistVideosView: View {
    let playlistId: String
    let title: String

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(\.dismiss) private var dismiss
    @State private var model = PlaylistModel()
    @State private var textEdit: PlaylistTextEdit?
    @State private var editedText = ""
    @State private var isEditingVideos = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDownload = false
    @State private var isGatheringDownloads = false

    var body: some View {
        Group {
            if session.isSignedIn, !model.videos.isEmpty {
                PlaylistPage(
                    title: displayTitle,
                    systemImage: systemImage,
                    videos: model.videos,
                    totalCount: model.totalCount,
                    hasMore: model.continuation != nil,
                    isLoadingMore: model.isLoadingMore,
                    onPlay: play(from:shuffled:),
                    onReachEnd: { Task { await model.loadMore(using: session) } },
                    onRefresh: { await model.load(playlistId: playlistId, using: session, refresh: true) }
                )
            } else {
                emptyState
                    .background(TopiTheme.background.ignoresSafeArea())
                    .navigationTitle(displayTitle)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.isSignedIn, model.hasLoaded {
                ToolbarItem(placement: .topBarTrailing) { actions }
            }
            if session.isSignedIn, !model.videos.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isConfirmingDownload = true
                    } label: {
                        Label("Download All", systemImage: "arrow.down.circle")
                    }
                    .disabled(isGatheringDownloads)
                }
            }
        }
        .confirmationDialog(downloadQuestion, isPresented: $isConfirmingDownload, titleVisibility: .visible) {
            Button("Download Videos") { downloadAll(audioOnly: false) }
            Button("Download Audio Only") { downloadAll(audioOnly: true) }
        } message: {
            Text("Videos download at the quality set for this connection in Settings > Downloads, in the playlist’s order.")
        }
        .alert(textEdit?.title ?? "", isPresented: Binding(
            get: { textEdit != nil },
            set: { if !$0 { textEdit = nil } }
        )) {
            TextField(textEdit?.placeholder ?? "", text: $editedText)
            Button("Save") { saveTextEdit() }
                .disabled(textEdit == .name && editedText.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete “\(displayTitle)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) { deletePlaylist() }
        } message: {
            Text("This can’t be undone.")
        }
        .sheet(isPresented: $isEditingVideos) {
            PlaylistVideosEditor(model: model)
        }
        .task(id: session.state) {
            guard session.isSignedIn else { return }
            await model.load(playlistId: playlistId, using: session)
        }
    }

    /// Your own playlist's edit menu, or Save on someone else's
    @ViewBuilder
    private var actions: some View {
        let isLikedVideos = Self.isPlaylist(playlistId, YouTubeFeeds.likedVideosPlaylistId)
        let isWatchLater = Self.isPlaylist(playlistId, YouTubeFeeds.watchLaterPlaylistId)
        if model.access.isEditable, !isLikedVideos {
            Menu {
                if !isWatchLater {
                    Button("Rename", systemImage: "pencil") { beginTextEdit(.name) }
                    Button("Edit Description", systemImage: "text.alignleft") { beginTextEdit(.description) }
                    Picker(selection: Binding(
                        get: { model.access.privacy },
                        set: { privacy in
                            guard let privacy else { return }
                            Task { await report(model.setPrivacy(privacy, using: session), failure: "Privacy couldn’t be changed") }
                        }
                    )) {
                        ForEach(YouTubePlaylistPrivacy.allCases, id: \.self) { privacy in
                            Label(privacy.title, systemImage: Self.icon(for: privacy)).tag(Optional(privacy))
                        }
                    } label: {
                        Label("Privacy", systemImage: "lock")
                        Text(model.access.privacy?.title ?? "")
                    }
                    .pickerStyle(.menu)
                }
                Button("Edit Videos", systemImage: "arrow.up.arrow.down") { isEditingVideos = true }
                if !isWatchLater {
                    Divider()
                    Button("Delete Playlist", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
            } label: {
                Label("Edit Playlist", systemImage: "ellipsis")
            }
        } else if let isSaved = model.access.isSaved {
            Button {
                Task {
                    await report(
                        model.setSaved(!isSaved, using: session),
                        failure: isSaved ? "Couldn’t remove from your library" : "Couldn’t save to your library"
                    )
                }
            } label: {
                Label(isSaved ? "Remove from Library" : "Save to Library", systemImage: isSaved ? "text.badge.checkmark" : "text.badge.plus")
            }
            .contentTransition(.symbolEffect(.replace))
        }
    }

    private static func isPlaylist(_ id: String, _ system: String) -> Bool {
        id == system || id == "VL" + system
    }

    private static func icon(for privacy: YouTubePlaylistPrivacy) -> String {
        switch privacy {
        case .public: "globe"
        case .unlisted: "link"
        case .private: "lock"
        }
    }

    private func beginTextEdit(_ edit: PlaylistTextEdit) {
        editedText = edit == .name ? displayTitle : model.access.description ?? ""
        textEdit = edit
    }

    private func saveTextEdit() {
        guard let edit = textEdit else { return }
        let text = editedText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            switch edit {
            case .name:
                await report(model.rename(to: text, using: session), failure: "The playlist couldn’t be renamed")
            case .description:
                await report(model.setDescription(text, using: session), failure: "The description couldn’t be saved")
            }
        }
    }

    private func deletePlaylist() {
        Task {
            if await model.delete(using: session) {
                ToastCenter.shared.show("Playlist deleted", systemImage: "trash")
                dismiss()
            } else {
                ToastCenter.shared.show("The playlist couldn’t be deleted")
            }
        }
    }

    private func report(_ succeeded: Bool, failure: String) {
        if !succeeded { ToastCenter.shared.show(failure) }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !session.isSignedIn {
            TopiMessageView(
                title: "Sign in required",
                systemImage: "person.crop.circle",
                message: "Sign in with your YouTube account to view this playlist.",
                actionTitle: "Sign In"
            ) {
                session.requestSignIn()
            }
        } else if let error = model.errorMessage, !model.isLoading {
            TopiMessageView(
                title: "Couldn’t load playlist",
                systemImage: "wifi.exclamationmark",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await model.load(playlistId: playlistId, using: session) }
            }
        } else if model.hasLoaded, !model.isLoading {
            TopiMessageView(
                title: "Empty playlist",
                systemImage: systemImage,
                message: "Videos added to this playlist will appear here."
            )
        } else {
            TopiLoadingView()
        }
    }

    /// A new name or a mix's own title, else the route's
    private var displayTitle: String {
        model.title ?? title
    }

    private var systemImage: String {
        switch playlistId {
        case YouTubeFeeds.watchLaterPlaylistId, "VL" + YouTubeFeeds.watchLaterPlaylistId: "clock"
        case YouTubeFeeds.likedVideosPlaylistId, "VL" + YouTubeFeeds.likedVideosPlaylistId: "hand.thumbsup"
        case _ where YouTubeFeeds.isMix(playlistId): "infinity"
        default: "list.bullet"
        }
    }

    private var downloadQuestion: String {
        let count = max(model.totalCount ?? 0, model.videos.count)
        return count == 1 ? "Download 1 video?" : "Download \(count) videos?"
    }

    /// Loads the rest of the playlist, then queues every video in order
    private func downloadAll(audioOnly: Bool) {
        isGatheringDownloads = true
        Task {
            defer { isGatheringDownloads = false }
            if model.continuation != nil {
                ToastCenter.shared.show("Getting the playlist’s videos…", systemImage: "list.bullet")
            }
            // Pages until the end, or until a page fails
            while let token = model.continuation, model.videos.count < 5000, !Task.isCancelled {
                while model.isLoadingMore {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                await model.loadMore(using: session)
                if model.continuation == token { break }
            }
            TopiDownloads.shared.download(model.videos, audioOnly: audioOnly, title: displayTitle)
        }
    }

    /// Plays the playlist from a video, and on through the rest of it.
    private func play(from index: Int, shuffled: Bool = false) {
        playerManager.playPlaylist(
            id: playlistId,
            title: displayTitle,
            videos: model.videos,
            startAt: index,
            continuation: model.continuation,
            shuffled: shuffled,
            isMix: model.isMix
        )
    }
}

@MainActor
@Observable
final class PlaylistModel {
    private(set) var videos: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?
    /// True once a load has finished, so an empty playlist can say so.
    private(set) var hasLoaded = false
    /// The playlist's size as YouTube states it ("923 videos").
    private(set) var totalCount: Int?

    /// The next page, handed to the player so playback can go past it.
    private(set) var continuation: String?
    private var loadedPlaylistId: String?
    /// A mix, which the player keeps extending once it plays
    private(set) var isMix = false
    /// A mix's own title or a new name, over the route's
    private(set) var title: String?
    /// Whether the viewer can edit it, or save it to their library
    private(set) var access = YouTubePlaylistAccess()
    /// Each loaded video's entry id, which reordering and removing name
    private(set) var setVideoIds: [String: String] = [:]
    private var playlistId: String?

    func load(playlistId: String, using session: YouTubeAccountSession, refresh: Bool = false) async {
        // A refresh keeps the current list on screen until the new one arrives.
        if refresh {
            loadedPlaylistId = nil
        }
        guard loadedPlaylistId != playlistId || videos.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            var id = playlistId
            if id.hasPrefix("VL") { id = String(id.dropFirst(2)) }
            if YouTubeFeeds.isMix(id) {
                try await loadMix(id: id, using: session)
                loadedPlaylistId = playlistId
                return
            }
            let json = try await session.client.browse(
                browseId: YouTubeFeeds.playlistBrowseId(id),
                client: .web
            )
            if Task.isCancelled { return }
            videos = YouTubeFeedParser.videos(in: json).filter { !$0.isShort }
            continuation = YouTubeFeedParser.continuation(in: json)
            totalCount = YouTubeFeedParser.playlistVideoCount(in: json)
            access = YouTubeFeedParser.playlistAccess(in: json)
            setVideoIds = YouTubeFeedParser.setVideoIds(in: json)
            self.playlistId = id
            loadedPlaylistId = playlistId
            hasLoaded = true
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "The playlist couldn’t be loaded."
            TopiLog.library.error("Playlist load failed for \(playlistId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// A mix's first videos, from the watch page's panel since `browse` won't list it
    private func loadMix(id: String, using session: YouTubeAccountSession) async throws {
        let json = try await session.client.next(playlistId: id, client: .web)
        if Task.isCancelled { return }
        let panel = YouTubePlaylistPanelParser.panel(in: json)
        videos = panel?.videos.filter { !$0.isShort } ?? []
        title = panel?.title
        isMix = panel?.isInfinite ?? false
        continuation = nil
        totalCount = nil
        hasLoaded = true
    }

    // MARK: Editing

    func rename(to name: String, using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId, !name.isEmpty else { return false }
        let before = title
        title = name
        return await apply([.renamePlaylist(name: name)], to: id, using: session) { self.title = before }
    }

    func setDescription(_ text: String, using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId else { return false }
        let before = access.description
        access.description = text.isEmpty ? nil : text
        return await apply([.setDescription(text)], to: id, using: session) { self.access.description = before }
    }

    func setPrivacy(_ privacy: YouTubePlaylistPrivacy, using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId, privacy != access.privacy else { return true }
        let before = access.privacy
        access.privacy = privacy
        return await apply([.setPrivacy(privacy)], to: id, using: session) { self.access.privacy = before }
    }

    /// Moves videos as the editor's list did; YouTube places each after the one now above it
    func move(fromOffsets source: IndexSet, toOffset destination: Int, using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId, let first = source.first, source.count == 1 else { return false }
        let before = videos
        videos.move(fromOffsets: source, toOffset: destination)
        let moved = before[first]
        guard let index = videos.firstIndex(where: { $0.videoId == moved.videoId }),
              let setVideoId = setVideoIds[moved.videoId] else {
            videos = before
            return false
        }
        let predecessor = index > 0 ? setVideoIds[videos[index - 1].videoId] : nil
        let action = PlaylistEditAction.moveVideoAfter(setVideoId: setVideoId, predecessorSetVideoId: predecessor)
        return await apply([action], to: id, using: session) { self.videos = before }
    }

    func remove(atOffsets offsets: IndexSet, using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId else { return false }
        let before = videos
        let entries = offsets.compactMap { setVideoIds[videos[$0].videoId] }
        guard entries.count == offsets.count else { return false }
        videos.remove(atOffsets: offsets)
        totalCount = totalCount.map { max($0 - offsets.count, 0) }
        return await apply(entries.map { .removeVideo(setVideoId: $0) }, to: id, using: session) {
            self.videos = before
            self.totalCount = self.totalCount.map { $0 + offsets.count }
        }
    }

    func delete(using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId else { return false }
        do {
            try await session.deletePlaylist(id)
            return true
        } catch {
            TopiLog.library.error("Playlist delete failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func setSaved(_ saved: Bool, using session: YouTubeAccountSession) async -> Bool {
        guard let id = playlistId else { return false }
        let before = access.isSaved
        access.isSaved = saved
        do {
            try await session.setPlaylistSaved(saved, playlistId: id)
            return true
        } catch {
            access.isSaved = before
            TopiLog.library.error("Playlist save failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Sends an edit already shown on screen; undoes it there if YouTube refuses
    private func apply(
        _ actions: [PlaylistEditAction],
        to id: String,
        using session: YouTubeAccountSession,
        undo: () -> Void
    ) async -> Bool {
        do {
            try await session.editPlaylist(id, actions: actions)
            return true
        } catch {
            undo()
            TopiLog.library.error("Playlist edit failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func loadMore(using session: YouTubeAccountSession) async {
        guard let token = continuation, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let json = try await session.client.browse(continuation: token, client: .web)
            if Task.isCancelled { return }
            let newVideos = YouTubeFeedParser.videos(in: json).filter { !$0.isShort }
            let existing = Set(videos.map(\.videoId))
            videos.append(contentsOf: newVideos.filter { !existing.contains($0.videoId) })
            setVideoIds.merge(YouTubeFeedParser.setVideoIds(in: json)) { current, _ in current }
            let next = YouTubeFeedParser.continuation(in: json)
            continuation = (next != token) ? next : nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            TopiLog.library.error("Playlist continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
