//
//  ChannelSwitcherPage.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// youtube.com's "All channels": the account's own channel and the brand channels it manages; tapping one acts as it
struct ChannelSwitcherPage: View {
    @Environment(YouTubeAccountSession.self) private var session
    @State private var channels: [YouTubeChannelIdentity] = []
    @State private var isLoading = true
    @State private var failed = false
    @State private var switchingTo: YouTubeChannelIdentity.ID?

    var body: some View {
        List {
            Section {
                ForEach(channels) { channel in
                    Button {
                        switchTo(channel)
                    } label: {
                        row(channel)
                    }
                    .buttonStyle(.plain)
                    .disabled(switchingTo != nil)
                }
            } footer: {
                if !channels.isEmpty {
                    Text(
                        "Your subscriptions, history, playlists and notifications follow the channel you pick. "
                            + "To use another Google account, sign out and sign in with it."
                    )
                }
            }
        }
        .overlay {
            if isLoading {
                ProgressView()
            } else if failed {
                ContentUnavailableView("Couldn’t load your channels", systemImage: "wifi.exclamationmark")
            }
        }
        .navigationTitle("Channel")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func row(_ channel: YouTubeChannelIdentity) -> some View {
        HStack(spacing: 12) {
            AvatarView(urlString: channel.photoURL, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                    .foregroundStyle(.primary)
                if let detail = [channel.handle, channel.byline].compactMap({ $0 }).first {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if switchingTo == channel.id {
                ProgressView()
            } else if channel.isSelected {
                Image(systemName: "checkmark")
                    .foregroundStyle(TopiTheme.accent)
                    .accessibilityLabel("Current channel")
            }
        }
        .contentShape(Rectangle())
    }

    private func load() async {
        do {
            channels = try await session.switchableChannels()
            failed = false
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            failed = channels.isEmpty
            TopiLog.auth.error("Channel list failed: \(error.localizedDescription, privacy: .public)")
        }
        isLoading = false
    }

    private func switchTo(_ channel: YouTubeChannelIdentity) {
        guard !channel.isSelected else { return }
        switchingTo = channel.id
        Task {
            defer { switchingTo = nil }
            do {
                try await session.switchChannel(to: channel)
                ToastCenter.shared.show("Now using \(channel.name)", systemImage: "person.crop.circle.badge.checkmark")
                await load()
            } catch {
                ToastCenter.shared.show("Couldn’t switch to \(channel.name)")
            }
        }
    }
}
