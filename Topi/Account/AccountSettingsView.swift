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
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var settings = TopiSettings.shared
    @State private var didClearCache = false
    @State private var showSignOutConfirmation = false
    @State private var isSigningOut = false

    var body: some View {
        NavigationStack {
            List {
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
                        Text("Removes your YouTube session from this device. Your local watch history is kept.")
                    }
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
}
