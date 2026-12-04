//
//  SubscribedChannelsView.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// Subscribed channels with per-channel notification settings.
struct SubscribedChannelsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var selectedChannelId: String?

    var body: some View {
        Group {
            if !session.isSignedIn {
                ContentUnavailableView {
                    Label("Sign in for Subscriptions", systemImage: "person.2")
                } description: {
                    Text("Sign in with your YouTube account to manage subscriptions.")
                } actions: {
                    Button("Sign In") {
                        session.requestSignIn()
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if session.subscribedChannelsList.isEmpty {
                ContentUnavailableView {
                    Label("No subscriptions", systemImage: "person.2")
                } description: {
                    Text("Channels you subscribe to will appear here.")
                }
            } else {
                List {
                    ForEach(session.subscribedChannelsList, id: \.id) { entry in
                        channelRow(entry)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Subscriptions")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: Binding(
            get: { selectedChannelId != nil },
            set: { if !$0 { selectedChannelId = nil } }
        )) {
            if let channelId = selectedChannelId {
                let info = session.channelSubscriptions[channelId]
                ChannelView(
                    channelId: channelId,
                    title: info?.title,
                    avatarURL: info?.thumbnailURL
                )
            }
        }
    }

    private func channelRow(_ entry: (id: String, info: ChannelSubscriptionInfo)) -> some View {
        HStack(spacing: 12) {
            Button {
                selectedChannelId = entry.id
            } label: {
                HStack(spacing: 12) {
                    avatar(info: entry.info)
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.info.title?.isEmpty == false ? entry.info.title! : entry.id)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        if let handle = entry.info.handle, !handle.isEmpty {
                            Text(ChannelHandle.display(handle))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            notificationMenu(channelId: entry.id)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Unsubscribe", systemImage: "person.badge.minus", role: .destructive) {
                Task { await session.toggleSubscription(for: entry.id) }
            }
        }
    }

    @ViewBuilder
    private func avatar(info: ChannelSubscriptionInfo) -> some View {
        if let urlString = info.thumbnailURL, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    avatarPlaceholder
                }
            }
        } else {
            avatarPlaceholder
        }
    }

    private var avatarPlaceholder: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
    }

    private func notificationMenu(channelId: String) -> some View {
        let preference = session.notificationPreference(for: channelId)
        return Menu {
            ForEach(YouTubeNotificationPreference.allCases, id: \.self) { option in
                Button {
                    Task { await session.setNotificationPreference(option, for: channelId) }
                } label: {
                    if preference == option {
                        Label(notificationLabel(option), systemImage: "checkmark")
                    } else {
                        Text(notificationLabel(option))
                    }
                }
            }
        } label: {
            Image(systemName: preference == .all ? "bell.fill" : "bell")
                .font(.system(size: 17))
                .foregroundStyle(Color.primary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
    }

    private func notificationLabel(_ preference: YouTubeNotificationPreference) -> String {
        switch preference {
        case .all: return "All"
        case .personalized: return "Personalized"
        case .none: return "None"
        }
    }
}
