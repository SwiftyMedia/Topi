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
    case suggestions
}

/// The controls over the video:
/// - top: minimize (or the title in fullscreen), then AirPlay, picture in
///   picture, captions, the settings gear and, in fullscreen, the lock;
/// - middle: previous, play / pause, next;
/// - bottom: time and chapter, the quality chip, fullscreen, the seek bar.
///
/// They fade out rather than leave, so a menu opened from them stays open
/// when they auto-hide.
struct PlayerControlsOverlay: View {
    let video: YouTubeVideo
    @Binding var showControls: Bool
    @Binding var isLocked: Bool
    @Binding var fullscreenPanel: FullscreenPanel?
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    /// Bumped by every button, which restarts the auto-hide countdown.
    @State private var interactions = 0

    private var isFullscreen: Bool { playerManager.isFullscreen }
    private var hasStream: Bool { playerManager.streamTarget != nil }
    private var isVisible: Bool { !hasStream || (showControls && !isLocked) }

    var body: some View {
        ZStack {
            if hasStream {
                scrim
            }

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if hasStream {
                    bottomBar
                }
            }
            .padding(.horizontal, isFullscreen ? 20 : 10)
            .padding(.top, isFullscreen ? 12 : 8)
            .padding(.bottom, isFullscreen ? 8 : 0)

            centre
        }
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .animation(.easeInOut(duration: 0.2), value: isVisible)
        .task(id: AutoHide(isVisible: isVisible, isPlaying: isPlaying, interactions: interactions)) {
            guard hasStream, isVisible, isPlaying else { return }
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { showControls = false }
        }
    }

    private struct AutoHide: Hashable {
        let isVisible: Bool
        let isPlaying: Bool
        let interactions: Int
    }

    private func bump() {
        interactions += 1
    }

    /// Dims the picture so white controls read over any frame.
    private var scrim: some View {
        ZStack {
            Color.black.opacity(0.28)
            LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .center)
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Top

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                bump()
                if isFullscreen {
                    onSetFullscreen(false)
                } else {
                    onCollapse()
                }
            } label: {
                Image(systemName: "chevron.down")
                    .playerIconButton()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFullscreen ? "Exit fullscreen" : "Minimize")

            if isFullscreen {
                titleBlock
            }

            Spacer(minLength: 8)

            if isFullscreen, playerManager.liveChat != nil {
                panelButton(.chat, systemImage: "bubble.left.and.bubble.right", label: "Chat")
            }
            if isFullscreen, !playerManager.relatedVideos.isEmpty {
                panelButton(.suggestions, systemImage: "rectangle.stack", label: "Suggestions")
            }

            AirPlayRoutePicker()
                .frame(width: 38, height: 38)
                .glassEffect(.regular, in: .circle)
                .accessibilityLabel("AirPlay")

            if playerManager.handoff.supportsPictureInPicture {
                pictureInPictureButton
            }

            if hasStream, !playerManager.captionTracks.isEmpty {
                PlayerCaptionsMenu(onInteraction: bump) {
                    Image(systemName: playerManager.selectedCaptionTrack == nil
                          ? "captions.bubble"
                          : "captions.bubble.fill")
                        .playerIconButton()
                }
                .accessibilityLabel("Captions")
            }

            PlayerSettingsMenu(onInteraction: bump)

            if isFullscreen, hasStream {
                Button {
                    TopiHaptics.selection()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isLocked = true
                        showControls = false
                    }
                } label: {
                    Image(systemName: "lock.fill")
                        .playerIconButton()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lock controls")
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(video.title.isEmpty ? "Untitled video" : video.title)
                .font(.system(size: 16, weight: .semibold))
            if let channel = video.channelTitle, !channel.isEmpty {
                Text(channel)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 3)
        .padding(.leading, 4)
    }

    private func panelButton(_ panel: FullscreenPanel, systemImage: String, label: String) -> some View {
        let isOpen = fullscreenPanel == panel
        return Button {
            bump()
            withAnimation(.easeInOut(duration: 0.25)) {
                fullscreenPanel = isOpen ? nil : panel
            }
        } label: {
            Image(systemName: isOpen ? "\(systemImage).fill" : systemImage)
                .playerIconButton()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOpen ? "Hide \(label.lowercased())" : "Show \(label.lowercased())")
    }

    private var pictureInPictureButton: some View {
        let handoff = playerManager.handoff
        return Button {
            bump()
            playerManager.togglePictureInPicture()
        } label: {
            Group {
                if handoff.preparing == .pictureInPicture {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: handoff.isPictureInPictureActive ? "pip.exit" : "pip.enter")
                }
            }
            .playerIconButton()
        }
        .buttonStyle(.plain)
        .disabled(!handoff.isPictureInPictureActive && !playerManager.canStartPictureInPicture)
        .accessibilityLabel(handoff.isPictureInPictureActive ? "Stop picture in picture" : "Picture in picture")
    }

    // MARK: - Middle

    @ViewBuilder
    private var centre: some View {
        if hasStream {
            HStack(spacing: isFullscreen ? 72 : 48) {
                transportButton(
                    "backward.end.fill",
                    label: "Previous video",
                    isEnabled: playerManager.hasPreviousVideo
                ) {
                    playerManager.playPreviousVideo()
                }
                playPauseButton
                transportButton(
                    "forward.end.fill",
                    label: "Next video",
                    isEnabled: playerManager.hasNextVideo
                ) {
                    playerManager.playNextVideo()
                }
            }
        } else if let errorMessage = playerManager.streamError, !playerManager.isLoadingStream {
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

    private var playPauseButton: some View {
        let size: CGFloat = isFullscreen ? 76 : 62
        return Button {
            bump()
            playerManager.togglePlayPause()
        } label: {
            Group {
                if isBuffering {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: isFullscreen ? 32 : 26, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .glassEffect(.regular, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }

    private func transportButton(
        _ systemImage: String,
        label: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            bump()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: isFullscreen ? 24 : 20, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 4)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    // MARK: - Bottom

    @ViewBuilder
    private var bottomBar: some View {
        if video.isLive {
            HStack(spacing: 8) {
                LiveBadge()
                Spacer(minLength: 8)
                bottomAccessories
            }
            .padding(.bottom, 10)
        } else if playerManager.player.durationSeconds > 0 {
            PlayerSeekBar(
                player: playerManager.player,
                chapters: playerManager.chapters,
                onSeek: { seconds in
                    bump()
                    playerManager.seek(to: seconds)
                },
                accessory: { bottomAccessories }
            )
            .padding(.horizontal, isFullscreen ? 0 : 4)
        } else {
            HStack {
                Spacer()
                bottomAccessories
            }
            .padding(.bottom, 10)
        }
    }

    private var bottomAccessories: some View {
        HStack(spacing: 6) {
            if abs(settings.playbackSpeed - 1) > 0.01, !video.isLive {
                Text(TopiPlaybackSpeed.label(for: settings.playbackSpeed))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(.white.opacity(0.2), in: Capsule())
                    .accessibilityLabel("Speed \(TopiPlaybackSpeed.label(for: settings.playbackSpeed))")
            }

            qualityChip

            Button {
                bump()
                onSetFullscreen(!isFullscreen)
            } label: {
                Image(systemName: isFullscreen
                      ? "arrow.down.right.and.arrow.up.left"
                      : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .frame(width: 36, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isFullscreen ? "Exit fullscreen" : "Fullscreen")
        }
    }

    /// The current quality, one tap from changing it.
    private var qualityChip: some View {
        Menu {
            Picker("Quality", selection: Binding(
                get: { settings.videoQuality },
                set: { quality in
                    bump()
                    guard quality != settings.videoQuality else { return }
                    settings.videoQuality = quality
                    playerManager.reloadStreamAtCurrentPosition()
                }
            )) {
                ForEach(TopiVideoQuality.allCases.reversed()) { option in
                    Text(option.rawValue).tag(option)
                }
            }
        } label: {
            Text(settings.videoQuality.rawValue)
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .overlay(Capsule().strokeBorder(.white.opacity(0.8), lineWidth: 1.2))
                .padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Quality \(settings.videoQuality.rawValue)")
    }

    // MARK: - State

    private var isPlaying: Bool {
        if case .playing = playerManager.player.state { return true }
        return false
    }

    private var isBuffering: Bool {
        switch playerManager.player.state {
        case .buffering, .loading: return true
        default: return false
        }
    }
}

// MARK: - Fullscreen suggestions

/// Related videos beside the fullscreen video, so the next one is a tap
/// away without leaving fullscreen.
struct FullscreenSuggestionsPanel: View {
    let onClose: () -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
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
                    ForEach(playerManager.relatedVideos, id: \.videoId) { related in
                        Button {
                            playerManager.playNow(related)
                        } label: {
                            CompactVideoRow(video: related, thumbnailWidth: 132)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if related.videoId == playerManager.relatedVideos.last?.videoId {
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
