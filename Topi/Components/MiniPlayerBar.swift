//
//  MiniPlayerBar.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube-style floating mini player: a rounded card with the video,
/// title/channel, play-pause and close — rendered in liquid glass.
struct MiniPlayerBar: View {
    let onExpand: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        if let video = playerManager.currentVideo {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                Button(action: onExpand) {
                    HStack(spacing: 10) {
                        YouTubeVideoThumbnail(url: thumbnailURL(for: video), placeholder: "play.rectangle")
                            .frame(width: 96, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(video.title.isEmpty ? "Untitled video" : video.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if let channel = video.channelTitle, !channel.isEmpty {
                                Text(channel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if playerManager.isLoadingStream || isBufferingOrLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 28, height: 28)
                } else {
                    Button {
                        playerManager.togglePlayPause()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    playerManager.dismissPlayer()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 2)

                progressBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 16))
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    /// Thin progress strip along the bottom of the card. `positionSeconds`
    /// ticks every 250ms via the controller's event timer, so this stays
    /// live even while the full player is collapsed.
    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.15))
                Rectangle()
                    .fill(TopiTheme.link)
                    .frame(width: geo.size.width * progressFraction)
            }
        }
        .frame(height: 2)
    }

    private var progressFraction: Double {
        let player = playerManager.player
        guard player.durationSeconds > 0 else { return 0 }
        return min(max(player.positionSeconds / player.durationSeconds, 0), 1)
    }

    private var isPlaying: Bool {
        if case .playing = playerManager.player.state { return true }
        return false
    }

    private var isBufferingOrLoading: Bool {
        switch playerManager.player.state {
        case .loading, .buffering:
            return true
        default:
            return false
        }
    }

    private func thumbnailURL(for video: YouTubeVideo) -> URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }
}
