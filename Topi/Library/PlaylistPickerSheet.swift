//
//  PlaylistPickerSheet.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// "Save to playlist" sheet: Watch Later, the user's playlists, and
/// playlist creation. Also offers the local Saved list for signed-out use.
struct PlaylistPickerSheet: View {
    let video: YouTubeVideo

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var playlists: [YouTubePlaylist] = []
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var addedPlaylistIds: Set<String> = []
    /// Playlists (normalized ids) confirmed to already contain this video.
    @State private var memberPlaylistIds: Set<String> = []
    @State private var isCheckingMembership = false
    @State private var isAdding = false
    @State private var showCreateAlert = false
    @State private var newPlaylistTitle = ""
    @State private var actionError: String?

    private let watchLaterId = YouTubeFeeds.watchLaterPlaylistId

    var body: some View {
        NavigationStack {
            List {
                Section {
                    playlistRow(
                        title: "Watch Later",
                        playlistId: watchLaterId,
                        thumbnailURL: nil,
                        requiresSignIn: true
                    )
                }

                if session.isSignedIn {
                    Section("Your Playlists") {
                        if isLoading && playlists.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                        } else if let loadError, playlists.isEmpty {
                            Text(loadError)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else if playlists.isEmpty {
                            Text("No playlists yet")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(playlists, id: \.playlistId) { playlist in
                                playlistRow(
                                    title: playlist.title,
                                    playlistId: playlist.playlistId,
                                    thumbnailURL: playlist.thumbnailURL,
                                    subtitle: playlist.videoCountText,
                                    requiresSignIn: true
                                )
                            }
                        }

                        Button {
                            newPlaylistTitle = ""
                            showCreateAlert = true
                        } label: {
                            Label("Create New Playlist", systemImage: "plus.circle")
                        }
                    }
                }

                Section {
                    Button {
                        let wasSaved = session.isSaved(video.videoId)
                        session.toggleSave(for: video)
                        if !wasSaved {
                            addedPlaylistIds.insert("__local__")
                        }
                    } label: {
                        HStack {
                            Label("Saved Locally", systemImage: "bookmark")
                            Spacer()
                            if session.isSaved(video.videoId) || addedPlaylistIds.contains("__local__") {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(TopiTheme.link)
                            }
                        }
                    }
                } footer: {
                    if !session.isSignedIn {
                        Text("Sign in to add videos to YouTube playlists.")
                    }
                }
            }
            .navigationTitle("Save Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                guard session.isSignedIn else { return }
                await loadPlaylists()
                await loadMembership()
            }
            .alert("New Playlist", isPresented: $showCreateAlert) {
                TextField("Title", text: $newPlaylistTitle)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    Task { await createAndAdd() }
                }
                .disabled(newPlaylistTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .alert("Couldn't save", isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(actionError ?? "")
            }
        }
    }

    private func playlistRow(
        title: String,
        playlistId: String,
        thumbnailURL: String?,
        subtitle: String? = nil,
        requiresSignIn: Bool
    ) -> some View {
        Button {
            Task { await toggleMembership(in: playlistId) }
        } label: {
            HStack(spacing: 12) {
                playlistThumbnail(thumbnailURL)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if isCheckingMembership {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Checking playlists…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if isMember(playlistId) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(TopiTheme.link)
                } else if isAdding {
                    ProgressView()
                }
            }
        }
        .disabled(isAdding || (requiresSignIn && !session.isSignedIn))
    }

    static func normalized(_ playlistId: String) -> String {
        playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
    }

    @ViewBuilder
    private func playlistThumbnail(_ thumbnailURL: String?) -> some View {
        if let thumbnailURL, let url = URL(string: thumbnailURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    thumbnailPlaceholder
                }
            }
        } else {
            thumbnailPlaceholder
        }
    }

    private var thumbnailPlaceholder: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(.quaternary)
            .overlay {
                Image(systemName: "play.rectangle")
                    .foregroundStyle(.secondary)
            }
    }

    private func loadPlaylists() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            playlists = try await session.userPlaylists()
                .filter {
                    let id = Self.normalized($0.playlistId)
                    return id != watchLaterId && !id.hasPrefix("VLLM") && id != "WL"
                }
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            loadError = "Playlists couldn’t be loaded."
            TopiLog.library.error("Playlist list failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Checks every listed playlist (plus Watch Later) for this video in
    /// parallel. Each check pages the playlist's contents, so this is the
    /// expensive part of opening the sheet — results are cached per session.
    private func loadMembership() async {
        isCheckingMembership = true
        defer { isCheckingMembership = false }
        var ids = playlists.map(\.playlistId)
        ids.append(watchLaterId)
        await withTaskGroup(of: (String, Bool).self) { group in
            for id in ids {
                group.addTask {
                    let contains = await session.playlistContainsVideo(
                        video.videoId,
                        playlistId: id
                    )
                    return (id, contains)
                }
            }
            for await (id, contains) in group where contains {
                memberPlaylistIds.insert(Self.normalized(id))
            }
        }
    }

    private func isMember(_ playlistId: String) -> Bool {
        addedPlaylistIds.contains(playlistId)
            || memberPlaylistIds.contains(Self.normalized(playlistId))
    }

    /// Tap toggles membership, like YouTube's save dialog: checked rows
    /// remove the video, unchecked rows add it.
    private func toggleMembership(in playlistId: String) async {
        guard !isAdding else { return }
        isAdding = true
        defer { isAdding = false }
        let normalized = Self.normalized(playlistId)
        do {
            if isMember(playlistId) {
                try await session.removeVideoFromPlaylist(video, playlistId: playlistId)
                addedPlaylistIds.remove(playlistId)
                addedPlaylistIds.remove(normalized)
                memberPlaylistIds.remove(normalized)
            } else {
                try await session.addVideoToPlaylist(video, playlistId: playlistId)
                addedPlaylistIds.insert(playlistId)
                memberPlaylistIds.insert(normalized)
            }
        } catch {
            if error is CancellationError { return }
            actionError = error.localizedDescription
            TopiLog.library.error("Playlist toggle failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func createAndAdd() async {
        let title = newPlaylistTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        isAdding = true
        defer { isAdding = false }
        do {
            guard let playlistId = try await session.createPlaylist(title: title) else {
                actionError = "Playlist was created but its id couldn’t be read."
                return
            }
            try await session.addVideoToPlaylist(video, playlistId: playlistId)
            addedPlaylistIds.insert(playlistId)
            memberPlaylistIds.insert(Self.normalized(playlistId))
            await loadPlaylists()
            await loadMembership()
        } catch {
            if error is CancellationError { return }
            actionError = error.localizedDescription
            TopiLog.library.error("Playlist create failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
