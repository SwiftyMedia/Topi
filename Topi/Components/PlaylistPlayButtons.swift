//
//  PlaylistPlayButtons.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

/// "Play all" and "Shuffle" at the top of a playlist.
struct PlaylistPlayButtons: View {
    let onPlayAll: () -> Void
    let onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPlayAll) {
                Label("Play all", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
                    .frame(height: TopiTheme.pillHeight)
                    .foregroundStyle(TopiTheme.onChipSelected)
                    .background(TopiTheme.chipSelected, in: Capsule())
            }
            Button(action: onShuffle) {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
                    .frame(height: TopiTheme.pillHeight)
                    .foregroundStyle(.primary)
                    .background(TopiTheme.chip, in: Capsule())
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.plain)
        .padding(.horizontal, TopiTheme.pagePadding)
    }
}
