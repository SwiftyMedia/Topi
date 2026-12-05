//
//  PlayerSeekBar.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube-style scrubber for the full player: elapsed / total time (plus
/// the current chapter) above a red progress track with chapter gaps, with
/// room for buttons at the end of the time row.
/// Dragging previews the position and seeks once on release.
struct PlayerSeekBar<Accessory: View>: View {
    let player: MpvPlayerController
    let chapters: [YouTubeChapter]
    /// SponsorBlock segments to mark, in their category's color.
    var segments: [SponsorSegment] = []
    /// Seeks the player; called once when a drag ends.
    let onSeek: (Double) -> Void
    /// Buttons at the trailing end of the time row.
    @ViewBuilder var accessory: Accessory

    /// Drag position as a 0...1 fraction while the finger is down, and for a
    /// moment after release so the thumb doesn't snap back before mpv
    /// reports the new position.
    @State private var scrubFraction: Double?
    @State private var isDragging = false
    @State private var releaseGeneration = 0

    private static var trackHeight: CGFloat { 3 }
    private static var activeTrackHeight: CGFloat { 5 }
    private static var thumbSize: CGFloat { 12 }
    private static var activeThumbSize: CGFloat { 18 }
    private static var chapterGap: CGFloat { 2 }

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
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                timeRow
                Spacer(minLength: 8)
                accessory
            }
            seekTrack
        }
    }

    private var seekTrack: some View {
        track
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
            HStack(spacing: 0) {
                Text(DurationFormat.playbackTime(displayedSeconds))
                Text(" / \(DurationFormat.playbackTime(duration))")
                    .foregroundStyle(.white.opacity(0.7))
            }
            .monospacedDigit()

            if let chapter = chapter(at: displayedSeconds) {
                Text("·")
                    .foregroundStyle(.white.opacity(0.7))
                Text(chapter.title)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 2)
        .accessibilityHidden(true)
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

                ForEach(markedSegments) { segment in
                    Rectangle()
                        .fill(segment.category.color)
                        .frame(
                            width: max(width * (min(segment.end, duration) - segment.start) / duration, 2),
                            height: trackHeight
                        )
                        .offset(x: width * segment.start / duration)
                }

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

    /// Segments set to skip or show, inside the video.
    private var markedSegments: [SponsorSegment] {
        guard duration > 0 else { return [] }
        let settings = TopiSettings.shared
        return segments.filter { $0.start < duration && settings.sponsorBlockAction(for: $0.category) != .off }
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

extension PlayerSeekBar where Accessory == EmptyView {
    init(player: MpvPlayerController, chapters: [YouTubeChapter], onSeek: @escaping (Double) -> Void) {
        self.init(player: player, chapters: chapters, onSeek: onSeek) { EmptyView() }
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
