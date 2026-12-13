//
//  NotificationRefresh.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import BackgroundTasks
import OSLog
import SwiftyTube
import UIKit

/// Checks the inbox while Topi is closed so new ones alert; iOS decides when it runs, this sets the earliest
enum NotificationRefresh {
    /// Read from Info.plist since sideloaders may rename the ids and iOS refuses unlisted ones
    nonisolated static let taskIdentifier: String = {
        let suffix = ".notificationCheck"
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        return permitted?.first { $0.hasSuffix(suffix) } ?? "com.686udjie.Topi" + suffix
    }()
    private static let interval: TimeInterval = 30 * 60

    /// Must run before launch finishes (a BGTaskScheduler rule)
    nonisolated static func register() {
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in handle(refresh) }
        }
        if !registered {
            TopiLog.notifications.error("Registering \(taskIdentifier) failed: Info.plist doesn't permit it")
        }
    }

    /// Runs on each move to the background, picking up setting changes
    static func schedule() {
        let session = YouTubeAccountSession.shared
        guard TopiSettings.shared.notificationAlerts, session.isSignedIn || session.state == .loading else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // Fails in the simulator and when Background App Refresh is off
            TopiLog.notifications.warning("Scheduling \(taskIdentifier, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule()
        let work = Task {
            await check()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    /// Launched in the background, the saved sign-in is used without the app's session, so failures can't sign out
    private static func check() async {
        // Fetching clears YouTube's unseen count, so skip it when nothing could alert
        guard TopiSettings.shared.notificationAlerts, await NotificationAlerts.shared.isAuthorized() else { return }
        let session = YouTubeAccountSession.shared
        if session.isSignedIn {
            await NotificationsModel.shared.refresh(session: session)
            await session.persistRotatedAuth()
            return
        }
        guard session.state == .loading else { return }
        let store = YouTubeAuthStore()
        let client = InnerTubeClient(config: .youtube)
        await client.loadState(from: store)
        let saved = await client.currentAuth()
        guard saved != .guest else { return }
        await client.updateLocale(TopiSettings.shared.youtubeLocale)
        await NotificationsModel.shared.check(client: client)
        // Keep cookies YouTube rotated, as the app does when it leaves the foreground
        let rotated = await client.currentAuth()
        guard rotated != saved, !rotated.cookies.isEmpty else { return }
        do {
            try await store.save(rotated)
        } catch {
            TopiLog.notifications.error("Saving rotated cookies after a check failed: \(error.localizedDescription)")
        }
    }
}
