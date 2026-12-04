//
//  AccountSettingsView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct AccountSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    @State private var didClearCache = false
    @State private var showSignOutConfirmation = false
    @State private var isSigningOut = false

    var body: some View {
        NavigationStack {
            List {
                accountSection

                Section("Playback") {
                    Picker(selection: $settings.videoQuality) {
                        ForEach(TopiVideoQuality.allCases) { quality in
                            Text(quality.rawValue).tag(quality)
                        }
                    } label: {
                        Label("Video Quality", systemImage: "sparkles.tv")
                    }

                    Toggle(isOn: $settings.saveWatchHistory) {
                        Label("Save Watch History", systemImage: "clock")
                    }

                    Toggle(isOn: $settings.autoplayNext) {
                        Label("Autoplay Next Video", systemImage: "forward.end")
                    }
                }

                Section("Data & Cache") {
                    Button(role: .destructive) {
                        session.clearLocalHistory()
                    } label: {
                        HStack {
                            Label("Clear Local Watch History", systemImage: "trash")
                            Spacer()
                            if !session.localHistory.isEmpty {
                                Text("\(session.localHistory.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(session.localHistory.isEmpty)

                    Button {
                        PlaybackProgressStore.shared.clear()
                    } label: {
                        Label("Clear Resume Positions", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        Task {
                            await StreamCache.shared.clear()
                            didClearCache = true
                        }
                    } label: {
                        HStack {
                            Label("Clear Stream Cache", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if didClearCache {
                                Text("Cleared")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if session.isSignedIn {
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
                        Text("Removes your YouTube session from this device. Local watch history and saved videos are kept.")
                    }
                }
            }
            .navigationTitle("Account")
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

    private var accountSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    accountAvatar
                        .frame(width: 52, height: 52)
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.account?.name ?? "Guest")
                            .font(.headline)
                            .lineLimit(1)

                        if let subtitle = accountSubtitle {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if !session.isSignedIn {
                            Text("Not signed in")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 8)

                    if session.isSignedIn, let channelId = session.account?.channelId {
                        Button("View channel") {
                            openURL(URL(string: "https://www.youtube.com/channel/\(channelId)")!)
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                    }
                }

                if !session.isSignedIn {
                    Button("Sign In") {
                        session.requestSignIn()
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var accountAvatar: some View {
        if let thumbnailUrl = session.account?.thumbnailUrl,
           let url = URL(string: thumbnailUrl) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    fallbackAvatar
                }
            }
        } else {
            fallbackAvatar
        }
    }

    private var fallbackAvatar: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
    }

    private var accountSubtitle: String? {
        guard let account = session.account else { return nil }
        if let handle = account.channelHandle, !handle.isEmpty { return handle }
        if let email = account.email, !email.isEmpty { return email }
        return nil
    }
}
