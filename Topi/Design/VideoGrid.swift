//
//  VideoGrid.swift
//  Topi
//
//  Created by 686udjie on 11/12/2026.
//

import SwiftUI

/// Video rows one per line on a phone; as many columns of cards as fit in a wide window
struct VideoGrid<Content: View>: View {
    var spacing: CGFloat = TopiTheme.feedSpacing
    @ViewBuilder var content: Content

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if sizeClass == .regular {
            // Rows pad themselves, so the columns sit flush
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 0, alignment: .top)], spacing: spacing) {
                content
            }
            .padding(.horizontal, TopiTheme.pagePadding / 2)
        } else {
            content
        }
    }
}

enum TopiLayout {
    /// Narrow tiles (Shorts): `compact` fixed columns on a phone, as many as fit in a wide window
    static func tileColumns(
        compact: Int,
        minimum: CGFloat,
        spacing: CGFloat,
        sizeClass: UserInterfaceSizeClass?
    ) -> [GridItem] {
        sizeClass == .regular
            ? [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .top)]
            : Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: compact)
    }

    /// Lists of rows read best at this width; wider windows center them
    static let readableWidth: CGFloat = 760
}

extension View {
    /// Under a pointer a thumbnail or card lifts, in its own rounded shape
    func topiPointerLift(cornerRadius: CGFloat) -> some View {
        contentShape(.hoverEffect, RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .hoverEffect(.lift)
    }
}
