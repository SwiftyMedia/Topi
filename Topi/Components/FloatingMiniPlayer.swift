//
//  FloatingMiniPlayer.swift
//  Topi
//
//  Created by Devin on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube-style floating mini player: a small live video rectangle that can
/// be dragged anywhere on screen. Tap the video to expand, use the close
/// button to dismiss.
struct FloatingMiniPlayer: View {
    /// Hidden over Shorts. It stays put rather than leaving, so it comes
    /// back exactly as it was: same spot, last frame still up.
    var isHidden = false
    let onExpand: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    @State private var center: CGPoint?
    @State private var dragOrigin: CGPoint?

    private static let cardWidth: CGFloat = 208
    /// Space the floating tab bar takes up from the screen's bottom edge;
    /// keeps the mini player fully above it no matter where it's dragged.
    /// Sized generously so the card never overlaps the bar.
    private static let tabBarHeight: CGFloat = 84
    private var cardHeight: CGFloat { Self.cardWidth * 9 / 16 }
    private var cardSize: CGSize { CGSize(width: Self.cardWidth, height: cardHeight) }

    var body: some View {
        GeometryReader { geo in
            if let video = playerManager.currentVideo {
                let resolvedCenter = center ?? defaultCenter(in: geo)
                MiniPlayerCard(video: video, rendersVideo: !isHidden, onExpand: onExpand)
                    .frame(width: cardSize.width, height: cardSize.height)
                    .position(clamped(resolvedCenter, in: geo))
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                if dragOrigin == nil {
                                    dragOrigin = resolvedCenter
                                }
                                center = clamped(
                                    CGPoint(
                                        x: dragOrigin!.x + value.translation.width,
                                        y: dragOrigin!.y + value.translation.height
                                    ),
                                    in: geo
                                )
                            }
                            .onEnded { _ in
                                dragOrigin = nil
                            }
                    )
            }
        }
        .ignoresSafeArea()
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .accessibilityHidden(isHidden)
        // Straight in and out, as if it had been there all along.
        .transaction(value: isHidden) { $0.animation = nil }
    }

    /// Starts centered horizontally, just above the tab bar.
    private func defaultCenter(in geo: GeometryProxy) -> CGPoint {
        CGPoint(
            x: geo.size.width / 2,
            y: geo.size.height - bottomReserved(in: geo) - cardHeight / 2 - 10
        )
    }

    /// Space at the bottom of the screen the mini player must stay above:
    /// home-indicator safe area plus the tab bar.
    private func bottomReserved(in geo: GeometryProxy) -> CGFloat {
        geo.safeAreaInsets.bottom + Self.tabBarHeight
    }

    private func clamped(_ point: CGPoint, in geo: GeometryProxy) -> CGPoint {
        let margin: CGFloat = 8
        return CGPoint(
            x: min(max(point.x, cardSize.width / 2 + margin), geo.size.width - cardSize.width / 2 - margin),
            y: min(max(point.y, cardSize.height / 2 + margin + geo.safeAreaInsets.top),
                   geo.size.height - bottomReserved(in: geo) - cardSize.height / 2 - margin)
        )
    }
}

private struct MiniPlayerCard: View {
    let video: YouTubeVideo
    let rendersVideo: Bool
    let onExpand: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // Video surface — tap expands the player.
                ZStack {
                    Color.black

                    if playerManager.streamTarget != nil {
                        MiniMpvPlayerView(controller: playerManager.player, isRendering: rendersVideo)
                        HandoffVideoView(handoff: playerManager.handoff)
                        HandoffPlaceholder(handoff: playerManager.handoff)
                    } else {
                        YouTubeVideoThumbnail(url: thumbnailURL, placeholder: "play.rectangle")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    if playerManager.isLoadingStream || isBuffering {
                        ProgressView()
                            .tint(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    onExpand()
                }

                // Top-right dismiss button.
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            playerManager.dismissPlayer()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                    }
                    Spacer()
                }
                .padding(6)

                // Bottom bar: play/pause + progress (or LIVE).
                VStack(spacing: 0) {
                    Spacer()
                    HStack(spacing: 8) {
                        Button {
                            playerManager.togglePlayPause()
                        } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        if video.isLive {
                            // A live stream has no end to measure against.
                            Spacer()
                            LiveBadge()
                        } else {
                            progressBar
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.white.opacity(0.18), lineWidth: 0.5)
            )
        }
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    private var thumbnailURL: URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.white.opacity(0.3))
                Rectangle()
                    .fill(TopiTheme.accent)
                    .frame(width: geo.size.width * progressFraction)
            }
        }
        .frame(height: 2)
    }

    private var progressFraction: Double {
        let player = playerManager.player
        guard player.durationSeconds > 0 else { return 0 }
        return min(max(player.positionSeconds / player.durationSeconds, 0), 1)
    }

    private var isPlaying: Bool {
        if case .playing = playerManager.player.state { return true }
        return false
    }

    private var isBuffering: Bool {
        switch playerManager.player.state {
        case .loading, .buffering:
            return true
        default:
            return false
        }
    }
}
