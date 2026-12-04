//
//  PlaylistPanelSection.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The playlist being played, on the watch page: its title, where playback
/// is in it and what's next; expanded, the videos from the current one on.
struct PlaylistPanelSection: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var isExpanded = false
    @State private var showsEarlier = false

    var body: some View {
        if let playlist = playerManager.playlist {
            Section {
                header(playlist)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: isExpanded ? 4 : 12, trailing: 12))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)

                if isExpanded {
                    if firstShown(in: playlist) > 0 {
                        let earlier = firstShown(in: playlist)
                        Button(earlier == 1 ? "Show 1 earlier video" : "Show \(earlier) earlier videos") {
                            withAnimation { showsEarlier = true }
                        }
                        .font(.subheadline)
                        .foregroundStyle(TopiTheme.link)
                        .buttonStyle(.plain)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    ForEach(Array(playlist.videos.enumerated()).dropFirst(firstShown(in: playlist)), id: \.offset) { index, video in
                        PlaylistItemRow(
                            video: video,
                            number: index + 1,
                            isCurrent: index == playlist.index
                        ) {
                            playerManager.playPlaylistItem(at: index)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .onAppear {
                            if index == playlist.videos.count - 1 {
                                Task { await playerManager.loadMorePlaylist() }
                            }
                        }
                    }

                    if playerManager.isLoadingMorePlaylist {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .onChange(of: playlist.id) {
                showsEarlier = false
            }
        }
    }

    /// The list opens at the video before the current one; earlier ones
    /// are a tap away.
    private func firstShown(in playlist: PlaybackPlaylist) -> Int {
        showsEarlier ? 0 : max(playlist.index - 1, 0)
    }

    private func header(_ playlist: PlaybackPlaylist) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                withAnimation { isExpanded.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: playlist.isShuffled ? "shuffle" : "list.bullet")
                            .font(.subheadline.weight(.semibold))
                        Text(playlist.title.isEmpty ? "Playlist" : playlist.title)
                            .font(.headline)
                            .lineLimit(1)
                    }
                    Text(positionText(playlist))
                        .font(.caption)
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Hides the playlist's videos" : "Shows the playlist's videos")

            Button {
                withAnimation { isExpanded.toggle() }
            } label: {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse playlist" : "Expand playlist")

            Button {
                withAnimation { playerManager.exitPlaylist() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop playing this playlist")
        }
        .padding(12)
        .background(TopiTheme.chip, in: RoundedRectangle(cornerRadius: 12))
    }

    /// "3 / 25 • Next: …"; a playlist still loading shows "25+".
    private func positionText(_ playlist: PlaybackPlaylist) -> String {
        let total = playlist.continuation == nil ? "\(playlist.videos.count)" : "\(playlist.videos.count)+"
        var parts = ["\(playlist.index + 1) / \(total)"]
        if playlist.isShuffled {
            parts.append("Shuffled")
        }
        if !isExpanded, playlist.videos.indices.contains(playlist.index + 1) {
            let next = playlist.videos[playlist.index + 1]
            parts.append("Next: \(next.title.isEmpty ? "Untitled video" : next.title)")
        }
        return parts.joined(separator: " • ")
    }
}

private struct PlaylistItemRow: View {
    let video: YouTubeVideo
    let number: Int
    let isCurrent: Bool
    let onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 10) {
                Group {
                    if isCurrent {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11))
                    } else {
                        Text("\(number)")
                            .font(.caption)
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                .frame(width: 24)

                YouTubeVideoThumbnail(
                    url: video.thumbnailURL.flatMap(URL.init(string:)),
                    placeholder: "play.rectangle"
                )
                .frame(width: 100, height: 56)
                .overlay(alignment: .bottom) {
                    WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title.isEmpty ? "Untitled video" : video.title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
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
            .padding(.vertical, 4)
            .padding(.trailing, 4)
            .background(isCurrent ? TopiTheme.chip : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
