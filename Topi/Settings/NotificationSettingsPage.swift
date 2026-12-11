//
//  NotificationSettingsPage.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import UserNotifications

/// Whether new ones in YouTube's inbox also go out as system notifications
struct NotificationSettingsPage: View {
    @State private var settings = TopiSettings.shared
    @State private var showsDeniedAlert = false
    /// iOS blocks Topi's notifications, whatever the switch says
    @State private var isDenied = false

    var body: some View {
        List {
            if isDenied {
                Section {
                    Button("Open Settings", action: openNotificationSettings)
                } header: {
                    Text("Notifications Are Off")
                } footer: {
                    Text("Allow notifications for Topi in Settings to hear about new uploads and replies.")
                }
            }
            Section {
                Toggle("New Notifications", isOn: alertsBinding)
            } footer: {
                Text(
                    "New uploads, replies and mentions from YouTube's inbox show under the bell and send a notification. "
                        + "Turn this off to keep them to the bell."
                )
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshAuthorization() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshAuthorization() }
        }
        .alert("Notifications Are Off", isPresented: $showsDeniedAlert) {
            Button("Open Settings", action: openNotificationSettings)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications for Topi in Settings to hear about new uploads and replies.")
        }
    }

    /// Asks for permission when turned on; stays off if they decline
    private var alertsBinding: Binding<Bool> {
        Binding(
            get: { settings.notificationAlerts },
            set: { isOn in
                settings.notificationAlerts = isOn
                guard isOn else { return }
                Task {
                    if await NotificationAlerts.shared.requestAuthorization() { return }
                    settings.notificationAlerts = false
                    showsDeniedAlert = true
                }
            }
        )
    }

    private func refreshAuthorization() async {
        isDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    private func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}
