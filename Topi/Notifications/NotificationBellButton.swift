//
//  NotificationBellButton.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI

/// The toolbar above a tab's large title, as in Trop: red bell in glass, then your picture; bell if signed in
struct TabRootToolbar: ToolbarContent {
    @Environment(NotificationsModel.self) private var notifications
    let isSignedIn: Bool

    var body: some ToolbarContent {
        if isSignedIn {
            ToolbarItem(placement: .topBarTrailing) {
                // The toolbar's own badge sits outside the glass, which would clip one drawn on the bell
                NotificationBellButton()
                    .badge(notifications.unreadCount)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            AccountButton()
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

/// Opens the inbox; filled and wiggling when unread, badged with the count by `TabRootToolbar`
struct NotificationBellButton: View {
    @Environment(NotificationsModel.self) private var notifications
    @Environment(AppRouter.self) private var router

    private var unread: Int { notifications.unreadCount }

    var body: some View {
        Button {
            TopiHaptics.selection()
            router.push(NotificationsRoute())
        } label: {
            Image(systemName: unread > 0 ? "bell.fill" : "bell")
                .symbolEffect(.wiggle, value: unread)
        }
        .tint(TopiTheme.toolbarRed)
        .accessibilityLabel("Notifications")
        .accessibilityValue(unread > 0 ? "\(unread) unread" : "")
    }
}
