//
//  VideoRowView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube-style feed card: edge-to-edge 16:9 thumbnail with a duration
/// badge, then channel avatar, title, meta line and a ⋮ menu.
struct VideoRowView: View {
    let video: YouTubeVideo
    /// Off on the channel's own page, where avatar and name would repeat.
    var showsChannel = true
    let onSelect: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(AppRouter.self) private var router
    @State private var showPlaylistPicker = false

    var body: some View {
        if session.isNotInterested(video.videoId) {
            RemovedVideoRow(videoId: video.videoId)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onSelect) {
                thumbnail
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottom) {
                        if !video.isLive {
                            WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .bottomTrailing) {
                        if let badge = durationBadgeText {
                            Text(badge)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(video.isLive ? TopiTheme.liveRed : TopiTheme.badge, in: RoundedRectangle(cornerRadius: 4))
                                .padding(8)
                        }
                    }
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 12) {
                if showsChannel {
                    Button {
                        guard let channelId = video.channelId else { return }
                        router.openChannel(
                            ChannelRoute(
                                channelId: channelId,
                                title: video.channelTitle,
                                avatarURL: video.channelAvatarURL
                            ),
                            player: playerManager
                        )
                    } label: {
                        channelAvatar
                            .frame(width: TopiTheme.feedAvatar, height: TopiTheme.feedAvatar)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(video.channelId == nil)
                }

                Button(action: onSelect) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title.isEmpty ? "Untitled video" : video.title)
                            .font(.system(size: 15))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let subtitle = metadataLine {
                            Text(subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(TopiTheme.textSecondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Menu {
                    menuActions
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More actions")
            }
            .padding(.top, 12)
            .padding(.leading, TopiTheme.pagePadding)
            .padding(.trailing, 4)
        }
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .contextMenu {
            menuActions
        }
        .sheet(isPresented: $showPlaylistPicker) {
            PlaylistPickerSheet(video: video)
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        YouTubeVideoThumbnail(url: thumbnailURL, placeholder: "play.rectangle")
    }

    @ViewBuilder
    private var menuActions: some View {
        Button {
            onSelect()
        } label: {
            Label("Play", systemImage: "play.fill")
        }

        Button {
            confirmQueued(playerManager.playNext(video), message: "Video will play next")
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }

        Button {
            confirmQueued(playerManager.addToQueue(video), message: "Added to queue")
        } label: {
            Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
        }

        Divider()

        Button {
            saveToWatchLater()
        } label: {
            Label("Save to Watch Later", systemImage: "clock")
        }

        Button {
            showPlaylistPicker = true
        } label: {
            Label("Save to Playlist", systemImage: "text.badge.plus")
        }

        Divider()

        Button {
            Task { await session.toggleLike(for: video) }
        } label: {
            let liked = session.isLiked(video.videoId)
            Label(
                liked ? "Remove Like" : "Like Video",
                systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup"
            )
        }

        if let shareURL {
            ShareLink(item: shareURL) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }

        if video.notInterested != nil {
            Divider()

            Button {
                Task { await session.markNotInterested(video) }
            } label: {
                Label("Not Interested", systemImage: "eye.slash")
            }
        }
    }

    private func confirmQueued(_ result: TopiPlayerManager.QueueResult, message: String) {
        switch result {
        case .queued:
            ToastCenter.shared.show(message, systemImage: "text.line.first.and.arrowtriangle.forward")
        case .alreadyPlaying:
            ToastCenter.shared.show("This video is already playing")
        case .playing:
            break
        }
    }

    private func saveToWatchLater() {
        guard session.isSignedIn else {
            session.requestSignIn()
            return
        }
        Task {
            do {
                try await session.addVideoToPlaylist(video, playlistId: YouTubeFeeds.watchLaterPlaylistId)
                ToastCenter.shared.show("Saved to Watch later", systemImage: "clock")
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show("Couldn’t save to Watch later", systemImage: "exclamationmark.circle")
            }
        }
    }

    private var shareURL: URL? {
        URL(string: "https://www.youtube.com/watch?v=\(video.videoId)")
    }

    private var thumbnailURL: URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }

    private var durationBadgeText: String? {
        if video.isLive { return "LIVE" }
        guard let seconds = video.durationSeconds, seconds > 0 else { return nil }
        return DurationFormat.playbackTime(TimeInterval(seconds))
    }

    private var metadataLine: String? {
        let parts = [
            showsChannel ? video.channelTitle : nil,
            video.shortViewCountText ?? video.viewCountText,
            video.publishedTimeText
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private var channelAvatar: some View {
        if let avatarURL = video.channelAvatarURL, let url = URL(string: avatarURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    fallbackAvatar
                }
            }
        } else {
            fallbackAvatar
        }
    }

    private var fallbackAvatar: some View {
        Circle()
            .fill(TopiTheme.chip)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.caption)
                    .foregroundStyle(TopiTheme.textSecondary)
            }
    }
}

/// Stands in for a video marked "Not interested", like YouTube's
/// "Video removed" notice.
private struct RemovedVideoRow: View {
    let videoId: String

    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        HStack {
            Label("Video removed", systemImage: "eye.slash")
                .foregroundStyle(TopiTheme.textSecondary)
            Spacer()
            if session.notInterestedVideos[videoId]?.undoToken != nil {
                Button("Undo") {
                    Task { await session.undoNotInterested(videoId) }
                }
                .fontWeight(.semibold)
                .foregroundStyle(TopiTheme.link)
                .buttonStyle(.plain)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 16)
        .background(TopiTheme.chip, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 8)
    }
}

/// YouTube's red bar under a thumbnail showing how much was watched.
struct WatchProgressBar: View {
    let videoId: String
    let durationSeconds: Int?

    @State private var store = PlaybackProgressStore.shared

    var body: some View {
        if let fraction = store.watchedFraction(for: videoId, durationSeconds: durationSeconds),
           fraction > 0.01 {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.35))
                    Rectangle()
                        .fill(TopiTheme.liveRed)
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 3)
            .accessibilityLabel("Watched \(Int((fraction * 100).rounded())) percent")
        }
    }
}
