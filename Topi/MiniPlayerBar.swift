import SwiftUI
import SwiftyTube

struct MiniPlayerBar: View {
    let onExpand: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        if let video = playerManager.currentVideo {
            HStack(spacing: 10) {
                Button(action: onExpand) {
                    HStack(spacing: 10) {
                        YouTubeVideoThumbnail(url: thumbnailURL(for: video), placeholder: "play.rectangle")
                            .frame(width: 44, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 6))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(video.title.isEmpty ? "Untitled video" : video.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if let channel = video.channelTitle, !channel.isEmpty {
                                Text(channel)
                                    .font(.caption2)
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

                if playerManager.hasNext {
                    Button {
                        playerManager.skipToNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.caption.weight(.semibold))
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
            .padding(.horizontal, 14)
            .frame(height: 48)
        }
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
