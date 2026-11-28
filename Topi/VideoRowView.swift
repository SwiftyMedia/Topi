import SwiftUI
import SwiftyTube

struct VideoRowView: View {
    let video: YouTubeVideo
    let onSelect: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onSelect) {
                ZStack(alignment: .bottomTrailing) {
                    YouTubeVideoThumbnail(url: thumbnailURL, placeholder: "play.rectangle")
                        .frame(maxWidth: .infinity)
                        .frame(height: 205)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    if let badgeText = durationBadgeText {
                        Text(badgeText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(video.isLive ? Color.red : Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
                            .padding(8)
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 8) {
                Button(action: onSelect) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title.isEmpty ? "Untitled video" : video.title)
                            .font(.headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let subtitle = metadataLine {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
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
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            menuActions
        }
    }

    @ViewBuilder
    private var menuActions: some View {
        Button {
            onSelect()
        } label: {
            Label("Play", systemImage: "play.fill")
        }

        Button {
            playerManager.playNext(video)
        } label: {
            Label("Play Next", systemImage: "text.insert")
        }

        Button {
            playerManager.enqueue(video)
        } label: {
            Label("Add to Queue", systemImage: "text.append")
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
}
