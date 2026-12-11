//
//  PlaylistPage.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI
import SwiftyTube

/// A playlist's videos under a big header: Watch later, liked videos and
/// any other playlist. Loads more at the end and refreshes on pull.
struct PlaylistPage: View {
    let title: String
    let systemImage: String
    let videos: [YouTubeVideo]
    /// YouTube's own total, which can be more than the rows shown.
    var totalCount: Int?
    let hasMore: Bool
    let isLoadingMore: Bool
    /// Plays from a video (by index), shuffled or in order.
    let onPlay: (_ index: Int, _ shuffled: Bool) -> Void
    let onReachEnd: () -> Void
    let onRefresh: () async -> Void

    /// The title moves into the navigation bar once the header scrolls away.
    @State private var isHeaderHidden = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                PlaylistHeader(
                    title: title,
                    systemImage: systemImage,
                    artworkURL: videos.first?.thumbnailURL,
                    countText: countText
                ) {
                    onPlay(0, false)
                } onShuffle: {
                    onPlay(0, true)
                }
                .padding(.bottom, 4)

                ForEach(Array(videos.enumerated()), id: \.element.videoId) { index, video in
                    VideoRowView(video: video, style: .compact) {
                        onPlay(index, false)
                    }
                    .onAppear {
                        if video.videoId == videos.last?.videoId {
                            onReachEnd()
                        }
                    }
                }

                if isLoadingMore {
                    ProgressView()
                        .padding(.vertical, 12)
                }
            }
            .padding(.bottom, 24)
            // A list of rows, centred in a wide window like search
            .frame(maxWidth: TopiLayout.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(TopiTheme.background.ignoresSafeArea())
        .refreshable {
            await onRefresh()
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 260
        } action: { _, hidden in
            isHeaderHidden = hidden
        }
        .navigationTitle(isHeaderHidden ? title : "")
    }

    private var countText: String {
        if let totalCount {
            let number = totalCount.formatted(.number)
            return totalCount == 1 ? "1 video" : "\(number) videos"
        }
        let count = videos.count
        let noun = count == 1 ? "video" : "videos"
        return hasMore ? "\(count)+ \(noun)" : "\(count) \(noun)"
    }
}

/// The top of a playlist page: the first video's picture over a blurred
/// wash of it, the title and size, then Play all and Shuffle.
struct PlaylistHeader: View {
    let title: String
    let systemImage: String
    let artworkURL: String?
    let countText: String
    let onPlayAll: () -> Void
    let onShuffle: () -> Void

    private var artwork: URL? { artworkURL.flatMap(URL.init(string:)) }

    var body: some View {
        VStack(spacing: 18) {
            artworkCard

            VStack(spacing: 6) {
                Text(title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Label(countText, systemImage: systemImage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TopiTheme.textSecondary)
            }

            HStack(spacing: 10) {
                Button(action: onPlayAll) {
                    Label("Play all", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .foregroundStyle(.white)
                        .contentShape(Capsule())
                        .glassEffect(.regular.tint(TopiTheme.accent).interactive(), in: .capsule)
                }
                Button(action: onShuffle) {
                    Label("Shuffle", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .foregroundStyle(.primary)
                        .contentShape(Capsule())
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .buttonStyle(.plain)
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.top, 12)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) { wash }
    }

    /// 16:9 artwork with a second card peeking out above it, the way
    /// YouTube marks a playlist.
    private var artworkCard: some View {
        RemoteImage(url: artwork, placeholderSymbol: systemImage)
            .frame(width: 288, height: 162)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(TopiTheme.outline, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
            .padding(.top, 8)
            .background(alignment: .top) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(0.16))
                    .frame(width: 252, height: 16)
            }
    }

    /// The artwork blurred behind the header, fading into the page. It
    /// reaches up under the navigation bar.
    private var wash: some View {
        RemoteImage(url: artwork)
            .frame(height: 520)
            .blur(radius: 60)
            .opacity(0.55)
            .overlay {
                LinearGradient(
                    colors: [TopiTheme.background.opacity(0), TopiTheme.background],
                    startPoint: .center,
                    endPoint: .bottom
                )
            }
            .clipped()
            .padding(.top, -200)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
