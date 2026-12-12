//
//  LiveSeekBar.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import SwiftUI
import SwiftyTube

/// A live stream's rewind window: drag back through it, or tap LIVE to rejoin the edge
struct LiveSeekBar<Accessory: View>: View {
    let rewind: LiveRewind
    var onInteraction: () -> Void = {}
    @ViewBuilder let accessory: Accessory

    @Environment(TopiPlayerManager.self) private var playerManager
    /// Seconds behind live under the finger while dragging
    @State private var dragLag: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let lag = dragLag ?? rewind.lag(at: context.date, position: playerManager.player.positionSeconds)
            let atEdge = dragLag == nil && rewind.isAtEdge(lag: lag)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    LiveEdgeButton(isAtEdge: atEdge) {
                        onInteraction()
                        playerManager.seekLive(behind: 0)
                    }
                    if !atEdge {
                        Text("−" + DurationFormat.playbackTime(lag))
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 2)
                    }
                    Spacer(minLength: 8)
                    accessory
                }
                track(fraction: rewind.maxLag > 0 ? 1 - lag / rewind.maxLag : 1)
            }
            .accessibilityElement(children: .contain)
        }
        .padding(.horizontal, 4)
    }

    private func track(fraction: Double) -> some View {
        GeometryReader { geo in
            let width = geo.size.width
            let isDragging = dragLag != nil
            let height: CGFloat = isDragging ? 5 : 3
            let thumb: CGFloat = isDragging ? 16 : 12
            let thumbX = min(max(width * fraction, thumb / 2), max(width - thumb / 2, thumb / 2))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.3))
                    .frame(height: height)
                Capsule()
                    .fill(TopiTheme.liveRed)
                    .frame(width: max(width * fraction, 0), height: height)
                Circle()
                    .fill(TopiTheme.liveRed)
                    .frame(width: thumb, height: thumb)
                    .offset(x: thumbX - thumb / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let picked = min(max(value.location.x / max(width, 1), 0), 1)
                        dragLag = (1 - picked) * rewind.maxLag
                        playerManager.isScrubbing = true
                        onInteraction()
                    }
                    .onEnded { _ in
                        if let dragLag { playerManager.seekLive(behind: dragLag) }
                        dragLag = nil
                        playerManager.isScrubbing = false
                    }
            )
            .animation(.easeOut(duration: 0.15), value: isDragging)
        }
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live position")
        .accessibilityValue(
            rewind.isAtEdge(lag: playerManager.liveLag)
                ? "Live" : "\(DurationFormat.playbackTime(playerManager.liveLag)) behind live"
        )
        .accessibilityAdjustableAction { direction in
            playerManager.seekLive(behind: playerManager.liveLag + (direction == .increment ? -30 : 30))
        }
    }
}

/// The LIVE pill: red at the edge, grey and tappable to rejoin it when behind
struct LiveEdgeButton: View {
    let isAtEdge: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle()
                    .fill(.white)
                    .frame(width: 6, height: 6)
                Text("LIVE")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(isAtEdge ? TopiTheme.liveRed : Color.white.opacity(0.25), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isAtEdge)
        .accessibilityLabel(isAtEdge ? "Live" : "Go to live")
    }
}
