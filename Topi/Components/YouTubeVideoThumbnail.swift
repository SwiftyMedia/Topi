//
//  YouTubeVideoThumbnail.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI

struct YouTubeVideoThumbnail: View {
    let url: URL?
    let placeholder: String

    var body: some View {
        RemoteImage(url: url, placeholderSymbol: placeholder)
    }
}
