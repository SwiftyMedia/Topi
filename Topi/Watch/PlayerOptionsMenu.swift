//
//  PlayerOptionsMenu.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The player's gear: sleep timer and audio only.
struct PlayerOptionsMenu: View {
    @Environment(TopiPlayerManager.self) private var playerManager

    private static let sleepMinutes = [15, 30, 45, 60]

    var body: some View {
        Menu {
            Section(sleepTimerTitle) {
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
            }

            Section {
                Toggle(isOn: Binding(
                    get: { playerManager.isAudioOnly },
                    set: { playerManager.setAudioOnly($0) }
                )) {
                    Label("Audio only", systemImage: "headphones")
                }
                .disabled(playerManager.currentVideo?.isLive == true)
            }
        } label: {
            Image(systemName: playerManager.sleepTimer == nil ? "gearshape" : "moon.zzz.fill")
                .font(.subheadline.weight(.semibold))
                .frame(width: 34, height: 34)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Playback options")
    }

    /// "Sleep timer", or what it's set to.
    private var sleepTimerTitle: String {
        switch playerManager.sleepTimer {
        case .minutes(_, let date):
            let minutes = max(Int((date.timeIntervalSinceNow / 60).rounded(.up)), 1)
            return "Sleep timer: pauses in \(minutes) min"
        case .endOfVideo:
            return "Sleep timer: pauses at the end"
        case nil:
            return "Sleep timer"
        }
    }

    private func isSet(_ minutes: Int) -> Bool {
        if case .minutes(minutes, _) = playerManager.sleepTimer { return true }
        return false
    }

    private func sleepButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isSelected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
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
