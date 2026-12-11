//
//  PlayerGestures.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import SwiftyTube
import UIKit

/// The video's touch surface, modelled on Aniyomi's player: taps, double-tap skip, hold for speed, swipes
struct PlayerGestureSurface: View {
    @Binding var showControls: Bool
    /// How far the portrait player follows a downward swipe.
    @Binding var dragOffset: CGFloat
    /// Fullscreen lock: every gesture is off until it's unlocked.
    @Binding var isLocked: Bool
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var seekFeedback: SeekFeedback?
    @State private var playPauseFlash: PlayPauseFlash?
    @State private var isSpeedBoosted = false
    @State private var lastTap: (at: Date, zone: TapZone)?
    @State private var pendingTap: Task<Void, Never>?
    @State private var panMode: PanMode?
    @State private var scrubTarget: Double?
    @State private var level: LevelChange?
    @State private var notice: String?
    @State private var showsUnlock = false
    /// Bumped by each volume button press, which restarts the meter's countdown
    @State private var volumePresses = 0
    /// The volume a swipe last set and when it ended, so the system's late report of it isn't taken for a button press
    @State private var volumeSwipe: (value: Float, endedAt: Date)?

    private static let doubleTapInterval: TimeInterval = 0.28
    /// Made once, not on every redraw
    private static let outputVolume = AVAudioSession.sharedInstance()
        .publisher(for: \.outputVolume, options: .new)
        .receive(on: DispatchQueue.main)
        .eraseToAnyPublisher()

    var body: some View {
        GeometryReader { geo in
            PlayerGestureLayer(
                onTap: { handleTap(at: $0, size: geo.size) },
                onLongPress: { setSpeedBoost($0) },
                onPan: { handlePan($0, size: geo.size) },
                onPinch: { handlePinch($0) }
            )
            .overlay {
                feedbackLayer(size: geo.size)
            }
        }
        .task(id: seekFeedback?.id) {
            guard seekFeedback != nil else { return }
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { seekFeedback = nil }
        }
        .task(id: playPauseFlash?.id) {
            guard playPauseFlash != nil else { return }
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(.easeOut(duration: 0.25)) { playPauseFlash = nil }
        }
        .task(id: notice) {
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(.easeOut(duration: 0.2)) { notice = nil }
        }
        .task(id: showsUnlock) {
            guard showsUnlock else { return }
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.easeOut(duration: 0.2)) { showsUnlock = false }
        }
        // The hidden volume view keeps the system HUD away, so volume buttons show this meter instead
        .onReceive(Self.outputVolume) { volume in
            showVolumeMeter(volume)
        }
        .task(id: volumePresses) {
            guard volumePresses > 0 else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, panMode == nil else { return }
            withAnimation(.easeOut(duration: 0.25)) { level = nil }
        }
        .onChange(of: playerManager.isFullscreen) { _, fullscreen in
            if !fullscreen {
                isLocked = false
                ScreenBrightness.restore()
            }
        }
        .onDisappear {
            pendingTap?.cancel()
            if isSpeedBoosted { playerManager.setSpeedBoost(false) }
            ScreenBrightness.restore()
        }
    }

    @ViewBuilder
    private func feedbackLayer(size: CGSize) -> some View {
        ZStack {
            if let seekFeedback {
                SeekFeedbackView(feedback: seekFeedback, size: size)
                    .transition(.opacity)
            }

            if let playPauseFlash {
                Image(systemName: playPauseFlash.isPlaying ? "play.fill" : "pause.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .playerGlyphShadow()
                    .frame(width: 76, height: 76)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }

            if let scrubTarget {
                ScrubPreview(
                    target: scrubTarget,
                    start: panMode?.scrubStart ?? scrubTarget,
                    duration: playerManager.player.durationSeconds,
                    level: playerManager.storyboard?.largest,
                    frameWidth: playerManager.isFullscreen ? 220 : 140
                )
                .transition(.opacity)
            }

            if let level {
                LevelIndicator(change: level)
                    .frame(maxWidth: .infinity, alignment: level.kind == .brightness ? .leading : .trailing)
                    .padding(.horizontal, 48)
                    .transition(.opacity)
            }

            if let notice {
                Text(notice)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.topiPlayer, in: .capsule)
                    .transition(.opacity)
            }

            if isSpeedBoosted {
                Label("\(Int(playerManager.speedBoost))×", systemImage: "forward.fill")
                    .labelStyle(SpeedBoostLabelStyle())
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 16)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .overlay(alignment: .top) {
            if isLocked, showsUnlock {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isLocked = false
                        showsUnlock = false
                        showControls = true
                    }
                    TopiHaptics.selection()
                } label: {
                    Label("Unlock", systemImage: "lock.open.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                }
                .glassEffect(.topiPlayer.interactive(), in: .capsule)
                .fixedSize()
                .padding(.top, 20)
                .transition(.opacity)
            }
        }
    }

    private var hasStream: Bool { playerManager.streamTarget != nil }

    private var canSeek: Bool {
        hasStream && playerManager.currentVideo?.isLive != true && playerManager.player.durationSeconds > 0
    }

    /// Shows the volume meter for a volume button press
    private func showVolumeMeter(_ volume: Float) {
        // A volume swipe shows its own meter
        guard panMode == nil, SystemVolume.hidesSystemHUD else { return }
        if let volumeSwipe {
            guard Date().timeIntervalSince(volumeSwipe.endedAt) > 0.4, abs(volume - volumeSwipe.value) > 0.001 else { return }
            self.volumeSwipe = nil
        }
        withAnimation(.easeOut(duration: 0.15)) {
            level = LevelChange(kind: .volume, value: Double(volume))
        }
        volumePresses += 1
    }

    // MARK: - Taps

    /// Taps arrive at once; a second tap in the same zone soon after makes
    /// it a double-tap, so a single tap waits that long before toggling.
    private func handleTap(at location: CGPoint, size: CGSize) {
        guard hasStream else { return }
        if isLocked {
            withAnimation(.easeInOut(duration: 0.2)) { showsUnlock = true }
            return
        }
        let zone = TapZone(x: location.x, width: size.width)

        // Already skipping: every tap on a side skips again, like YouTube.
        if seekFeedback != nil, let side = zone.side, canSeek {
            skip(side)
            return
        }

        if let lastTap, lastTap.zone == zone,
           Date().timeIntervalSince(lastTap.at) < Self.doubleTapInterval {
            pendingTap?.cancel()
            self.lastTap = nil
            doubleTap(in: zone)
            return
        }

        lastTap = (Date(), zone)
        pendingTap?.cancel()
        pendingTap = Task {
            try? await Task.sleep(for: .seconds(Self.doubleTapInterval))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
        }
    }

    private func doubleTap(in zone: TapZone) {
        if let side = zone.side {
            if canSeek { skip(side) }
            return
        }
        let willPlay = !playerManager.player.state.isPlaying
        playerManager.togglePlayPause()
        TopiHaptics.impact(.light)
        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
            playPauseFlash = PlayPauseFlash(isPlaying: willPlay)
        }
    }

    private func skip(_ side: SeekSide) {
        let step = TopiSettings.shared.skipSeconds
        playerManager.skip(by: Double(side == .forward ? step : -step))
        TopiHaptics.impact(.light)
        let seconds = seekFeedback?.side == side ? (seekFeedback?.seconds ?? 0) + step : step
        withAnimation(.easeOut(duration: 0.15)) {
            seekFeedback = SeekFeedback(side: side, seconds: seconds)
            showControls = false
        }
    }

    // MARK: - Hold for 2×

    private func setSpeedBoost(_ active: Bool) {
        guard hasStream, !isLocked, playerManager.currentVideo?.isLive != true else { return }
        guard active != isSpeedBoosted else { return }
        playerManager.setSpeedBoost(active)
        if active { TopiHaptics.impact(.medium) }
        withAnimation(.easeInOut(duration: 0.2)) {
            isSpeedBoosted = active
            if active { showControls = false }
        }
    }

    // MARK: - Swipes

    private func handlePan(_ pan: PlayerPan, size: CGSize) {
        guard !isLocked else { return }
        switch pan {
        case .began(let location, let translation):
            panMode = mode(for: location, translation: translation, size: size)
            if panMode?.scrubStart != nil {
                playerManager.storyboard?.largest?.prefetchSheets()
            }
            if panMode?.hidesControls == true, showControls {
                withAnimation(.easeOut(duration: 0.15)) { showControls = false }
            }
        case .changed(let translation):
            update(with: translation, size: size)
        case .ended(let translation, let velocity):
            finish(with: translation, velocity: velocity)
        }
    }

    /// Which gesture a swipe is, fixed by its first movement.
    private func mode(for location: CGPoint, translation: CGSize, size: CGSize) -> PanMode? {
        let horizontal = abs(translation.width) > abs(translation.height)
        if horizontal {
            return canSeek ? .scrub(start: playerManager.player.positionSeconds) : nil
        }
        guard playerManager.isFullscreen else { return .dismiss }
        let fraction = location.x / max(size.width, 1)
        if fraction < 0.4 {
            return .brightness(start: ScreenBrightness.current)
        } else if fraction > 0.6 {
            return .volume(start: SystemVolume.current)
        }
        return .dismiss
    }

    private func update(with translation: CGSize, size: CGSize) {
        switch panMode {
        case .scrub(let start):
            let duration = playerManager.player.durationSeconds
            // A full-width swipe covers 100 seconds, or the whole of a
            // shorter video.
            let span = min(100, duration)
            let target = min(max(start + Double(translation.width / max(size.width, 1)) * span, 0), duration)
            scrubTarget = target
        case .brightness(let start):
            let value = clampedLevel(start - Double(translation.height / max(size.height * 0.8, 1)))
            ScreenBrightness.set(value)
            level = LevelChange(kind: .brightness, value: value)
        case .volume(let start):
            let value = clampedLevel(start - Double(translation.height / max(size.height * 0.8, 1)))
            SystemVolume.set(value)
            volumeSwipe = (Float(value), Date())
            level = LevelChange(kind: .volume, value: value)
        case .dismiss:
            guard !playerManager.isFullscreen else { return }
            // Follow the finger down; resist going up.
            dragOffset = translation.height > 0 ? translation.height : translation.height / 4
        case nil:
            break
        }
    }

    private func finish(with translation: CGSize, velocity: CGSize) {
        defer {
            panMode = nil
            withAnimation(.easeOut(duration: 0.25)) {
                scrubTarget = nil
                level = nil
            }
        }
        switch panMode {
        case .scrub:
            if let scrubTarget {
                playerManager.seek(to: scrubTarget)
                TopiHaptics.selection()
            }
        case .dismiss:
            let down = translation.height > 100 || velocity.height > 900
            let up = translation.height < -50 || velocity.height < -900
            if playerManager.isFullscreen {
                if down { onSetFullscreen(false) }
            } else if down {
                onCollapse()
                return
            } else if up {
                onSetFullscreen(true)
            }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragOffset = 0 }
        case .volume:
            volumeSwipe?.endedAt = Date()
        case .brightness, nil:
            break
        }
    }

    private func clampedLevel(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    // MARK: - Pinch

    private func handlePinch(_ scale: CGFloat) {
        guard playerManager.isFullscreen, hasStream, !isLocked else { return }
        if scale > 1.08, !playerManager.isZoomedToFill {
            playerManager.setZoomToFill(true)
            TopiHaptics.selection()
            withAnimation(.easeOut(duration: 0.15)) { notice = "Zoomed to fill" }
        } else if scale < 0.92, playerManager.isZoomedToFill {
            playerManager.setZoomToFill(false)
            TopiHaptics.selection()
            withAnimation(.easeOut(duration: 0.15)) { notice = "Original size" }
        }
    }
}

// MARK: - Gesture state

enum SeekSide {
    case back
    case forward
}

/// Where a tap landed: the outer thirds skip, the middle plays or pauses.
private enum TapZone: Equatable {
    case back
    case middle
    case forward

    init(x: CGFloat, width: CGFloat) {
        let fraction = x / max(width, 1)
        if fraction < 0.35 {
            self = .back
        } else if fraction > 0.65 {
            self = .forward
        } else {
            self = .middle
        }
    }

    var side: SeekSide? {
        switch self {
        case .back: .back
        case .forward: .forward
        case .middle: nil
        }
    }
}

private enum PanMode {
    case scrub(start: Double)
    case brightness(start: Double)
    case volume(start: Double)
    case dismiss

    var scrubStart: Double? {
        if case .scrub(let start) = self { return start }
        return nil
    }

    var hidesControls: Bool {
        switch self {
        case .scrub, .brightness, .volume: true
        case .dismiss: false
        }
    }
}

private struct SeekFeedback: Equatable {
    let id = UUID()
    let side: SeekSide
    let seconds: Int
}

private struct PlayPauseFlash: Equatable {
    let id = UUID()
    let isPlaying: Bool
}

private struct LevelChange: Equatable {
    enum Kind {
        case brightness
        case volume
    }

    let kind: Kind
    let value: Double
}

// MARK: - Feedback views

/// "▶▶ 20s" in a soft arc on the side that was double-tapped.
private struct SeekFeedbackView: View {
    let feedback: SeekFeedback
    let size: CGSize

    var body: some View {
        HStack(spacing: 0) {
            if feedback.side == .forward { Spacer(minLength: 0) }
            VStack(spacing: 8) {
                Image(systemName: feedback.side == .back ? "backward.fill" : "forward.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .symbolEffect(.pulse, options: .repeating)
                Text("\(feedback.seconds) seconds")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .foregroundStyle(.white)
            .frame(width: size.width * 0.4, height: size.height)
            .background {
                // A wide arc hugging the edge.
                Ellipse()
                    .fill(.white.opacity(0.12))
                    .frame(width: size.width * 0.8, height: size.height * 1.7)
                    .offset(x: feedback.side == .back ? -size.width * 0.22 : size.width * 0.22)
            }
            .clipped()
            if feedback.side == .back { Spacer(minLength: 0) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(feedback.side == .back
                            ? "Back \(feedback.seconds) seconds"
                            : "Forward \(feedback.seconds) seconds")
    }
}

/// Where a sideways swipe will land: the frame there if the video has previews, and the distance from here
private struct ScrubPreview: View {
    let target: Double
    let start: Double
    let duration: Double
    let level: YouTubeStoryboard.Level?
    /// The frame's width, which the progress bar matches
    let frameWidth: CGFloat

    var body: some View {
        let delta = target - start
        VStack(spacing: 6) {
            SeekPreview(level: level, seconds: target, duration: duration, style: .card(frameWidth: frameWidth))
            Text("\(delta < 0 ? "−" : "+")\(DurationFormat.playbackTime(abs(delta)))  ·  \(DurationFormat.playbackTime(duration))")
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.75))
            ProgressView(value: duration > 0 ? min(max(target / duration, 0), 1) : 0)
                .progressViewStyle(.linear)
                .tint(TopiTheme.progress)
                .frame(width: level == nil ? 140 : frameWidth)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .glassEffect(.topiPlayer, in: .rect(cornerRadius: 22))
    }
}

/// Aniyomi-style vertical meter for brightness or volume.
private struct LevelIndicator: View {
    let change: LevelChange

    var body: some View {
        VStack(spacing: 10) {
            Text("\(Int((change.value * 100).rounded()))")
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule()
                        .fill(.white)
                        .frame(height: geo.size.height * change.value)
                }
            }
            .frame(width: 6, height: 120)
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 20)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 14)
        .frame(width: 44)
        .glassEffect(.topiPlayer, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(change.kind == .brightness ? "Brightness" : "Volume")
        .accessibilityValue("\(Int((change.value * 100).rounded())) percent")
    }

    private var symbol: String {
        switch change.kind {
        case .brightness:
            return change.value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if change.value <= 0 { return "speaker.slash.fill" }
            return "speaker.wave.\(min(Int(change.value * 3) + 1, 3)).fill"
        }
    }
}

private struct SpeedBoostLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.topiPlayer, in: .capsule)
    }
}

// MARK: - Brightness and volume

/// The screen's brightness, put back to what it was when the player
/// stops changing it.
@MainActor
enum ScreenBrightness {
    private static var original: CGFloat?

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen }
            .first
    }

    static var current: Double {
        Double(screen?.brightness ?? 0.5)
    }

    static func set(_ value: Double) {
        guard let screen else { return }
        if original == nil { original = screen.brightness }
        screen.brightness = CGFloat(min(max(value, 0), 1))
    }

    static func restore() {
        guard let original else { return }
        screen?.brightness = original
        self.original = nil
    }
}

/// The system volume, set through a hidden `MPVolumeView`, the only way
/// iOS lets an app change it. Having the view on screen also keeps the
/// system volume HUD from covering the player's own meter.
@MainActor
enum SystemVolume {
    private static let volumeView: MPVolumeView = {
        let view = MPVolumeView(frame: CGRect(x: -200, y: -200, width: 10, height: 10))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        return view
    }()

    static func install(in view: UIView) {
        guard volumeView.superview !== view else { return }
        view.addSubview(volumeView)
    }

    /// Whether the volume view is on screen, where it hides the system HUD
    static var hidesSystemHUD: Bool {
        volumeView.window != nil
    }

    static var current: Double {
        Double(AVAudioSession.sharedInstance().outputVolume)
    }

    static func set(_ value: Double) {
        guard let slider = volumeView.subviews.lazy.compactMap({ $0 as? UISlider }).first else { return }
        slider.value = Float(min(max(value, 0), 1))
        slider.sendActions(for: .valueChanged)
    }
}

// MARK: - UIKit recognizers

enum PlayerPan {
    case began(location: CGPoint, translation: CGSize)
    case changed(CGSize)
    case ended(CGSize, velocity: CGSize)
}

/// A clear view whose UIKit recognizers report taps (at once, with their
/// location), a 2× hold, one-finger swipes and pinches. UIKit keeps them
/// apart: moving fails the tap and the hold, and a hold blocks the swipe.
private struct PlayerGestureLayer: UIViewRepresentable {
    var onTap: (CGPoint) -> Void
    var onLongPress: (Bool) -> Void
    var onPan: (PlayerPan) -> Void
    var onPinch: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = GestureView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:)))
        let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.45
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinched(_:)))
        [tap, hold, pan, pinch].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    /// Takes the volume view whenever it appears, so it follows the player in view, fullscreen or portrait
    final class GestureView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                SystemVolume.install(in: self)
            }
        }
    }

    final class Coordinator: NSObject {
        var parent: PlayerGestureLayer

        init(parent: PlayerGestureLayer) {
            self.parent = parent
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            parent.onTap(recognizer.location(in: recognizer.view))
        }

        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began:
                parent.onLongPress(true)
            case .ended, .cancelled, .failed:
                parent.onLongPress(false)
            default:
                break
            }
        }

        @objc func panned(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view)
            let size = CGSize(width: translation.x, height: translation.y)
            switch recognizer.state {
            case .began:
                // Where the finger first went down, not where the pan was recognized.
                let location = recognizer.location(in: recognizer.view)
                let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                parent.onPan(.began(location: start, translation: size))
            case .changed:
                parent.onPan(.changed(size))
            case .ended, .cancelled:
                let velocity = recognizer.velocity(in: recognizer.view)
                parent.onPan(.ended(size, velocity: CGSize(width: velocity.x, height: velocity.y)))
            default:
                break
            }
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            if recognizer.state == .changed || recognizer.state == .ended {
                parent.onPinch(recognizer.scale)
            }
        }
    }
}
