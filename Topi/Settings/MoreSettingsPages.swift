//
//  MoreSettingsPages.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI
import SwiftyTube

/// Watch and search history, here and on YouTube.
struct PrivacySettingsPage: View {
    @Environment(YouTubeAccountSession.self) private var session
    @State private var settings = TopiSettings.shared
    @State private var recentSearches = RecentSearches.shared

    var body: some View {
        List {
            Section {
                Toggle("Pause History", isOn: $settings.isHistoryPaused)
            } footer: {
                Text(
                    "While paused, nothing you watch or search is kept on this device or sent to YouTube: no History, "
                        + "no resume positions, no recent searches, and searches are made signed out. "
                        + "The switches below keep their settings for when you resume."
                )
            }

            Section {
                Toggle("Save Watch History", isOn: $settings.saveWatchHistory)
                    .disabled(settings.isHistoryPaused)
                Button("Clear Watch History", role: .destructive) {
                    session.clearLocalHistory()
                }
                .disabled(session.localHistory.isEmpty)
            } header: {
                Text("On This Device")
            } footer: {
                Text("Keeps the videos you watch in History, in the Library tab.")
            }

            Section {
                Toggle("Send Watch Activity to YouTube", isOn: $settings.sendWatchActivity)
                    .disabled(settings.isHistoryPaused)
            } header: {
                Text("YouTube")
            } footer: {
                Text(
                    "While you're signed in, the videos you watch go into your YouTube history and shape "
                        + "your recommendations, as they would on YouTube."
                )
            }

            Section {
                Toggle("Save Search History", isOn: $settings.saveSearchHistory)
                    .disabled(settings.isHistoryPaused)
                Button("Clear Search History", role: .destructive) {
                    recentSearches.clear()
                }
                .disabled(recentSearches.queries.isEmpty)
            } header: {
                Text("Search")
            } footer: {
                Text("Recent searches are kept on this device only.")
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What Topi keeps on this device, and clearing it.
struct StorageSettingsPage: View {
    @State private var pictureBytes: Int?
    @State private var didClearStreams = false
    @State private var didClearPositions = false

    var body: some View {
        List {
            Section {
                LabeledContent("Pictures") {
                    if let pictureBytes {
                        Text(pictureBytes.formatted(.byteCount(style: .file)))
                    } else {
                        ProgressView()
                    }
                }
                Button("Clear Pictures", role: .destructive) {
                    TopiImages.clear()
                    pictureBytes = 0
                }
                .disabled(pictureBytes ?? 0 == 0)
            } footer: {
                Text("Thumbnails and channel pictures, kept so they show up right away. They load again as needed.")
            }

            Section {
                Button(didClearPositions ? "Resume Positions Cleared" : "Clear Resume Positions", role: .destructive) {
                    PlaybackProgressStore.shared.clear()
                    didClearPositions = true
                }
                .disabled(didClearPositions)
            } footer: {
                Text("Videos start from the beginning again, and lose the red bar showing how much you've watched.")
            }

            Section {
                Button(didClearStreams ? "Stream Links Cleared" : "Clear Stream Links", role: .destructive) {
                    Task {
                        await StreamCache.shared.clear()
                        didClearStreams = true
                    }
                }
                .disabled(didClearStreams)
            } footer: {
                Text("Each video's stream link is kept for a few hours so it starts faster. Clearing them can help if a video won't play.")
            }
        }
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            pictureBytes = await TopiImages.diskUsage()
        }
    }
}

/// SponsorBlock on or off, and what each kind of segment does.
struct SponsorBlockSettingsPage: View {
    @State private var settings = TopiSettings.shared

    var body: some View {
        List {
            Section {
                Toggle("SponsorBlock", isOn: $settings.sponsorBlockOn)
            } footer: {
                Text(
                    "Skips or marks the parts of videos that SponsorBlock's community has tagged, such as sponsor "
                        + "reads. To look them up, Topi sends sponsor.ajay.app the first few characters of a "
                        + "fingerprint of the video's id, never the id itself or anything about you. "
                        + "Turning it on applies from the next video."
                )
            }

            Section {
                ForEach(SponsorBlockCategory.allCases) { category in
                    Picker(selection: action(for: category)) {
                        ForEach(SponsorBlockAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle()
                                .fill(category.color)
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.title)
                                Text(category.summary)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Segments")
            } footer: {
                Text("Each segment is skipped once: seeking back into it plays it.")
            }
            .disabled(!settings.sponsorBlockOn)
        }
        .navigationTitle("SponsorBlock")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func action(for category: SponsorBlockCategory) -> Binding<SponsorBlockAction> {
        Binding {
            settings.sponsorBlockAction(for: category)
        } set: {
            settings.sponsorBlockActions[category] = $0
        }
    }
}

/// Theme and haptics.
struct AppearanceSettingsPage: View {
    @State private var settings = TopiSettings.shared

    var body: some View {
        List {
            Section {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(AppearanceTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("Theme")
            }

            Section {
                Toggle("Haptics", isOn: $settings.hapticsOn)
            } footer: {
                Text("Light taps you feel when you like a video, skip, or change a setting in the player.")
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// DeArrow's crowdsourced titles and thumbnails
struct DeArrowSettingsPage: View {
    @State private var settings = TopiSettings.shared

    var body: some View {
        List {
            Section {
                Toggle("Better Titles", isOn: $settings.deArrowOn)
            } footer: {
                Text(
                    "Replaces clickbait titles with ones DeArrow's users wrote. The original is still in a video's details. "
                        + "Titles are looked up by part of a hash of each video's id; thumbnails are fetched with the id itself."
                )
            }

            Section {
                Toggle("Title Case", isOn: $settings.deArrowTitleCase)
            } footer: {
                Text("Formats every title the way DeArrow's extension does: in Title Case, without emoji or a trailing \"!!!\".")
            }
            .disabled(!settings.deArrowOn)

            Section {
                Toggle("Better Thumbnails", isOn: $settings.deArrowThumbnails)
                Toggle("Random Frames", isOn: $settings.deArrowRandomFrames)
                    .disabled(!settings.deArrowThumbnails)
            } footer: {
                Text(
                    "Shows a frame from the video that DeArrow's users picked. Where they haven't picked one, "
                        + "Random Frames shows one from a random point, like DeArrow's extension. "
                        + "YouTube's thumbnail stays until DeArrow has that frame ready."
                )
            }
            .disabled(!settings.deArrowOn)
        }
        .navigationTitle("DeArrow")
        .navigationBarTitleDisplayMode(.inline)
    }
}
