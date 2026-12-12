//
//  PlaybackSettingsPages.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI

/// Quality, speed, skipping and what happens between videos.
struct PlaybackSettingsPage: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared

    var body: some View {
        List {
            Section {
                Picker("Wi‑Fi", selection: $settings.wifiQuality) {
                    ForEach(TopiVideoQuality.allCases) { quality in
                        Text(quality.rawValue).tag(quality)
                    }
                }
                Picker("Mobile Data", selection: $settings.cellularQuality) {
                    ForEach(TopiVideoQuality.allCases) { quality in
                        Text(quality.rawValue).tag(quality)
                    }
                }
            } header: {
                Text("Video Quality")
            } footer: {
                Text("Mobile data includes personal hotspots. Changing the quality in the player changes it for the connection you're on.")
            }

            Section {
                Picker("Default Speed", selection: speed) {
                    ForEach(TopiPlaybackSpeed.allCases) { option in
                        Text(option == .normal ? "Normal" : option.label).tag(option)
                    }
                }
                Picker("Double-Tap to Skip", selection: $settings.skipSeconds) {
                    ForEach(TopiSettings.skipChoices, id: \.self) { seconds in
                        Text("\(seconds) seconds").tag(seconds)
                    }
                }
            } footer: {
                Text("The skip length also applies to the skip buttons on the Lock Screen and headphones.")
            }

            Section {
                Toggle("Autoplay Next Video", isOn: $settings.autoplayNext)
                Toggle("Resume Where You Left Off", isOn: $settings.resumePlayback)
            } footer: {
                Text("When resuming is off, videos always start from the beginning.")
            }

            Section {
                Toggle("Steady Volume", isOn: $settings.steadyVolume)
            } footer: {
                Text("Turns down videos that are louder than most, so the volume stays about the same from one video to the next.")
            }

            Section {
                Toggle("Dubbed Audio", isOn: $settings.dubbedAudio)
            } footer: {
                Text(
                    "Plays a dub in your language when a video has one, instead of its original audio. "
                        + "You can switch tracks from the player's settings."
                )
            }

            Section {
                Toggle("Remember Audio Only", isOn: $settings.rememberAudioOnly)
            } footer: {
                Text("Keeps audio only on for the next video, and the next time you open Topi, once you've turned it on in the player.")
            }
        }
        .navigationTitle("Playback")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.steadyVolume) {
            playerManager.applySteadyVolume()
        }
        .onChange(of: settings.rememberAudioOnly) { _, isOn in
            if !isOn {
                settings.lastAudioOnly = false
            }
        }
    }

    /// The saved speed may be one the picker doesn't list (it was set
    /// before); it shows as Normal until something is picked.
    private var speed: Binding<TopiPlaybackSpeed> {
        Binding {
            TopiPlaybackSpeed(rawValue: settings.playbackSpeed) ?? .normal
        } set: {
            settings.playbackSpeed = $0.rawValue
        }
    }
}

/// Captions on by default, and in which language.
struct CaptionsSettingsPage: View {
    @State private var settings = TopiSettings.shared

    /// Languages offered first; YouTube has captions in many more, which
    /// the device language covers.
    private static let languages = [
        "ar", "bn", "cs", "da", "de", "el", "en", "es", "fi", "fr", "he", "hi", "hu", "id", "it", "ja",
        "ko", "nl", "no", "pl", "pt", "ro", "ru", "sv", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"
    ]

    var body: some View {
        List {
            Section {
                Toggle("Show Captions", isOn: $settings.captionsOn)
            } footer: {
                Text(
                    "Turns captions on when a video has them in your language. Otherwise the creator's own "
                        + "captions are shown, if there are any. You can still change them in the player."
                )
            }

            Section {
                Picker("Language", selection: $settings.captionLanguage) {
                    Text("Device Language (\(Self.name(for: deviceLanguage)))").tag(String?.none)
                    ForEach(sortedLanguages, id: \.self) { code in
                        Text(Self.name(for: code)).tag(Optional(code))
                    }
                }
                .pickerStyle(.navigationLink)
            }
            .disabled(!settings.captionsOn)
        }
        .navigationTitle("Captions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var deviceLanguage: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    private var sortedLanguages: [String] {
        Self.languages.sorted { Self.name(for: $0) < Self.name(for: $1) }
    }

    private static func name(for code: String) -> String {
        Locale.current.localizedString(forIdentifier: code)?.capitalized(with: .current) ?? code
    }
}

/// What Home, Subscriptions and Search show.
struct FeedSettingsPage: View {
    @State private var settings = TopiSettings.shared

    var body: some View {
        List {
            Section {
                Picker("Open Topi On", selection: $settings.startTab) {
                    ForEach(startTabs) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
            } footer: {
                Text("The tab Topi shows when it starts.")
            }

            Section {
                Toggle("Hide Shorts", isOn: $settings.hideShorts)
            } footer: {
                Text("Removes the Shorts tab, and Shorts in Home, Subscriptions, Search, related videos and on channels.")
            }

            Section {
                Toggle("Hide Live Streams", isOn: $settings.hideLive)
            } footer: {
                Text("Leaves live streams and premieres out of Home and Subscriptions.")
            }

            Section {
                NavigationLink {
                    BlockedContentPage()
                } label: {
                    LabeledContent("Blocked Channels and Words", value: blockedSummary)
                }
            } footer: {
                Text("Hidden everywhere: Home, Subscriptions, Search, related videos and Shorts. Kept on this device only.")
            }

            Section {
                Picker("Watched Videos", selection: $settings.watchedVideos) {
                    ForEach(TopiWatchedVideos.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } footer: {
                Text("Videos you've watched at least 90% of, in Home and Subscriptions.")
            }

            Section {
                NavigationLink {
                    RegionPickerPage()
                } label: {
                    LabeledContent("Region", value: RegionPickerPage.name(for: settings.effectiveRegion))
                }
            } footer: {
                Text(
                    "The country YouTube picks trending videos, recommendations and search results for. "
                        + "Pull to refresh a feed to see the change. YouTube's own text stays in English, "
                        + "which Topi needs to read its pages."
                )
            }
        }
        .navigationTitle("Feed")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Shorts can't be the start tab while they're hidden
    private var startTabs: [AppTab] {
        AppTab.allCases.filter { !(settings.hideShorts && $0 == .shorts) }
    }

    private var blockedSummary: String {
        let count = ContentFilter.shared.channels.count + ContentFilter.shared.keywords.count
        return count == 0 ? "None" : "\(count)"
    }
}

/// Every country, searchable, with the device's region first.
struct RegionPickerPage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = TopiSettings.shared
    @State private var search = ""

    private static let regions: [String] = Locale.Region.isoRegions
        .map(\.identifier)
        .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
        .sorted { name(for: $0) < name(for: $1) }

    var body: some View {
        List {
            if search.isEmpty {
                Section {
                    row(title: "Automatic (\(Self.name(for: deviceRegion)))", code: nil)
                } footer: {
                    Text("Follows the region set on this device.")
                }
            }
            Section {
                ForEach(filteredRegions, id: \.self) { code in
                    row(title: Self.name(for: code), code: code)
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle("Region")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var deviceRegion: String {
        Locale.current.region?.identifier ?? "US"
    }

    private var filteredRegions: [String] {
        guard !search.isEmpty else { return Self.regions }
        return Self.regions.filter { Self.name(for: $0).localizedCaseInsensitiveContains(search) }
    }

    private func row(title: String, code: String?) -> some View {
        Button {
            settings.region = code
            dismiss()
        } label: {
            HStack {
                Text(title)
                    .foregroundStyle(Color.primary)
                Spacer()
                if settings.region == code {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(TopiTheme.accent)
                }
            }
        }
    }

    static func name(for code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
}
