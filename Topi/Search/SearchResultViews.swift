//
//  SearchResultViews.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

// MARK: - Channel

/// A channel result: big avatar, name, handle and subscribers, then the
/// description snippet. Opens the channel page.
struct SearchChannelRow: View {
    let channel: YouTubeChannel

    var body: some View {
        if let channelId = channel.channelId {
            NavigationLink(value: ChannelRoute(channelId: channelId, title: channel.title, avatarURL: channel.thumbnailURL)) {
                content
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 16) {
            CachedImage(url: channel.thumbnailURL.flatMap(URL.init(string:))) {
                Circle().fill(TopiTheme.chip)
            }
            .frame(width: 88, height: 88)
            .clipShape(Circle())
            .frame(width: 120)

            VStack(alignment: .leading, spacing: 3) {
                Text(channel.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if let line = detailLine {
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(2)
                }
                if let description = channel.description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var detailLine: String? {
        channel.searchDetailLine
    }
}

extension YouTubeChannel {
    /// "@handle • 1.2M subscribers • 300 videos", whatever YouTube gave
    var searchDetailLine: String? {
        let parts = [handle.map { "@" + $0 }, subscriberCountText, videoCountText]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    var route: ChannelRoute? {
        channelId.map { ChannelRoute(channelId: $0, title: title, avatarURL: thumbnailURL) }
    }
}

/// The channel searched for, first in the results: Trop's artist card, for a channel
struct SearchTopChannelCard: View {
    let channel: YouTubeChannel

    var body: some View {
        if let route = channel.route {
            NavigationLink(value: route) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 14) {
            CachedImage(url: channel.thumbnailURL.flatMap(URL.init(string:))) {
                Circle().fill(TopiTheme.chip)
            }
            .frame(width: 64, height: 64)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(channel.title)
                    .font(.system(size: 20, weight: .bold))
                    .lineLimit(1)
                if let line = channel.searchDetailLine {
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TopiTheme.textSecondary)
        }
        .padding(14)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .topiGlassCard(cornerRadius: 20, interactive: true)
        .padding(.horizontal, TopiTheme.pagePadding)
    }
}

/// A channel in the sideways Channels row: picture over name, like Trop's artists
struct SearchChannelTile: View {
    let channel: YouTubeChannel
    private let size: CGFloat = 96

    var body: some View {
        if let route = channel.route {
            NavigationLink(value: route) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 6) {
            CachedImage(url: channel.thumbnailURL.flatMap(URL.init(string:))) {
                Circle().fill(TopiTheme.chip)
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .topiPointerLift(cornerRadius: size / 2)

            Text(channel.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let subscribers = channel.subscriberCountText, !subscribers.isEmpty {
                Text(subscribers)
                    .font(.system(size: 11))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(width: size + 12)
        .contentShape(Rectangle())
    }
}

// MARK: - Shelves

/// A titled group of videos ("Latest from …", "People also watched"),
/// folded to its first two until expanded.
struct SearchVideoShelf: View {
    let shelf: YouTubeShelf
    let onSelect: (YouTubeVideo) -> Void

    @State private var isExpanded = false
    private let foldedCount = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = shelf.title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 18, weight: .bold))
                    .padding(.horizontal, TopiTheme.pagePadding)
            }
            ForEach(visibleVideos, id: \.videoId) { video in
                VideoRowView(video: video) { onSelect(video) }
            }
            if shelf.videos.count > foldedCount {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    Label(isExpanded ? "Show less" : "Show \(shelf.videos.count - foldedCount) more",
                          systemImage: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: TopiTheme.pillHeight)
                        .contentShape(Capsule())
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, TopiTheme.pagePadding)
            }
        }
        .padding(.vertical, 4)
    }

    private var visibleVideos: [YouTubeVideo] {
        isExpanded ? shelf.videos : Array(shelf.videos.prefix(foldedCount))
    }
}

/// A row of Shorts that scrolls sideways; a tile opens the Shorts pager
/// over the row.
struct SearchShortsShelf: View {
    let shelf: YouTubeShelf

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .foregroundStyle(TopiTheme.accent)
                Text(shelf.title ?? "Shorts")
            }
            .font(.system(size: 18, weight: .bold))
            .padding(.horizontal, TopiTheme.pagePadding)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(Array(shelf.videos.enumerated()), id: \.element.videoId) { index, video in
                        NavigationLink(value: ShortsRoute(videos: shelf.videos, startIndex: index)) {
                            ShortsTile(video: video, showsTitle: true)
                                .frame(width: 160)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, TopiTheme.pagePadding)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Correction

/// "Showing results for X · Search instead for Y", or "Did you mean X?".
struct SearchCorrectionBanner: View {
    let correction: YouTubeSearchCorrection
    let onSearch: (_ query: String, _ correctsSpelling: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch correction.kind {
            case .showingResultsFor:
                Text("Showing results for \(Text(correction.correctedQuery).bold().italic())")
                    .font(.system(size: 14))
                if let original = correction.originalQuery {
                    Button {
                        onSearch(original, false)
                    } label: {
                        Text("Search instead for \(Text(original).foregroundStyle(TopiTheme.accent))")
                            .font(.system(size: 14))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            case .didYouMean:
                Button {
                    onSearch(correction.correctedQuery, true)
                } label: {
                    Text("Did you mean: \(Text(correction.correctedQuery).bold().italic().foregroundStyle(TopiTheme.accent))")
                        .font(.system(size: 14))
                        .foregroundStyle(TopiTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, TopiTheme.pagePadding)
    }
}
