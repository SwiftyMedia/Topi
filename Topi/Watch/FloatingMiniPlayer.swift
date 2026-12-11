//
//  FloatingMiniPlayer.swift
//  Topi
//
//  Created by Devin on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// Floating mini player: drag it anywhere, tap to expand, drag it down into the tab bar to close
struct FloatingMiniPlayer: View {
    /// Hidden over Shorts. It stays put rather than leaving, so it comes
    /// back exactly as it was: same spot, last frame still up.
    var isHidden = false
    let onExpand: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    @State private var center: CGPoint?
    @State private var dragOrigin: CGPoint?
    /// How far the card is dragged past its lowest spot, into the tab bar
    @State private var closeOffset: CGFloat = 0
    @State private var isClosing = false

    /// Dragged this far into the tab bar, letting go closes it
    private static let closeDistance: CGFloat = 44

    private static let cardWidth: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 320 : 208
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
                    .offset(y: closeOffset)
                    .opacity(1 - min(closeOffset / (cardHeight * 1.5), 1))
                    .gesture(drag(from: resolvedCenter, in: geo))
                    .allowsHitTesting(!isClosing)
            }
        }
        // A tap as it crosses the point where letting go closes it
        .onChange(of: closeOffset > Self.closeDistance) { _, armed in
            if armed && !isClosing { TopiHaptics.impact() }
        }
        .ignoresSafeArea()
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .accessibilityHidden(isHidden)
        // Straight in and out, as if it had been there all along.
        .transaction(value: isHidden) { $0.animation = nil }
    }

    /// Moves it anywhere above the tab bar; past that it sinks into the bar, and letting go there closes it
    private func drag(from start: CGPoint, in geo: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let origin = dragOrigin ?? start
                dragOrigin = origin
                let point = CGPoint(x: origin.x + value.translation.width, y: origin.y + value.translation.height)
                let settled = clamped(point, in: geo)
                center = settled
                closeOffset = max(point.y - settled.y, 0)
            }
            .onEnded { value in
                dragOrigin = nil
                // A quick flick down also closes it
                let flung = value.predictedEndTranslation.height - value.translation.height > 120
                if closeOffset > Self.closeDistance || (closeOffset > 0 && flung) {
                    close(in: geo)
                } else {
                    withAnimation(.spring(duration: 0.3)) { closeOffset = 0 }
                }
            }
    }

    /// Slides it the rest of the way down, then stops playback; drags are ignored meanwhile
    private func close(in geo: GeometryProxy) {
        isClosing = true
        withAnimation(.easeIn(duration: 0.2)) {
            closeOffset = bottomReserved(in: geo) + cardHeight
        } completion: {
            playerManager.dismissPlayer()
            closeOffset = 0
            isClosing = false
        }
    }

    /// Starts centered horizontally, just above the tab bar; on an iPad, whose tab bar is at the top, in the trailing corner like Picture in Picture
    private func defaultCenter(in geo: GeometryProxy) -> CGPoint {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        return CGPoint(
            x: isPad ? geo.size.width - geo.safeAreaInsets.trailing - Self.cardWidth / 2 - 16 : geo.size.width / 2,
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
        videoSurface
            .overlay(alignment: .bottom) { controls }
            // The video fills the whole window, no frame around it
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    }

    /// The video, or its thumbnail before the stream is ready; a tap expands the player
    private var videoSurface: some View {
        ZStack {
            Color.black

            if playerManager.streamTarget != nil {
                MpvPlayerView(controller: playerManager.player, showsVideo: rendersVideo)
                HandoffVideoView(handoff: playerManager.handoff)
                HandoffPlaceholder(handoff: playerManager.handoff)
            } else {
                YouTubeVideoThumbnail(url: thumbnailURL, placeholder: "play.rectangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if playerManager.isLoadingStream || playerManager.player.state.isWaiting {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onExpand)
    }

    /// A bare play / pause, and LIVE on a stream
    private var controls: some View {
        let isPlaying = playerManager.player.state.isPlaying
        return HStack(spacing: 8) {
            Button {
                playerManager.togglePlayPause()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .playerGlyphShadow()
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            Spacer()
            if video.isLive {
                LiveBadge()
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 4)
    }

    private var thumbnailURL: URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }
}
