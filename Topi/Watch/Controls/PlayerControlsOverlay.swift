//
//  PlayerControlsOverlay.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// What sits beside the video in fullscreen.
enum FullscreenPanel: Equatable {
    case chat
    case comments
    case suggestions
}

/// The portrait player's controls over the video; fullscreen has its own, `FullscreenControlsOverlay`
struct PlayerControlsOverlay: View {
    let video: YouTubeVideo
    @Binding var showControls: Bool
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    /// Bumped by every button, which restarts the auto-hide countdown.
    @State private var interactions = 0

    private var hasStream: Bool { playerManager.streamTarget != nil }

    var body: some View {
        ZStack {
            if hasStream {
                PlayerScrim()
            }

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if hasStream {
                    PlayerTimeline(video: video, onInteraction: bump) {
                        if !video.isLive {
                            PlayerSpeedBadge()
                        }
                        PlayerFullscreenButton(isFullscreen: false) {
                            bump()
                            onSetFullscreen(true)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            if hasStream {
                PlayerTransportControls(onInteraction: bump)
            } else {
                PlayerStreamStatus()
            }
        }
        .playerControlsVisibility(showControls: $showControls, isLocked: false, interactions: interactions)
    }

    private func bump() {
        interactions += 1
    }

    private var topBar: some View {
        // The row's glass drawn together; no spacing, so neighbours never blend
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    bump()
                    onCollapse()
                } label: {
                    Image(systemName: "chevron.down")
                        .playerIconButton()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Minimize")

                Spacer(minLength: 8)

                PlayerButtonGroup {
                    PlayerTopButtons(onInteraction: bump)
                }
            }
        }
    }
}

// MARK: - Shared pieces

extension View {
    /// Fades instead of removing, so a menu opened from the controls survives auto-hide (idle while playing)
    func playerControlsVisibility(showControls: Binding<Bool>, isLocked: Bool, interactions: Int) -> some View {
        modifier(PlayerControlsVisibility(showControls: showControls, isLocked: isLocked, interactions: interactions))
    }
}

private struct PlayerControlsVisibility: ViewModifier {
    @Binding var showControls: Bool
    let isLocked: Bool
    let interactions: Int

    @Environment(TopiPlayerManager.self) private var playerManager

    private var hasStream: Bool { playerManager.streamTarget != nil }
    private var isVisible: Bool { !hasStream || (showControls && !isLocked) }

    private var isPlaying: Bool { playerManager.player.state.isPlaying }

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
            .animation(.easeInOut(duration: 0.2), value: isVisible)
            // Controls sit on video, so they're dark in light mode too
            .environment(\.colorScheme, .dark)
            .task(id: AutoHide(
                isVisible: isVisible,
                isPlaying: isPlaying,
                isScrubbing: playerManager.isScrubbing,
                interactions: interactions
            )) {
                // A long scrub keeps the controls up; the countdown restarts on release
                guard hasStream, isVisible, isPlaying, !playerManager.isScrubbing else { return }
                try? await Task.sleep(for: .seconds(3.5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { showControls = false }
            }
    }

    private struct AutoHide: Hashable {
        let isVisible: Bool
        let isPlaying: Bool
        let isScrubbing: Bool
        let interactions: Int
    }
}

/// AirPlay, captions and the settings gear in both players; no PiP button, leaving the app starts it
struct PlayerTopButtons<MenuTop: View, MenuBottom: View>: View {
    var onInteraction: () -> Void = {}
    /// Items added to the top of the gear's menu
    @ViewBuilder var menuTop: MenuTop
    /// Sections added to the end of the gear's menu
    @ViewBuilder var menuBottom: MenuBottom

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        AirPlayRoutePicker()
            .playerIconButton()
            .accessibilityLabel("AirPlay")

        if playerManager.streamTarget != nil, !playerManager.captionTracks.isEmpty {
            PlayerCaptionsMenu(onInteraction: onInteraction) {
                Image(systemName: playerManager.selectedCaptionTrack == nil
                      ? "captions.bubble"
                      : "captions.bubble.fill")
                    .playerIconButton()
            }
            .accessibilityLabel("Captions")
        }

        PlayerSettingsMenu(onInteraction: onInteraction) { menuTop } bottom: { menuBottom }
    }
}

extension PlayerTopButtons where MenuTop == EmptyView, MenuBottom == EmptyView {
    init(onInteraction: @escaping () -> Void = {}) {
        self.init(onInteraction: onInteraction) { EmptyView() } menuBottom: { EmptyView() }
    }
}

/// Previous, play / pause and next; they fade while scrubbing so the seek preview has room
struct PlayerTransportControls: View {
    var playSize: CGFloat = 62
    var spacing: CGFloat = 48
    var onInteraction: () -> Void = {}

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        HStack(spacing: spacing) {
            skipButton("backward.end.fill", label: "Previous video", isEnabled: playerManager.hasPreviousVideo) {
                playerManager.playPreviousVideo()
            }
            PlayPauseButton(size: playSize, onInteraction: onInteraction)
            skipButton("forward.end.fill", label: "Next video", isEnabled: playerManager.hasNextVideo) {
                playerManager.playNextVideo()
            }
        }
        .opacity(playerManager.isScrubbing ? 0 : 1)
        .allowsHitTesting(!playerManager.isScrubbing)
        .animation(.easeOut(duration: 0.15), value: playerManager.isScrubbing)
    }

    private func skipButton(
        _ systemImage: String,
        label: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            onInteraction()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: playSize * 0.33, weight: .semibold))
                .foregroundStyle(.white)
                .playerGlyphShadow()
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

/// The seek bar under the time and chapter (or live badge), with `accessory` at the end of that row
struct PlayerTimeline<Accessory: View>: View {
    let video: YouTubeVideo
    var onInteraction: () -> Void = {}
    @ViewBuilder let accessory: Accessory

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        if video.isLive, let rewind = playerManager.liveRewind {
            LiveSeekBar(rewind: rewind, onInteraction: onInteraction) { accessory }
        } else if video.isLive {
            HStack(spacing: 8) {
                LiveBadge()
                Spacer(minLength: 8)
                accessory
            }
            .padding(.bottom, 10)
        } else if playerManager.player.durationSeconds > 0 {
            PlayerSeekBar(
                player: playerManager.player,
                chapters: playerManager.chapters,
                segments: playerManager.sponsorSegments,
                storyboard: playerManager.storyboard,
                onSeek: { seconds in
                    onInteraction()
                    playerManager.seek(to: seconds)
                },
                onScrubbingChanged: { playerManager.isScrubbing = $0 },
                accessory: { accessory }
            )
            .padding(.horizontal, 4)
        } else {
            HStack(spacing: 8) {
                Spacer()
                accessory
            }
            .padding(.bottom, 10)
        }
    }
}

/// The speed, while it isn't normal
struct PlayerSpeedBadge: View {
    @State private var settings = TopiSettings.shared

    var body: some View {
        if abs(settings.playbackSpeed - 1) > 0.01 {
            let label = TopiPlaybackSpeed.label(for: settings.playbackSpeed)
            Text(label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(.white.opacity(0.2), in: Capsule())
                .accessibilityLabel("Speed \(label)")
        }
    }
}

/// Enters fullscreen or leaves it, from the same corner in both players
struct PlayerFullscreenButton: View {
    let isFullscreen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .playerGlyphShadow()
                // Apple's minimum width; kept short so the time row stays low
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFullscreen ? "Exit fullscreen" : "Fullscreen")
    }
}

/// Dims the picture so white controls read over any frame
struct PlayerScrim: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .center)
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Before the stream starts: a spinner, or why it failed and a retry
struct PlayerStreamStatus: View {
    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        if let errorMessage = playerManager.streamError, !playerManager.isLoadingStream {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2)
                Text(errorMessage)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Button("Try Again") {
                    playerManager.retryCurrent()
                }
                .buttonStyle(.glassProminent)
                .tint(TopiTheme.accent)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 32)
            .padding(.top, 40)
        } else {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
        }
    }
}

/// The bare play / pause button, a spinner while buffering
struct PlayPauseButton: View {
    let size: CGFloat
    var onInteraction: () -> Void = {}

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        let isPlaying = playerManager.player.state.isPlaying
        Button {
            onInteraction()
            playerManager.togglePlayPause()
        } label: {
            Group {
                if playerManager.player.state.isWaiting {
                    ProgressView()
                        .controlSize(size > 50 ? .large : .regular)
                        .tint(.white)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(.white)
            .playerGlyphShadow()
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

// MARK: - Fullscreen suggestions

/// Related videos beside the fullscreen video, so the next one is a tap
/// away without leaving fullscreen.
struct FullscreenSuggestionsPanel: View {
    let onClose: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        let relatedVideos = playerManager.visibleRelatedVideos
        VStack(spacing: 0) {
            HStack {
                Text("Up next")
                    .font(.system(size: 17, weight: .bold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide suggestions")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(relatedVideos, id: \.videoId) { related in
                        Button {
                            playerManager.playNow(related)
                        } label: {
                            CompactVideoRow(video: related, thumbnailWidth: 132)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if related.videoId == relatedVideos.last?.videoId {
                                Task { await playerManager.loadMoreRelated() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.primary)
        .background(TopiTheme.background)
        .environment(\.colorScheme, .dark)
    }
}
