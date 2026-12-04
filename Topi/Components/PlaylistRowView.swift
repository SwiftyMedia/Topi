//
//  PlaylistRowView.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// A playlist row that opens the playlist: stacked-card thumbnail with the
/// video count, then title, channel and count.
struct PlaylistRowView: View {
    let playlist: YouTubePlaylist
    /// Shows who made the playlist (off on that channel's own page).
    var showsChannel = false

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        NavigationLink(value: PlaylistRoute(playlistId: playlist.playlistId, title: playlist.title)) {
            HStack(alignment: .top, spacing: 12) {
                thumbnail
                    .frame(width: TopiTheme.rowThumbWidth)

                VStack(alignment: .leading, spacing: 4) {
                    Text(playlist.title.isEmpty ? "Untitled playlist" : playlist.title)
                        .font(.system(size: 15))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if showsChannel, let channel = playlist.channelTitle, !channel.isEmpty {
                        Text(channel)
                            .font(.system(size: 12))
                            .foregroundStyle(TopiTheme.textSecondary)
                            .lineLimit(1)
                    }
                    if let count = playlist.videoCountText {
                        Text(count)
                            .font(.system(size: 12))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Play All", systemImage: "play.fill") { play(shuffled: false) }
            Button("Shuffle", systemImage: "shuffle") { play(shuffled: true) }
        }
    }

    private func play(shuffled: Bool) {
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

    /// A 16:9 thumbnail with a second card peeking out above it, the way
    /// YouTube marks a playlist.
    private var thumbnail: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: playlist.thumbnailURL.flatMap(URL.init(string:))) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        TopiTheme.chip
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                if let count = playlist.videoCountText, count.rangeOfCharacter(from: .decimalDigits) != nil {
                    Label(count, systemImage: "list.bullet")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(TopiTheme.badge, in: RoundedRectangle(cornerRadius: 4))
                        .padding(6)
                }
            }
            .padding(.top, 4)
            .background(alignment: .top) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(TopiTheme.textSecondary.opacity(0.35))
                    .frame(height: 8)
                    .padding(.horizontal, 8)
            }
    }
}
