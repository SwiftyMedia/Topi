//
//  PlayerOptionsMenu.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The player's one gear: quality, speed, captions, sleep timer, audio only
/// and autoplay, each a submenu that names its current setting.
struct PlayerSettingsMenu: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    /// Called on every choice, so the controls stay up while the menu is used.
    var onInteraction: () -> Void = {}

    private static let sleepMinutes = [15, 30, 45, 60]

    var body: some View {
        Menu {
            Section {
                qualityMenu
                if playerManager.currentVideo?.isLive != true {
                    speedMenu
                }
                if !playerManager.captionTracks.isEmpty {
                    PlayerCaptionsMenu(onInteraction: onInteraction) {
                        Label("Captions", systemImage: "captions.bubble")
                        Text(captionsSummary)
                    }
                }
                sleepTimerMenu
            }

            Section {
                Toggle(isOn: Binding(
                    get: { playerManager.isAudioOnly },
                    set: { playerManager.setAudioOnly($0); onInteraction() }
                )) {
                    Label("Audio only", systemImage: "headphones")
                }
                .disabled(playerManager.currentVideo?.isLive == true)

                Toggle(isOn: Binding(
                    get: { settings.autoplayNext },
                    set: { settings.autoplayNext = $0; onInteraction() }
                )) {
                    Label("Autoplay next", systemImage: "play.square.stack")
                }
            }

            Section {
                Button(role: .destructive) {
                    playerManager.dismissPlayer()
                } label: {
                    Label("Close player", systemImage: "xmark")
                }
            }
        } label: {
            Image(systemName: playerManager.sleepTimer == nil ? "gearshape.fill" : "moon.zzz.fill")
                .contentTransition(.symbolEffect(.replace))
                .playerIconButton()
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Playback settings")
    }

    private var qualityMenu: some View {
        Menu {
            Picker("Quality", selection: Binding(
                get: { settings.videoQuality },
                set: { quality in
                    guard quality != settings.videoQuality else { return }
                    settings.videoQuality = quality
                    playerManager.reloadStreamAtCurrentPosition()
                    onInteraction()
                }
            )) {
                ForEach(TopiVideoQuality.allCases.reversed()) { option in
                    Text(option.rawValue).tag(option)
                }
            }
        } label: {
            Label("Quality", systemImage: "slider.horizontal.3")
            Text(settings.videoQuality.rawValue)
        }
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: Binding(
                get: { TopiPlaybackSpeed(rawValue: settings.playbackSpeed) ?? .normal },
                set: { speed in
                    settings.playbackSpeed = speed.rawValue
                    playerManager.applyPlaybackSpeed()
                    onInteraction()
                }
            )) {
                ForEach(TopiPlaybackSpeed.allCases) { option in
                    Text(option == .normal ? "Normal" : option.label).tag(option)
                }
            }
        } label: {
            Label("Speed", systemImage: "gauge.with.dots.needle.67percent")
            Text(abs(settings.playbackSpeed - 1) < 0.01 ? "Normal" : TopiPlaybackSpeed.label(for: settings.playbackSpeed))
        }
    }

    private var sleepTimerMenu: some View {
        Menu {
            sleepButton("Off", isSelected: playerManager.sleepTimer == nil) {
                playerManager.setSleepTimer(nil)
            }
            ForEach(Self.sleepMinutes, id: \.self) { minutes in
                sleepButton(minutes == 60 ? "1 hour" : "\(minutes) minutes", isSelected: isSet(minutes)) {
                    playerManager.setSleepTimer(minutes: minutes)
                }
            }
            sleepButton("End of video", isSelected: playerManager.sleepTimer == .endOfVideo) {
                playerManager.setSleepTimer(.endOfVideo)
            }
        } label: {
            Label("Sleep timer", systemImage: "moon.zzz")
            Text(sleepTimerSummary)
        }
    }

    private var captionsSummary: String {
        guard let track = playerManager.selectedCaptionTrack else { return "Off" }
        return PlayerCaptionsMenu<EmptyView>.title(for: track)
    }

    /// "Off", or what the timer is set to.
    private var sleepTimerSummary: String {
        switch playerManager.sleepTimer {
        case .minutes(_, let date):
            let minutes = max(Int((date.timeIntervalSinceNow / 60).rounded(.up)), 1)
            return "Pauses in \(minutes) min"
        case .endOfVideo:
            return "End of video"
        case nil:
            return "Off"
        }
    }

    private func isSet(_ minutes: Int) -> Bool {
        if case .minutes(minutes, _) = playerManager.sleepTimer { return true }
        return false
    }

    private func sleepButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            onInteraction()
        } label: {
            if isSelected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// Off plus every caption track, with the chosen one ticked.
struct PlayerCaptionsMenu<MenuLabel: View>: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    var onInteraction: () -> Void = {}
    @ViewBuilder let label: MenuLabel

    var body: some View {
        Menu {
            Picker("Captions", selection: Binding(
                get: { playerManager.selectedCaptionTrack },
                set: { track in
                    playerManager.selectCaptionTrack(track)
                    onInteraction()
                }
            )) {
                Text("Off").tag(YouTubeCaptionTrack?.none)
                ForEach(playerManager.captionTracks, id: \.self) { track in
                    Text(Self.title(for: track)).tag(Optional(track))
                }
            }
        } label: {
            label
        }
    }

    static func title(for track: YouTubeCaptionTrack) -> String {
        let name = track.name ?? track.languageCode ?? "Captions"
        return track.isAutoGenerated ? "\(name) (auto)" : name
    }
}

/// The round glass buttons on the video.
struct PlayerIconButtonModifier: ViewModifier {
    var size: CGFloat = 38

    func body(content: Content) -> some View {
        content
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .glassEffect(.regular, in: .circle)
    }
}

extension View {
    func playerIconButton(size: CGFloat = 38) -> some View {
        modifier(PlayerIconButtonModifier(size: size))
    }
}

/// Shown in place of the video while only its audio plays.
struct AudioOnlyArtwork: View {
    let video: YouTubeVideo

    var body: some View {
        ZStack {
            Color.black
            YouTubeVideoThumbnail(
                url: video.thumbnailURL.flatMap(URL.init(string:)),
                placeholder: "music.note"
            )
            .blur(radius: 24)
            .opacity(0.5)
            .clipped()

            // In the band between the top buttons and the scrubber, so the
            // controls never cover it.
            GeometryReader { proxy in
                VStack(spacing: 6) {
                    YouTubeVideoThumbnail(
                        url: video.thumbnailURL.flatMap(URL.init(string:)),
                        placeholder: "music.note"
                    )
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .frame(height: proxy.size.height * 0.3)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    Label("Audio only", systemImage: "headphones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .position(x: proxy.size.width / 2, y: proxy.size.height * 0.36)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playing audio only")
    }
}
