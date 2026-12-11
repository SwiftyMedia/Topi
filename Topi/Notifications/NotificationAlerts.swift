//
//  NotificationAlerts.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import OSLog
import SwiftyTube
import UIKit
import UserNotifications

/// New YouTube notifications as system ones, as Trop does: shown while Topi is open, opens Topi on tap
final class NotificationAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationAlerts()

    private nonisolated static let identifierPrefix = "topi.notification."
    private nonisolated static let payloadKey = "notification"
    /// More at once would bury everything else in Notification Center
    private static let maxPerCheck = 5

    /// Call before launch finishes; a launching tap only reaches an already-set delegate
    func start() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks once, after signing in, while alerts are on
    func askForPermissionIfNeeded() async {
        guard TopiSettings.shared.notificationAlerts else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard status == .notDetermined else { return }
        let granted = await requestAuthorization()
        TopiLog.notifications.info("Notification permission \(granted ? "allowed" : "declined")")
        // As the Notifications setting does, so background checks stop too
        if !granted { TopiSettings.shared.notificationAlerts = false }
    }

    /// Whether iOS will show Topi's notifications
    func isAuthorized() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return [.authorized, .provisional, .ephemeral].contains(status)
    }

    /// False when they said no
    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        } catch {
            TopiLog.notifications.error("Notification permission request failed: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Posting

    func deliver(_ notifications: [YouTubeNotification]) async {
        let center = UNUserNotificationCenter.current()
        // Checked first so no picture loads for a notification iOS won't show
        guard await isAuthorized() else { return }
        for notification in notifications.prefix(Self.maxPerCheck) {
            let content = UNMutableNotificationContent()
            // As Trop does: who it's from in bold, then what happened
            if let banner = YouTubeNotificationsParser.banner(for: notification) {
                content.title = banner.title
                content.body = banner.body
            } else {
                content.body = notification.message
            }
            content.sound = .default
            content.threadIdentifier = "youtube"
            if let payload = try? JSONEncoder().encode(notification) {
                content.userInfo = [Self.payloadKey: payload]
            }
            if let picture = await Self.picture(for: notification) {
                content.attachments = [picture]
            }
            let request = UNNotificationRequest(
                identifier: Self.identifierPrefix + notification.id,
                content: content,
                trigger: nil
            )
            do {
                try await center.add(request)
            } catch {
                TopiLog.notifications.error("Posting a notification failed: \(error.localizedDescription)")
            }
        }
    }

    /// Read ones leave Notification Center too
    func removeDelivered(_ ids: [String]) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(
            withIdentifiers: ids.map { Self.identifierPrefix + $0 }
        )
    }

    func removeAllDelivered() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    /// The video's thumbnail, or who it's from: small on the banner, full size expanded
    private static func picture(for notification: YouTubeNotification) async -> UNNotificationAttachment? {
        guard let address = notification.thumbnailURL ?? notification.avatarURL,
              let url = URL(string: address),
              let jpeg = await TopiImages.image(for: url)?.jpegData(compressionQuality: 0.85) else { return nil }
        // The system moves the file into its own store when the request is added
        let file = FileManager.default.temporaryDirectory.appending(path: "notification-\(UUID().uuidString).jpg")
        do {
            try jpeg.write(to: file)
            return try UNNotificationAttachment(identifier: "picture", url: file)
        } catch {
            TopiLog.notifications.error("Attaching a notification picture failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard let payload = info[Self.payloadKey] as? Data,
              let notification = try? JSONDecoder().decode(YouTubeNotification.self, from: payload) else { return }
        await MainActor.run {
            NotificationsModel.shared.openFromAlert(notification)
        }
    }
}
