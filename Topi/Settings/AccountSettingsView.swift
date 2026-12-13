//
//  AccountSettingsView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// Settings: a page per topic, then Sign Out.
struct AccountSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(YouTubeAccountSession.self) private var session
    @State private var settings = TopiSettings.shared
    @State private var showSignOutConfirmation = false
    @State private var isSigningOut = false

    var body: some View {
        NavigationStack {
            List {
                if let account = session.account {
                    Section {
                        SettingsLink("Channel", systemImage: "person.2.fill", color: .gray, value: account.name) {
                            ChannelSwitcherPage()
                        }
                    }
                }

                Section {
                    SettingsLink("Playback", systemImage: "play.rectangle.fill", color: .red) {
                        PlaybackSettingsPage()
                    }
                    SettingsLink(
                        "Downloads",
                        systemImage: "arrow.down.circle.fill",
                        color: .blue,
                        value: settings.downloadWifiQuality.title
                    ) {
                        DownloadSettingsPage()
                    }
                    SettingsLink(
                        "Captions",
                        systemImage: "captions.bubble.fill",
                        color: .blue,
                        value: settings.captionsOn ? "On" : "Off"
                    ) {
                        CaptionsSettingsPage()
                    }
                    SettingsLink("Feed", systemImage: "square.grid.2x2.fill", color: .orange) {
                        FeedSettingsPage()
                    }
                    SettingsLink(
                        "Notifications",
                        systemImage: "bell.badge.fill",
                        color: .red,
                        value: settings.notificationAlerts ? "On" : "Off"
                    ) {
                        NotificationSettingsPage()
                    }
                }

                Section {
                    SettingsLink(
                        "Privacy",
                        systemImage: "hand.raised.fill",
                        color: .indigo,
                        value: settings.isHistoryPaused ? "Paused" : nil
                    ) {
                        PrivacySettingsPage()
                    }
                    SettingsLink("Storage", systemImage: "internaldrive.fill", color: .gray) {
                        StorageSettingsPage()
                    }
                    SettingsLink(
                        "Appearance",
                        systemImage: "paintbrush.fill",
                        color: .purple,
                        value: settings.theme.title
                    ) {
                        AppearanceSettingsPage()
                    }
                }

                Section {
                    SettingsLink(
                        "SponsorBlock",
                        systemImage: "forward.fill",
                        color: .green,
                        value: settings.sponsorBlockOn ? "On" : "Off"
                    ) {
                        SponsorBlockSettingsPage()
                    }
                    SettingsLink(
                        "DeArrow",
                        systemImage: "arrow.down.right.and.arrow.up.left",
                        color: .teal,
                        value: settings.deArrowOn ? "On" : "Off"
                    ) {
                        DeArrowSettingsPage()
                    }
                    Toggle(isOn: $settings.returnDislikesOn) {
                        SettingsLabel("Return YouTube Dislike", systemImage: "hand.thumbsdown.fill", color: .pink)
                    }
                } header: {
                    Text("Extras")
                } footer: {
                    Text(
                        "These use services outside YouTube. Return YouTube Dislike shows estimated dislike counts; "
                            + "turning it on sends the id of each video you open to returnyoutubedislikeapi.com."
                    )
                }

                if session.isSignedIn {
                    signOutSection
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .confirmationDialog(
                "Sign out of YouTube?",
                isPresented: $showSignOutConfirmation,
                titleVisibility: .visible
            ) {
                Button("Sign Out", role: .destructive) {
                    Task {
                        isSigningOut = true
                        await session.signOut()
                        isSigningOut = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var signOutSection: some View {
        Section {
            Button(role: .destructive) {
                showSignOutConfirmation = true
            } label: {
                HStack {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    if isSigningOut {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isSigningOut)
        } footer: {
            Text("Removes your YouTube session from this device. Your local watch history is kept.")
        }
    }
}

// MARK: - Rows

/// A settings row's icon: a white symbol on a colored rounded square, the
/// way the Settings app shows them.
struct SettingsLabel: View {
    let title: String
    let systemImage: String
    let color: Color

    init(_ title: String, systemImage: String, color: Color) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// A row that opens a settings page, with its current value on the right.
struct SettingsLink<Destination: View>: View {
    let title: String
    let systemImage: String
    let color: Color
    var value: String?
    @ViewBuilder let destination: () -> Destination

    init(
        _ title: String,
        systemImage: String,
        color: Color,
        value: String? = nil,
        @ViewBuilder destination: @escaping () -> Destination
    ) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.value = value
        self.destination = destination
    }

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HStack {
                SettingsLabel(title, systemImage: systemImage, color: color)
                Spacer()
                if let value {
                    Text(value)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
