//
//  PlayerOptionsMenu.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The player's one gear: settings submenus naming their current value, then toggles; fullscreen adds its own
struct PlayerSettingsMenu<Top: View, Bottom: View>: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    /// Called on every choice, so the controls stay up while the menu is used.
    var onInteraction: () -> Void = {}
    /// Items above the settings
    @ViewBuilder var top: Top
    /// Sections below the settings
    @ViewBuilder var bottom: Bottom

    private static var sleepMinutes: [Int] { [15, 30, 45, 60] }

    var body: some View {
        Menu {
            top

            Section {
                PlayerQualityMenu(onInteraction: onInteraction)
                if playerManager.audioTracks.count > 1 {
                    PlayerAudioTrackMenu(onInteraction: onInteraction)
                }
                if playerManager.currentVideo?.isLive != true {
                    PlayerSpeedMenu(onInteraction: onInteraction)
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
                    get: { playerManager.isLooping },
                    set: { playerManager.setLooping($0); onInteraction() }
                )) {
                    Label("Loop video", systemImage: "repeat")
                }
                .disabled(playerManager.currentVideo?.isLive == true)

                Toggle(isOn: Binding(
                    get: { settings.autoplayNext },
                    set: { settings.autoplayNext = $0; onInteraction() }
                )) {
                    Label("Autoplay next", systemImage: "play.square.stack")
                }

                Toggle(isOn: Binding(
                    get: { settings.steadyVolume },
                    set: { playerManager.setSteadyVolume($0); onInteraction() }
                )) {
                    Label("Steady volume", systemImage: "speaker.wave.2")
                }
            }

            Section {
                Toggle(isOn: Binding(
                    get: { playerManager.isShowingStats },
                    set: { isOn in
                        withAnimation(.easeInOut(duration: 0.2)) { playerManager.isShowingStats = isOn }
                        onInteraction()
                    }
                )) {
                    Label("Stats for nerds", systemImage: "chart.bar.xaxis")
                }
            }

            bottom
        } label: {
            Image(systemName: playerManager.sleepTimer == nil ? "gearshape.fill" : "moon.zzz.fill")
                .contentTransition(.symbolEffect(.replace))
                .playerIconButton()
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Settings")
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

extension PlayerSettingsMenu where Top == EmptyView, Bottom == EmptyView {
    init(onInteraction: @escaping () -> Void = {}) {
        self.init(onInteraction: onInteraction) { EmptyView() } bottom: { EmptyView() }
    }
}

/// The quality choices with the chosen one ticked; a change reloads the stream where it is
struct PlayerQualityMenu: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    var onInteraction: () -> Void = {}

    var body: some View {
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
}

/// The video's audio languages with the playing one ticked; a change reloads the stream where it is
struct PlayerAudioTrackMenu: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    var onInteraction: () -> Void = {}

    var body: some View {
        Menu {
            Picker("Audio Track", selection: Binding(
                get: { playerManager.currentAudioTrack?.id },
                set: { id in
                    guard let track = playerManager.audioTracks.first(where: { $0.id == id }) else { return }
                    playerManager.selectAudioTrack(track)
                    onInteraction()
                }
            )) {
                ForEach(playerManager.audioTracks) { track in
                    Text(Self.title(for: track)).tag(Optional(track.id))
                }
            }
        } label: {
            Label("Audio Track", systemImage: "waveform")
            Text(playerManager.currentAudioTrack.map(Self.title(for:)) ?? "Original")
        }
    }

    /// YouTube's own label, else the language's name with what kind of track it is
    nonisolated static func title(for track: AudioTrack) -> String {
        if let name = track.displayName, !name.isEmpty { return name }
        let language = Locale.current.localizedString(forIdentifier: track.languageCode) ?? track.languageCode
        switch track.kind {
        case .original: return "\(language) (original)"
        case .autoDubbed: return "\(language) (auto-dubbed)"
        case .descriptive: return "\(language) (audio description)"
        default: return language
        }
    }
}

/// The speeds with the chosen one ticked
struct PlayerSpeedMenu: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    var onInteraction: () -> Void = {}

    var body: some View {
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

/// Round glass buttons on the video, or plain ones inside a `PlayerButtonGroup`, which draws one capsule
struct PlayerIconButtonModifier: ViewModifier {
    var size: CGFloat = 38

    @Environment(\.playerIconsGrouped) private var isGrouped

    @ViewBuilder
    func body(content: Content) -> some View {
        let icon = content
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
        if isGrouped {
            icon
                .frame(width: size + 4, height: size)
                .contentShape(Rectangle())
        } else {
            icon
                .frame(width: size, height: size)
                .contentShape(Circle())
                .glassEffect(.topiPlayer.interactive(), in: .circle)
                .environment(\.colorScheme, .dark)
        }
    }
}

extension View {
    func playerIconButton(size: CGFloat = 38) -> some View {
        modifier(PlayerIconButtonModifier(size: size))
    }

    /// Keeps a bare white glyph readable over bright video
    func playerGlyphShadow() -> some View {
        shadow(color: .black.opacity(0.45), radius: 4)
    }
}

extension EnvironmentValues {
    /// Inside a `PlayerButtonGroup`, where buttons drop their own circle
    @Entry var playerIconsGrouped = false
}

/// Player buttons sharing one glass capsule, so related ones read as a single control
struct PlayerButtonGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 4)
        .glassEffect(.topiPlayer.interactive(), in: .capsule)
        .environment(\.playerIconsGrouped, true)
        .environment(\.colorScheme, .dark)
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
