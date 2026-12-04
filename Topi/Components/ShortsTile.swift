//
//  ShortsTile.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// A 9:16 Shorts thumbnail with the view count along the bottom, as in
/// YouTube's Shorts grids.
struct ShortsTile: View {
    let video: YouTubeVideo
    /// Shows the title above the view count (search shelves do).
    var showsTitle = false

    var body: some View {
        Color.clear
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: video.thumbnailURL ?? "https://i.ytimg.com/vi/\(video.videoId)/oar2.jpg")) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        TopiTheme.chip
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                caption
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(video.title.isEmpty ? "Short" : video.title)
            .accessibilityValue(video.viewCountText ?? "")
    }

    @ViewBuilder
    private var caption: some View {
        let title = showsTitle && !video.title.isEmpty ? video.title : nil
        if title != nil || video.viewCountText != nil {
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if let views = video.viewCountText {
                    Text(views)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .padding(6)
            .padding(.top, title == nil ? 0 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(title == nil ? 0.5 : 0.7)], startPoint: .top, endPoint: .bottom)
            )
        }
    }
}
