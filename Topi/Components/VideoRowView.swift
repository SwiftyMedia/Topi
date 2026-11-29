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
    let onSelect: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    @State private var showPlaylistPicker = false
    @State private var showChannelSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onSelect) {
                thumbnail
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(maxWidth: .infinity)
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
                Button {
                    if video.channelId != nil { showChannelSheet = true }
                } label: {
                    channelAvatar
                        .frame(width: TopiTheme.feedAvatar, height: TopiTheme.feedAvatar)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(video.channelId == nil)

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
        .sheet(isPresented: $showChannelSheet) {
            if let channelId = video.channelId {
                ChannelView(
                    channelId: channelId,
                    title: video.channelTitle,
                    avatarURL: video.channelAvatarURL
                )
            }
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

        Divider()

        Button {
            showPlaylistPicker = true
        } label: {
            Label("Save to Playlist", systemImage: "text.badge.plus")
        }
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
            video.channelTitle,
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
