//
//  DownloadProgressToast.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import SwiftUI

/// The download's toast: the SponsorBlock toast's glass capsule with the percentage, filling left to right
struct DownloadProgressToast: View {
    let toast: DownloadToast

    var body: some View {
        Group {
            switch toast.state {
            case .active, .finished:
                Text(toast.fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: toast.fraction))
            case .waiting, .failed:
                // No percentage to show: why it isn't moving
                Text(toast.title)
                    .lineLimit(1)
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: 440)
        .padding(.vertical, 12)
        .background(alignment: .leading) {
            GeometryReader { proxy in
                Rectangle()
                    .fill(TopiTheme.accent.opacity(0.35))
                    .frame(width: proxy.size.width * min(max(toast.fraction, 0), 1))
                    .animation(.easeInOut(duration: 0.35), value: toast.fraction)
            }
        }
        .clipShape(.capsule)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch toast.state {
        case .active: return "Downloading \(toast.detail), \(Int((toast.fraction * 100).rounded())) percent"
        case .finished: return "Downloaded \(toast.detail)"
        case .waiting, .failed: return "\(toast.title), \(toast.detail)"
        }
    }
}
