//
//  DurationBadge.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

/// Duration, LIVE or "Short" in the corner of a thumbnail.
struct DurationBadge: View {
    let text: String
    var isLive = false

    var body: some View {
        HStack(spacing: 4) {
            if isLive {
                Circle()
                    .fill(.white)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .monospacedDigit()
        }
        .font(.topiBadge)
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            isLive ? TopiTheme.liveRed : TopiTheme.badge,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }
}
