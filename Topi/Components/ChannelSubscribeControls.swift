//
//  ChannelSubscribeControls.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// Subscribe / Subscribed pill, on the watch page and the channel page.
struct SubscribeButton: View {
    let channelId: String?
    let details: ChannelSubscriptionInfo
    /// Fills the row, as on the channel page.
    var fillsWidth = false

    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        let isSubscribed = session.isSubscribed(channelId)
        let isEnabled = !(channelId ?? "").isEmpty

        Button {
            guard let channelId, !channelId.isEmpty else { return }
            TopiHaptics.impact(.medium)
            Task { await session.toggleSubscription(for: channelId, details: details) }
        } label: {
            HStack(spacing: 4) {
                if isSubscribed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(isSubscribed ? "Subscribed" : "Subscribe")
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isSubscribed ? TopiTheme.textSecondary : TopiTheme.onChipSelected)
            .padding(.horizontal, 14)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: TopiTheme.pillHeight)
            .background(isSubscribed ? TopiTheme.chip : TopiTheme.chipSelected, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

/// The bell next to Subscribed: All / Personalized / None.
struct NotificationBellMenu: View {
    let channelId: String
    /// One of the channel's videos when known; the endpoint's params are
    /// minted per watch page, and the session looks one up otherwise.
    var videoId: String?

    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        let preference = session.notificationPreference(for: channelId)
        Menu {
            ForEach(YouTubeNotificationPreference.allCases, id: \.self) { option in
                Button {
                    Task { await session.setNotificationPreference(option, for: channelId, videoId: videoId) }
                } label: {
                    if preference == option {
                        Label(Self.label(option), systemImage: "checkmark")
                    } else {
                        Text(Self.label(option))
                    }
                }
            }
        } label: {
            Image(systemName: preference == .all ? "bell.fill" : "bell")
                .font(.system(size: 18))
                .foregroundStyle(Color.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Notifications")
    }

    private static func label(_ preference: YouTubeNotificationPreference) -> String {
        switch preference {
        case .all: return "All"
        case .personalized: return "Personalized"
        case .none: return "None"
        }
    }
}
