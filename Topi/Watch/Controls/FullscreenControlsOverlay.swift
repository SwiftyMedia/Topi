//
//  FullscreenControlsOverlay.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import Photos
import SwiftUI
import SwiftyTube

/// The portrait controls spread out for fullscreen; saving, sharing, screenshot and lock are in the menu
struct FullscreenControlsOverlay: View {
    let video: YouTubeVideo
    @Binding var showControls: Bool
    @Binding var isLocked: Bool
    @Binding var fullscreenPanel: FullscreenPanel?
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    /// Bumped by every button, which restarts the auto-hide countdown
    @State private var interactions = 0
    @State private var showPlaylistPicker = false
    @State private var timedLink: SharedLink?
    @State private var isTakingScreenshot = false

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
                        bottomButtons
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 4)

            if hasStream {
                PlayerTransportControls(playSize: 68, spacing: 72, onInteraction: bump)
            } else {
                PlayerStreamStatus()
            }
        }
        .playerControlsVisibility(showControls: $showControls, isLocked: isLocked, interactions: interactions)
        .sheet(isPresented: $showPlaylistPicker) {
            PlaylistPickerSheet(video: video)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .shareSheet(for: $timedLink)
    }

    private func bump() {
        interactions += 1
    }

    // MARK: - Top

    private var topBar: some View {
        // The row's glass drawn together; no spacing, so neighbours never blend
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    bump()
                    onSetFullscreen(false)
                } label: {
                    Image(systemName: "chevron.down")
                        .playerIconButton()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Exit fullscreen")

                VStack(alignment: .leading, spacing: 1) {
                    VideoTitleText(video: video)
                        .font(.system(size: 16, weight: .semibold))
                    if let channel = video.channelTitle, !channel.isEmpty {
                        Text(channel)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .lineLimit(1)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 3)

                Spacer(minLength: 16)

                PlayerButtonGroup {
                    PlayerTopButtons(onInteraction: bump) { menuActions } menuBottom: { lockSection }
                }
            }
        }
    }

    // MARK: - Bottom

    private var bottomButtons: some View {
        // The row's glass drawn together; no spacing, so the pill and the group stay apart
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 10) {
                if !video.isLive {
                    PlayerSpeedBadge()
                }

                LikeDislikePill(
                    video: video,
                    likeCountText: playerManager.likeCountText,
                    onVideo: true,
                    showsCounts: false,
                    onInteraction: bump,
                    onSignIn: signInOutsideFullscreen
                )

                PlayerButtonGroup {
                    if playerManager.liveChat != nil {
                        panelButton(.chat, systemImage: "bubble.left.and.bubble.right", label: "Chat")
                    }
                    if !video.isLive || playerManager.liveChat == nil {
                        panelButton(.comments, systemImage: "text.bubble", label: "Comments")
                    }
                    if !playerManager.visibleRelatedVideos.isEmpty {
                        panelButton(.suggestions, systemImage: "rectangle.stack", label: "Up next")
                    }
                }

                PlayerFullscreenButton(isFullscreen: true) {
                    bump()
                    onSetFullscreen(false)
                }
            }
        }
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

    // MARK: - Settings menu

    /// Saving, sharing and screenshot as one icon row above the settings, to keep the menu short in landscape
    private var menuActions: some View {
        ControlGroup {
            Button {
                bump()
                showPlaylistPicker = true
            } label: {
                Label("Save to Playlist", systemImage: "bookmark")
            }
            Menu {
                ShareMenuItems(video: video) { timedLink = SharedLink(url: $0) }
            } label: {
                Label("Share", systemImage: "arrowshape.turn.up.right")
            }
            Button(action: takeScreenshot) {
                Label("Save Screenshot", systemImage: "camera")
            }
            .disabled(!canTakeScreenshot)
        }
        // Palette shows icons alone; VoiceOver still reads the titles
        .controlGroupStyle(.palette)
    }

    private var lockSection: some View {
        Section {
            Button(action: lock) {
                Label("Lock Controls", systemImage: "lock")
            }
        }
    }

    /// Sign-in can't show over fullscreen, so fullscreen steps aside first
    private func signInOutsideFullscreen() {
        FullscreenPlayerPresenter.whenDismissed { session.requestSignIn() }
        onSetFullscreen(false)
    }

    /// Hides everything; a tap brings back only the unlock button
    private func lock() {
        TopiHaptics.selection()
        withAnimation(.easeInOut(duration: 0.2)) {
            isLocked = true
            showControls = false
        }
        ToastCenter.shared.show("Locked. Tap to unlock", systemImage: "lock.fill")
    }

    /// mpv has the picture: not while AVPlayer does, or with sound alone
    private var canTakeScreenshot: Bool {
        playerManager.player.standIn == nil && !playerManager.isAudioOnly && !isTakingScreenshot
    }

    private func takeScreenshot() {
        bump()
        isTakingScreenshot = true
        let url = FileManager.default.temporaryDirectory
            .appending(path: "Topi screenshot \(UUID().uuidString).jpg")
        Task {
            defer {
                isTakingScreenshot = false
                try? FileManager.default.removeItem(at: url)
            }
            guard await playerManager.player.saveScreenshot(to: url) else {
                ToastCenter.shared.show("Couldn’t take a screenshot", systemImage: "exclamationmark.circle")
                return
            }
            let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard access == .authorized || access == .limited else {
                ToastCenter.shared.show("Allow Topi to add photos in Settings", systemImage: "photo")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetCreationRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
                TopiHaptics.selection()
                ToastCenter.shared.show("Screenshot saved to Photos", systemImage: "camera")
            } catch {
                ToastCenter.shared.show("Couldn’t save the screenshot", systemImage: "exclamationmark.circle")
            }
        }
    }
}
