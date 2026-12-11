//
//  VideoDetailsSheet.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// The full description panel: title, channel, stats, the description with
/// tappable timestamps and links, then technical details and the transcript.
struct VideoDetailsSheet: View {
    let video: YouTubeVideo
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var linkedPlaylistId: String?

    private var details: YouTubeVideoDetails? {
        playerManager.currentVideo?.videoId == video.videoId ? playerManager.videoDetails : nil
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(video.title.isEmpty ? "Untitled video" : video.title)
                            .font(.headline)
                            .lineLimit(3)

                        HStack(spacing: 12) {
                            channelAvatar(video: video)
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 2) {
                                if let channel = video.channelTitle {
                                    Text(channel)
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                }
                                if let subscribers = details?.subscriberCountText, !subscribers.isEmpty {
                                    Text(subscribers)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else if let channelId = video.channelId,
                                          let handle = session.channelSubscriptions[channelId]?.handle,
                                          !handle.isEmpty {
                                    Text(ChannelHandle.display(handle))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        factoids
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let details, !details.description.isEmpty || !details.hashtags.isEmpty {
                    Section {
                        if !details.hashtags.isEmpty {
                            Text(DescriptionLinks.attributedString(hashtags: details.hashtags))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(TopiTheme.link)
                                .handlesDescriptionLinks(currentVideoId: video.videoId, onAction: handle)
                        }
                        if !details.description.isEmpty {
                            VideoDescriptionText(
                                details: details,
                                currentVideoId: video.videoId,
                                onAction: handle
                            )
                        }
                    }
                }

                Section("Details") {
                    if let views = video.viewCountText ?? video.shortViewCountText {
                        HStack {
                            Label("Views", systemImage: "eye")
                            Spacer()
                            Text(views)
                        }
                    }

                    if let published = details?.dateText ?? video.publishedTimeText {
                        HStack {
                            Label("Published", systemImage: "calendar")
                            Spacer()
                            Text(published)
                        }
                    }

                    if let duration = video.durationSeconds {
                        HStack {
                            Label("Duration", systemImage: "clock")
                            Spacer()
                            Text(DurationFormat.playbackTime(TimeInterval(duration)))
                        }
                    }

                    if video.isLive {
                        HStack {
                            Label("Status", systemImage: "livephoto")
                            Spacer()
                            Text("Live")
                                .foregroundStyle(.red)
                        }
                    }

                    if let channelId = video.channelId {
                        HStack {
                            Label("Channel ID", systemImage: "person")
                            Spacer()
                            Text(channelId)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    HStack {
                        Label("Video ID", systemImage: "video")
                        Spacer()
                        Text(video.videoId)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                Section {
                    NavigationLink {
                        TranscriptView(videoId: video.videoId)
                    } label: {
                        Label("Transcript", systemImage: "text.alignleft")
                    }
                }
            }
            // The sheet's glass shows between the rows
            .scrollContentBackground(.hidden)
            .navigationTitle("Description")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .navigationDestination(item: $linkedPlaylistId) { playlistId in
                PlaylistVideosView(playlistId: playlistId, title: "Playlist")
            }
        }
    }

    /// YouTube's three stat tiles: likes, views, upload date.
    @ViewBuilder
    private var factoids: some View {
        let tiles: [(value: String, label: String)] = [
            playerManager.likeCountText.map { ($0, "Likes") },
            (video.viewCountText ?? video.shortViewCountText).map { (Self.compactViews($0), "Views") },
            (details?.dateText ?? details?.relativeDateText).map { ($0, "Uploaded") }
        ].compactMap { $0 }

        if !tiles.isEmpty {
            HStack(alignment: .top, spacing: 0) {
                ForEach(tiles, id: \.label) { tile in
                    VStack(spacing: 2) {
                        Text(tile.value)
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Text(tile.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 4)
        }
    }

    /// "3,809,648 views" → "3,809,648" (the tile label already says Views).
    private static func compactViews(_ text: String) -> String {
        text.replacingOccurrences(of: " views", with: "")
            .replacingOccurrences(of: " view", with: "")
    }

    private func handle(_ action: DescriptionLinkAction) {
        switch action {
        case .seek(let seconds):
            playerManager.seek(to: Double(seconds))
            dismiss()
        case .playVideo(let videoId, let startSeconds):
            playerManager.playNow(
                YouTubeVideo(videoId: videoId, title: ""),
                startAt: startSeconds.map(Double.init)
            )
            dismiss()
        case .openChannel(let channelId):
            // The channel page opens in the tab under the player.
            dismiss()
            router.openChannel(ChannelRoute(channelId: channelId), player: playerManager)
        case .openPlaylist(let playlistId):
            linkedPlaylistId = playlistId
        case .openHashtag(let tag, let params):
            dismiss()
            router.openPage(HashtagRoute(tag: tag, params: params), player: playerManager)
        case .openURL:
            // Handled by the system before reaching here.
            break
        }
    }

    @ViewBuilder
    private func channelAvatar(video: YouTubeVideo) -> some View {
        if let avatarURL = video.channelAvatarURL, let url = URL(string: avatarURL) {
            CachedImage(url: url) {
                Circle()
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
            }
        } else {
            Circle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
        }
    }
}
