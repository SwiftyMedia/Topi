//
//  VideoThumbnailImage.swift
//  Topi
//
//  Created by 686udjie on 09/12/2026.
//

import SwiftUI
import SwiftyTube

/// A video's thumbnail with DeArrow's frame faded in once loaded; YouTube's stays if none or it fails
struct VideoThumbnailImage: View {
    let video: YouTubeVideo

    var body: some View {
        YouTubeVideoThumbnail(url: video.thumbnailURL.flatMap(URL.init(string:)), placeholder: "play.rectangle")
            .overlay {
                if let url = DeArrowStore.shared.thumbnailURL(for: video) {
                    CachedImage(url: url) { Color.clear }
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .loadsDeArrow(for: video)
    }
}
