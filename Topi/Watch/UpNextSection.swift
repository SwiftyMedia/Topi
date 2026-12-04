//
//  UpNextSection.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The queue on the watch page, above the related videos: what "Play next"
/// and "Add to queue" lined up, in play order.
struct UpNextSection: View {
    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        Section {
            ForEach(playerManager.queue, id: \.videoId) { video in
                QueueRow(video: video) {
                    playerManager.playFromQueue(video)
                } onRemove: {
                    withAnimation { playerManager.removeFromQueue(video.videoId) }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 4))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .swipeActions {
                    Button(role: .destructive) {
                        playerManager.removeFromQueue(video.videoId)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            }
        } header: {
            HStack {
                Text("Up next")
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                Text("\(playerManager.queue.count)")
                    .font(.subheadline)
                    .foregroundStyle(TopiTheme.textSecondary)
                Spacer()
                Button("Clear") {
                    withAnimation { playerManager.clearQueue() }
                }
                .font(.subheadline)
                .foregroundStyle(TopiTheme.link)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .textCase(nil)
        }
    }
}

private struct QueueRow: View {
    let video: YouTubeVideo
    let onPlay: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    YouTubeVideoThumbnail(
                        url: video.thumbnailURL.flatMap(URL.init(string:)),
                        placeholder: "play.rectangle"
                    )
                    .frame(width: 120, height: 68)
                    .overlay(alignment: .bottom) {
                        WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title.isEmpty ? "Untitled video" : video.title)
                            .font(.subheadline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let channel = video.channelTitle {
                            Text(channel)
                                .font(.caption)
                                .foregroundStyle(TopiTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove from queue")
        }
    }
}
