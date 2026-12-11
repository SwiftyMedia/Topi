//
//  PlayerSeekBar.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// Time and chapter over a red chaptered track; drags preview and seek on release, taps only hint
struct PlayerSeekBar<Accessory: View>: View {
    let player: MpvPlayerController
    let chapters: [YouTubeChapter]
    /// SponsorBlock segments to mark, in their category's color.
    var segments: [SponsorSegment] = []
    /// Frames to preview while dragging
    var storyboard: YouTubeStoryboard?
    /// Seeks the player; called once when a drag ends.
    let onSeek: (Double) -> Void
    /// Called with true when a drag starts and false when it ends
    var onScrubbingChanged: (Bool) -> Void = { _ in }
    /// Buttons at the trailing end of the time row.
    @ViewBuilder var accessory: Accessory

    /// Drag position as a 0...1 fraction while the finger is down, and for a
    /// moment after release so the thumb doesn't snap back before mpv
    /// reports the new position.
    @State private var scrubFraction: Double?
    @State private var isDragging = false
    @State private var releaseGeneration = 0
    /// Bumped by each tap on the track, which shows the slide hint
    @State private var hintTaps = 0
    @State private var showsSlideHint = false
    /// Resets on its own when the system cancels a drag, which never ends
    @GestureState private var isPressing = false
    @State private var barWidth: CGFloat = 0

    private static var trackHeight: CGFloat { 3 }
    private static var activeTrackHeight: CGFloat { 5 }
    private static var thumbSize: CGFloat { 12 }
    private static var activeThumbSize: CGFloat { 18 }
    private static var chapterGap: CGFloat { 2 }
    /// How far a finger moves before it scrubs; less is a tap
    private static var scrubDistance: CGFloat { 8 }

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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .overlay(alignment: .topLeading) { scrubPreview }
        .onChange(of: isDragging) { _, dragging in
            if dragging { storyboard?.largest?.prefetchSheets() }
            onScrubbingChanged(dragging)
        }
        .onChange(of: isPressing) { _, pressing in
            // A cancelled drag never reaches onEnded, so let go of it here
            guard !pressing, isDragging else { return }
            isDragging = false
            scrubFraction = nil
        }
        .onDisappear {
            if isDragging { onScrubbingChanged(false) }
        }
    }

    /// The frame under the finger, centred on it above the time row
    @ViewBuilder
    private var scrubPreview: some View {
        if isDragging, let level = storyboard?.largest, let scrubFraction, barWidth > 0 {
            let width = min(max(barWidth * 0.4, 120), 200)
            let center = min(max(barWidth * scrubFraction, width / 2), barWidth - width / 2)
            // Hangs from the bar's top edge: the overlay ignores custom alignment guides and would squash it
            Color.clear
                .frame(width: 0, height: 0)
                .overlay(alignment: .bottom) {
                    SeekPreview(level: level, seconds: scrubFraction * duration, duration: duration)
                        .frame(width: width)
                        .fixedSize()
                }
                .offset(x: center, y: -10)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
            // Never wraps; the chapter gives way instead
            .fixedSize()

            if showsSlideHint {
                Text("·")
                    .foregroundStyle(.white.opacity(0.7))
                Text("Slide to seek")
                    .lineLimit(1)
            } else if let chapter = chapter(at: displayedSeconds) {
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
        .task(id: hintTaps) {
            guard hintTaps > 0 else { return }
            showsSlideHint = true
            try? await Task.sleep(for: .seconds(1.5))
            showsSlideHint = false
        }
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
            .gesture(
                scrubGesture(width: width)
                    .exclusively(before: TapGesture().onEnded { hintTaps += 1 })
            )
            .animation(.easeOut(duration: 0.15), value: isDragging)
        }
        .frame(height: 24)
        .disabled(duration <= 0)
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: Self.scrubDistance)
            .updating($isPressing) { _, pressing, _ in pressing = true }
            .onChanged { value in
                guard duration > 0, width > 0 else { return }
                if !isDragging {
                    isDragging = true
                    releaseGeneration += 1
                }
                let fraction = min(max(value.location.x / width, 0), 1)
                scrubFraction = fraction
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

/// A storyboard frame over its time while seeking: outlined on the video above the seek bar, or in a swipe's glass card
struct SeekPreview: View {
    enum Style {
        /// Outlined on the video, sized by its container
        case bar
        /// In a swipe's glass card: no outline or shadows, a bigger time
        case card(frameWidth: CGFloat)
    }

    /// Nil shows the time alone
    let level: YouTubeStoryboard.Level?
    let seconds: Double
    let duration: Double
    var style: Style = .bar

    private var frameWidth: CGFloat? {
        if case .card(let width) = style { return width }
        return nil
    }

    var body: some View {
        let inCard = frameWidth != nil
        VStack(spacing: inCard ? 6 : 4) {
            if let level {
                StoryboardFrame(level: level, seconds: seconds, duration: duration, cornerRadius: inCard ? 10 : 8)
                    .frame(width: frameWidth)
                    // Its height comes from its width, not the space left
                    .fixedSize(horizontal: false, vertical: inCard)
                    .overlay {
                        if !inCard {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                        }
                    }
                    .shadow(color: .black.opacity(inCard ? 0 : 0.4), radius: 6)
                    .padding(.bottom, inCard ? 2 : 0)
            }

            Text(DurationFormat.playbackTime(seconds))
                .font(.system(size: inCard ? 30 : 13, weight: inCard ? .bold : .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(inCard ? 0 : 0.6), radius: 2)
        }
    }
}

/// The storyboard frame for previews while seeking; the last one stays up while the next sheet loads
struct StoryboardFrame: View {
    let level: YouTubeStoryboard.Level
    let seconds: Double
    let duration: Double
    var cornerRadius: CGFloat = 8

    @State private var sheet: LoadedSheet?
    @State private var shownFrame: CGImage?

    private struct LoadedSheet {
        let url: URL
        let image: CGImage
    }

    private var frame: YouTubeStoryboard.Frame? {
        level.frame(at: seconds, duration: duration)
    }

    var body: some View {
        ZStack {
            Color.black
            if let shownFrame {
                Image(decorative: shownFrame, scale: 1)
                    .resizable()
                    .interpolation(.medium)
            }
        }
        .aspectRatio(CGFloat(level.frameWidth) / CGFloat(level.frameHeight), contentMode: .fit)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .onChange(of: frame, initial: true) { showFrame() }
        .task(id: frame?.sheetURL) {
            guard let url = frame?.sheetURL, sheet?.url != url,
                  let image = await TopiImages.image(for: url)?.cgImage,
                  !Task.isCancelled else { return }
            sheet = LoadedSheet(url: url, image: image)
            showFrame()
        }
        .accessibilityHidden(true)
    }

    /// Crops the current frame from its sheet, once that sheet is in
    private func showFrame() {
        guard let frame, let sheet, sheet.url == frame.sheetURL else { return }
        let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        shownFrame = sheet.image.cropping(to: rect) ?? shownFrame
    }
}

extension YouTubeStoryboard.Level {
    /// Fetches a short video's sheets as seeking starts, a long video's as reached, so previews keep up
    func prefetchSheets() {
        guard sheetCount <= 30 else { return }
        TopiImages.prefetch((0..<sheetCount).compactMap(sheetURL))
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
