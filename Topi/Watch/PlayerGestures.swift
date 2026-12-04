//
//  PlayerGestures.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube
import UIKit

/// The video's touch surface, YouTube-style:
/// - tap shows or hides the controls;
/// - double-tap the left or right half skips 10 seconds, and further taps
///   while the skip notice is up keep skipping;
/// - press and hold plays at 2×;
/// - swipe down minimizes the player (or leaves fullscreen), swipe up goes
///   fullscreen.
struct PlayerGestureSurface: View {
    @Binding var showControls: Bool
    /// How far the portrait player follows a downward swipe.
    @Binding var dragOffset: CGFloat
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var seekFeedback: SeekFeedback?
    @State private var isSpeedBoosted = false
    @State private var lastTap: (at: Date, side: SeekSide)?
    @State private var pendingTap: Task<Void, Never>?

    private static let doubleTapInterval: TimeInterval = 0.3
    private static let skipSeconds = 10

    var body: some View {
        GeometryReader { geo in
            PlayerGestureLayer(
                onTap: { handleTap(at: $0, width: geo.size.width) },
                onLongPress: { setSpeedBoost($0) },
                onPan: { handlePan($0) }
            )
            .overlay {
                if let seekFeedback {
                    SeekFeedbackView(feedback: seekFeedback, size: geo.size)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .top) {
                if isSpeedBoosted {
                    Label("2×", systemImage: "forward.fill")
                        .labelStyle(SpeedBoostLabelStyle())
                        .padding(.top, 16)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .task(id: seekFeedback?.id) {
            guard seekFeedback != nil else { return }
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { seekFeedback = nil }
        }
        .onDisappear {
            pendingTap?.cancel()
            if isSpeedBoosted { playerManager.setSpeedBoost(false) }
        }
    }

    private var hasStream: Bool { playerManager.streamTarget != nil }

    private var canSkip: Bool {
        hasStream && playerManager.currentVideo?.isLive != true
    }

    // MARK: - Taps

    /// Taps arrive at once; a second tap on the same side soon after makes
    /// it a double-tap, so a single tap waits that long before toggling.
    private func handleTap(at location: CGPoint, width: CGFloat) {
        guard hasStream else { return }
        let side: SeekSide = location.x < width / 2 ? .back : .forward

        // Already skipping: every tap skips again, like YouTube.
        if seekFeedback != nil, canSkip {
            skip(side)
            return
        }

        if let lastTap, lastTap.side == side,
           Date().timeIntervalSince(lastTap.at) < Self.doubleTapInterval {
            pendingTap?.cancel()
            self.lastTap = nil
            if canSkip { skip(side) }
            return
        }

        lastTap = (Date(), side)
        pendingTap?.cancel()
        pendingTap = Task {
            try? await Task.sleep(for: .seconds(Self.doubleTapInterval))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
        }
    }

    private func skip(_ side: SeekSide) {
        playerManager.skip(by: Double(side == .forward ? Self.skipSeconds : -Self.skipSeconds))
        TopiHaptics.impact(.light)
        let seconds = seekFeedback?.side == side ? (seekFeedback?.seconds ?? 0) + Self.skipSeconds : Self.skipSeconds
        withAnimation(.easeOut(duration: 0.15)) {
            seekFeedback = SeekFeedback(side: side, seconds: seconds)
            showControls = false
        }
    }

    // MARK: - Hold for 2×

    private func setSpeedBoost(_ active: Bool) {
        guard hasStream, playerManager.currentVideo?.isLive != true else { return }
        guard active != isSpeedBoosted else { return }
        playerManager.setSpeedBoost(active)
        if active { TopiHaptics.impact(.medium) }
        withAnimation(.easeInOut(duration: 0.2)) {
            isSpeedBoosted = active
            if active { showControls = false }
        }
    }

    // MARK: - Swipes

    private func handlePan(_ pan: PlayerPan) {
        switch pan {
        case .changed(let translation):
            guard !playerManager.isFullscreen,
                  abs(translation.height) > abs(translation.width) else { return }
            // Follow the finger down; resist going up.
            dragOffset = translation.height > 0 ? translation.height : translation.height / 4
            // Hide the controls while dragging down, so the ✕ doesn't ride
            // along under the finger and catch a tap as the player slides away.
            if translation.height > 0, showControls {
                withAnimation(.easeOut(duration: 0.15)) { showControls = false }
            }
        case .ended(let translation, let velocity):
            let isVertical = abs(translation.height) > abs(translation.width)
            let down = isVertical && (translation.height > 100 || velocity.height > 900)
            let up = isVertical && (translation.height < -50 || velocity.height < -900)
            if playerManager.isFullscreen {
                if down { onSetFullscreen(false) }
            } else if down {
                onCollapse()
                return
            } else if up {
                onSetFullscreen(true)
            }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { dragOffset = 0 }
        }
    }
}

enum SeekSide {
    case back
    case forward
}

private struct SeekFeedback: Equatable {
    let id = UUID()
    let side: SeekSide
    let seconds: Int
}

/// "◀◀ 10 seconds" on the side that was double-tapped.
private struct SeekFeedbackView: View {
    let feedback: SeekFeedback
    let size: CGSize

    var body: some View {
        HStack(spacing: 0) {
            if feedback.side == .forward { Spacer(minLength: 0) }
            VStack(spacing: 6) {
                Image(systemName: feedback.side == .back ? "backward.fill" : "forward.fill")
                    .font(.title3)
                Text("\(feedback.seconds) seconds")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(.white)
            .frame(width: size.width * 0.42, height: size.height)
            .background {
                // A wide arc hugging the edge, like YouTube's ripple.
                Ellipse()
                    .fill(.black.opacity(0.28))
                    .frame(width: size.width * 0.75, height: size.height * 1.6)
                    .offset(x: feedback.side == .back ? -size.width * 0.2 : size.width * 0.2)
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

private struct SpeedBoostLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.black.opacity(0.55), in: Capsule())
    }
}

// MARK: - UIKit recognizers

enum PlayerPan {
    case changed(CGSize)
    case ended(CGSize, velocity: CGSize)
}

/// A clear view whose UIKit recognizers report taps (at once, with their
/// location), a 2× hold and vertical swipes. UIKit keeps the three apart:
/// moving fails the tap and the hold, and a hold blocks the swipe.
private struct PlayerGestureLayer: UIViewRepresentable {
    var onTap: (CGPoint) -> Void
    var onLongPress: (Bool) -> Void
    var onPan: (PlayerPan) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:)))
        let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.45
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        [tap, hold, pan].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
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
            case .changed:
                parent.onPan(.changed(size))
            case .ended, .cancelled:
                let velocity = recognizer.velocity(in: recognizer.view)
                parent.onPan(.ended(size, velocity: CGSize(width: velocity.x, height: velocity.y)))
            default:
                break
            }
        }
    }
}
