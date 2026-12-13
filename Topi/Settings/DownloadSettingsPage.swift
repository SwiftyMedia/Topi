//
//  DownloadSettingsPage.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import SwiftUI

/// What downloads save and when: quality per connection, the audio track, captions, liked videos, deleting watched ones, and the space they take
struct DownloadSettingsPage: View {
    @State private var settings = TopiSettings.shared
    @State private var downloads = TopiDownloads.shared
    @State private var isConfirmingDeleteAll = false

    var body: some View {
        List {
            Section {
                Picker("Wi‑Fi", selection: $settings.downloadWifiQuality) {
                    qualityChoices
                }
                Toggle("Wi‑Fi Only", isOn: $settings.downloadWifiOnly)
                if !settings.downloadWifiOnly {
                    Picker("Mobile Data", selection: $settings.downloadCellularQuality) {
                        qualityChoices
                    }
                }
            } header: {
                Text("Download Quality")
            } footer: {
                Text(
                    "Videos are saved as MP4 up to 1080p, and Audio Only saves just the sound. With Wi‑Fi Only, downloads "
                        + "pause on mobile data and personal hotspots, and carry on when you’re back on Wi‑Fi."
                )
            }

            Section {
                Picker("Audio Track", selection: $settings.downloadAudioLanguage) {
                    Text("Original").tag(String?.none)
                    languageChoices
                }
                .pickerStyle(.navigationLink)
                Toggle("Download Captions", isOn: $settings.downloadCaptions)
                if settings.downloadCaptions {
                    Picker("Caption Language", selection: $settings.downloadCaptionLanguage) {
                        Text("Same as Captions (\(CaptionsSettingsPage.name(for: settings.effectiveCaptionLanguage)))")
                            .tag(String?.none)
                        languageChoices
                    }
                    .pickerStyle(.navigationLink)
                }
            } header: {
                Text("Audio and Captions")
            } footer: {
                Text(
                    "A video with a dub in the chosen language downloads with it; otherwise it keeps its original audio. "
                        + "Captions go inside the file, so the Photos app and other players show them too. Hold the "
                        + "Download button to pick audio only, a track or captions for one video."
                )
            }

            Section {
                Toggle("Download Videos You Like", isOn: $settings.downloadLikedVideos)
                Toggle("Delete When Watched", isOn: $settings.deleteWatchedDownloads)
            } header: {
                Text("Automatic")
            } footer: {
                Text(
                    "Videos you like in Topi download at your quality for the connection. A download you’ve watched "
                        + "to the end is deleted when you move on to another video or close the player."
                )
            }

            Section {
                LabeledContent("Downloads", value: downloads.summary)
                Button("Delete Watched Videos", role: .destructive) { downloads.deleteWatched() }
                    .disabled(downloads.watchedItems.isEmpty)
                Button("Delete All Downloads", role: .destructive) {
                    isConfirmingDeleteAll = true
                }
                .disabled(downloads.items.isEmpty)
            } header: {
                Text("Storage")
            } footer: {
                Text(
                    "Downloads don’t expire. They’re in the Files app too, in Topi’s Downloads folder; "
                        + "files deleted there leave Topi as well."
                )
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.downloadWifiOnly) {
            downloads.settingsChanged()
        }
        .confirmsDeletingAllDownloads($isConfirmingDeleteAll)
    }

    private var qualityChoices: some View {
        ForEach(TopiDownloadQuality.allCases) { quality in
            Text(quality.title).tag(quality)
        }
    }

    private var languageChoices: some View {
        let sorted = CaptionsSettingsPage.languages.sorted { CaptionsSettingsPage.name(for: $0) < CaptionsSettingsPage.name(for: $1) }
        return ForEach(sorted, id: \.self) { code in
            Text(CaptionsSettingsPage.name(for: code)).tag(Optional(code))
        }
    }
}
