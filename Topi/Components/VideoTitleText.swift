//
//  VideoTitleText.swift
//  Topi
//
//  Created by 686udjie on 09/12/2026.
//

import SwiftUI
import SwiftyTube

/// A video's title, DeArrow's when on; font and line limits come from the caller
struct VideoTitleText: View {
    let video: YouTubeVideo

    var body: some View {
        Text(DeArrowStore.shared.title(for: video))
            .loadsDeArrow(for: video)
    }
}
