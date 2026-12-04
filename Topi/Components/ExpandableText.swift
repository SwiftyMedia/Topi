//
//  ExpandableText.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI

/// Text cut to a few lines with "more" under it, only when something is
/// actually cut off. Tapping shows all of it ("less" folds it back).
struct ExpandableText: View {
    let text: String
    var lineLimit = 2

    @State private var isExpanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var limitedHeight: CGFloat = 0

    /// The whole text is taller than the cut-down one.
    private var isTruncated: Bool { fullHeight > limitedHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .lineLimit(isExpanded ? nil : lineLimit)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topLeading) { measurements }

            if isTruncated {
                Text(isExpanded ? "less" : "more")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard isTruncated else { return }
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        }
        .accessibilityAddTraits(isTruncated ? .isButton : [])
        .accessibilityHint(isTruncated ? (isExpanded ? "Shows less" : "Shows the full text") : "")
    }

    /// The text laid out both ways, unseen, at the same width.
    private var measurements: some View {
        ZStack(alignment: .topLeading) {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
            Text(text)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { limitedHeight = $0 }
        }
        .multilineTextAlignment(.leading)
        .hidden()
        .accessibilityHidden(true)
    }
}
