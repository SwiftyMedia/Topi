//
//  PlayerSeekBar.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube-style scrubber for the full player: elapsed / total time (plus
/// the current chapter) above a red progress track with chapter gaps.
/// Dragging previews the position and seeks once on release.
struct PlayerSeekBar: View {
    let player: MpvPlayerController
    let chapters: [YouTubeChapter]
    /// Seeks the player; called once when a drag ends.
    let onSeek: (Double) -> Void

    /// Drag position as a 0...1 fraction while the finger is down, and for a
    /// moment after release so the thumb doesn't snap back before mpv
    /// reports the new position.
    @State private var scrubFraction: Double?
    @State private var isDragging = false
    @State private var releaseGeneration = 0

    private static let trackHeight: CGFloat = 3
    private static let activeTrackHeight: CGFloat = 5
    private static let thumbSize: CGFloat = 12
    private static let activeThumbSize: CGFloat = 18
    private static let chapterGap: CGFloat = 2

    private var duration: Double {
        player.durationSeconds.isFinite ? max(player.durationSeconds, 0) : 0
    }

    private var playedFraction: Double {
        if let scrubFraction { return scrubFraction }
        guard duration > 0 else { return 0 }
        return min(max(player.positionSeconds / duration, 0), 1)
    }

    private var displayedSeconds: Double {
        playedFraction * duration
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            timeRow
            track
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue(
            "\(DurationFormat.playbackTime(displayedSeconds)) of \(DurationFormat.playbackTime(duration))"
        )
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            let step: Double = direction == .increment ? 10 : -10
            onSeek(min(max(player.positionSeconds + step, 0), duration))
        }
    }

    private var timeRow: some View {
        HStack(spacing: 6) {
            Text("\(DurationFormat.playbackTime(displayedSeconds)) / \(DurationFormat.playbackTime(duration))")
                .monospacedDigit()

            if let chapter = chapter(at: displayedSeconds) {
                Text("·")
                Text(chapter.title)
                    .lineLimit(1)
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 2)
    }

    private var track: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let trackHeight = isDragging ? Self.activeTrackHeight : Self.trackHeight
            let thumbSize = isDragging ? Self.activeThumbSize : Self.thumbSize
            let thumbX = min(max(width * playedFraction, thumbSize / 2), max(width - thumbSize / 2, thumbSize / 2))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.3))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(TopiTheme.progress)
                    .frame(width: max(width * playedFraction, 0), height: trackHeight)

                // Chapter boundaries cut small gaps into the track.
                ForEach(chapterBoundaries, id: \.self) { fraction in
                    Rectangle()
                        .fill(Color.black.opacity(0.7))
                        .frame(width: Self.chapterGap, height: trackHeight)
                        .offset(x: width * fraction - Self.chapterGap / 2)
                }

                Circle()
                    .fill(TopiTheme.progress)
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: thumbX - thumbSize / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(scrubGesture(width: width))
            .animation(.easeOut(duration: 0.15), value: isDragging)
        }
        .frame(height: 24)
        .disabled(duration <= 0)
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard duration > 0, width > 0 else { return }
                if !isDragging {
                    isDragging = true
                    releaseGeneration += 1
                }
                scrubFraction = min(max(value.location.x / width, 0), 1)
            }
            .onEnded { value in
                guard duration > 0, width > 0 else { return }
                let fraction = min(max(value.location.x / width, 0), 1)
                scrubFraction = fraction
                isDragging = false
                onSeek(fraction * duration)

                releaseGeneration += 1
                let generation = releaseGeneration
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(700))
                    if generation == releaseGeneration {
                        scrubFraction = nil
                    }
                }
            }
    }

    private var chapterBoundaries: [Double] {
        guard duration > 0 else { return [] }
        return chapters
            .map { Double($0.startSeconds) / duration }
            .filter { $0 > 0 && $0 < 1 }
    }

    private func chapter(at seconds: Double) -> YouTubeChapter? {
        guard !chapters.isEmpty else { return nil }
        return chapters.last { Double($0.startSeconds) <= seconds }
    }
}

/// Thin progress line along the bottom edge of the video while the
/// controls are hidden, like YouTube's collapsed scrubber.
struct PlayerProgressLine: View {
    let player: MpvPlayerController

    var body: some View {
        GeometryReader { geo in
            let duration = player.durationSeconds
            let fraction = duration > 0 && duration.isFinite
                ? min(max(player.positionSeconds / duration, 0), 1)
                : 0
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.white.opacity(0.25))
                Rectangle()
                    .fill(TopiTheme.progress)
                    .frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
