//
//  AvatarView.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

/// A round channel or account picture with a hairline edge.
struct AvatarView: View {
    let url: URL?
    var size: CGFloat = TopiTheme.feedAvatar

    init(url: URL?, size: CGFloat = TopiTheme.feedAvatar) {
        self.url = url
        self.size = size
    }

    init(urlString: String?, size: CGFloat = TopiTheme.feedAvatar) {
        self.url = urlString.flatMap(URL.init(string:))
        self.size = size
    }

    var body: some View {
        CachedImage(url: url) {
            Circle()
                .fill(TopiTheme.chip)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(TopiTheme.textTertiary)
                }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(TopiTheme.outline, lineWidth: 0.5))
    }
}
