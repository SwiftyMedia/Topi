//
//  CompactVideoRow.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// A small thumbnail beside the title, channel and views: suggestions,
/// history and other dense lists.
struct CompactVideoRow: View {
    let video: YouTubeVideo
    var thumbnailWidth: CGFloat = TopiTheme.rowThumbWidth
    var showsChannel = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VideoThumbnailImage(video: video)
            .frame(width: thumbnailWidth, height: thumbnailWidth * 9 / 16)
            .overlay(alignment: .bottom) {
                if !video.isLive {
                    WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds, youTubePercent: video.watchedPercent)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: TopiTheme.smallThumbRadius, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let badge = video.badgeText {
                    DurationBadge(text: badge, isLive: video.isLive)
                        .padding(5)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                VideoTitleText(video: video)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let meta = video.metaLine(includingChannel: showsChannel) {
                    Text(meta)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}
