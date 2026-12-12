//
//  NotificationsModel.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// YouTube's inbox behind the bell, kept on disk so the count shows at launch; new ones also alert if on
@MainActor
@Observable
final class NotificationsModel {
    static let shared = NotificationsModel()

    enum Status: Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    private(set) var items: [YouTubeNotification] = []
    private(set) var status: Status = .idle
    private(set) var isLoadingMore = false
    /// A tapped system notification, for `ContentView` to open
    var pendingOpen: YouTubeNotification?
    private var continuation: String?

    /// Opened or seen here. YouTube only learns of taps, so this keeps the rest read
    @ObservationIgnored private var readIds: Set<String> = []
    /// Every id a check has listed, so each alerts once
    @ObservationIgnored private var knownIds: Set<String> = []
    /// The first check only records what's there, so nothing old alerts
    @ObservationIgnored private var hasChecked = false
    /// YouTube's new count when that first check found them; ids can't say which, so the badge adds it until opened
    private var pendingUnseen = 0
    @ObservationIgnored private var isChecking = false
    /// Whose inbox this is, so another account starts afresh
    @ObservationIgnored private var accountId: String?
    /// Click requests from taps made before the saved sign-in loaded
    @ObservationIgnored private var pendingClicks: [String] = []

    /// What the bell's badge shows
    var unreadCount: Int { items.count { !$0.isRead } + pendingUnseen }
    var canLoadMore: Bool { continuation != nil && !isLoadingMore }

    private init() {
        restore()
    }

    // MARK: - Checking

    /// Fetches the inbox when YouTube says something's new or on first check; fetching marks seen, so else skipped
    func refresh(session: YouTubeAccountSession) async {
        guard prepare(for: session) else { return }
        await check(client: session.client)
    }

    /// False unless signed in; signed out forgets the inbox, another account starts afresh
    private func prepare(for session: YouTubeAccountSession) -> Bool {
        guard let id = session.accountId else {
            // Still loading the saved sign-in isn't signed out
            if session.state != .loading { reset() }
            return false
        }
        if id != accountId {
            reset()
            accountId = id
        }
        sendPendingClicks(client: session.client)
        return true
    }

    /// `refresh` with any signed-in client, such as a background check's
    func check(client: InnerTubeClient) async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let json = try? await client.unseenNotificationCount(client: .web)
        let unseen = json.flatMap { YouTubeNotificationsParser.unseenCount(in: $0) }
        if hasChecked, (unseen ?? 0) == 0 { return }
        do {
            try await fetch(client: client, alerting: hasChecked, unseen: unseen)
        } catch {
            TopiLog.notifications.error("Checking for notifications failed: \(error.localizedDescription)")
        }
    }

    /// Opens the inbox. New ones show here instead of alerting
    func load(session: YouTubeAccountSession) async {
        guard prepare(for: session) else { return }
        if items.isEmpty { status = .loading }
        do {
            try await fetch(client: session.client, alerting: false)
        } catch {
            TopiLog.notifications.error("Inbox failed to load: \(error.localizedDescription)")
            if items.isEmpty { status = .failed(error.localizedDescription) }
        }
    }

    private func fetch(client: InnerTubeClient, alerting: Bool, unseen: Int? = nil) async throws {
        let json = try await client.notificationMenu(client: .web)
        let page = YouTubeNotificationsParser.page(in: json)
        let unreadOnYouTube = page.items.count { !$0.isRead }
        TopiLog.notifications.info("Inbox has \(page.items.count) notifications, \(unreadOnYouTube) unread on YouTube")
        if !hasChecked {
            // YouTube leaves most unread, so the first look counts as seen and the badge shows its new count instead
            readIds.formUnion(page.items.map(\.id))
            pendingUnseen = unseen ?? 0
        }
        items = markingRead(page.items)
        continuation = page.continuation
        status = .ready

        let fresh = items.filter { !knownIds.contains($0.id) && !$0.isRead }
        knownIds.formUnion(items.map(\.id))
        hasChecked = true
        save()
        if alerting, !fresh.isEmpty, TopiSettings.shared.notificationAlerts {
            await NotificationAlerts.shared.deliver(fresh)
        }
    }

    func loadMore(session: YouTubeAccountSession) async {
        guard let token = continuation, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let json = try? await session.client.notificationMenu(continuation: token, client: .web) else { return }
        let page = YouTubeNotificationsParser.page(in: json)
        let listed = Set(items.map(\.id))
        let older = page.items.filter { !listed.contains($0.id) }
        items.append(contentsOf: markingRead(older))
        knownIds.formUnion(older.map(\.id))
        continuation = page.continuation
        save()
    }

    // MARK: - Read marks

    /// Marks all of them read, as opening the inbox does
    func markAllSeen() {
        let unread = items.filter { !$0.isRead }.map(\.id)
        guard !unread.isEmpty || pendingUnseen > 0 else { return }
        pendingUnseen = 0
        markReadLocally(unread)
    }

    /// Marks it read here and on YouTube, as tapping it does
    func markOpened(_ notification: YouTubeNotification, session: YouTubeAccountSession) {
        markReadLocally([notification.id])
        guard let request = notification.clickRequest else { return }
        if session.isSignedIn {
            recordClick(request, client: session.client)
        } else if session.state == .loading {
            // A tap that launched Topi comes before the saved sign-in; sent once it's in
            pendingClicks.append(request)
        }
    }

    private func sendPendingClicks(client: InnerTubeClient) {
        let requests = pendingClicks
        pendingClicks = []
        for request in requests {
            recordClick(request, client: client)
        }
    }

    private func recordClick(_ request: String, client: InnerTubeClient) {
        Task {
            do {
                _ = try await client.recordNotificationClick(request, client: .web)
                TopiLog.notifications.info("YouTube recorded opening a notification")
            } catch {
                TopiLog.notifications.error("Couldn't mark a notification read on YouTube: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Row menu

    /// "Hide this notification": gone here at once, put back if YouTube refuses
    func hide(_ notification: YouTubeNotification, session: YouTubeAccountSession) async -> Bool {
        guard let request = notification.hideRequest,
              let index = items.firstIndex(where: { $0.id == notification.id }) else { return false }
        items.remove(at: index)
        save()
        do {
            _ = try await session.client.recordNotificationClick(request, client: .web)
            return true
        } catch {
            TopiLog.notifications.error("Couldn't hide a notification: \(error.localizedDescription)")
            items.insert(notification, at: min(index, items.count))
            save()
            return false
        }
    }

    /// "Turn off all from …"; the notification stays, as on youtube.com
    func optOut(_ optOut: YouTubeNotification.OptOut, session: YouTubeAccountSession) async -> Bool {
        do {
            _ = try await session.client.optOutOfNotifications(optOut, client: .web)
            return true
        } catch {
            TopiLog.notifications.error("Couldn't turn notifications off: \(error.localizedDescription)")
            return false
        }
    }

    /// Opens a tapped system notification
    func openFromAlert(_ notification: YouTubeNotification) {
        markOpened(notification, session: YouTubeAccountSession.shared)
        pendingOpen = notification
    }

    private func markReadLocally(_ ids: [String]) {
        readIds.formUnion(ids)
        items = markingRead(items)
        save()
        NotificationAlerts.shared.removeDelivered(ids)
    }

    private func markingRead(_ notifications: [YouTubeNotification]) -> [YouTubeNotification] {
        notifications.map { notification in
            var notification = notification
            if readIds.contains(notification.id) { notification.isRead = true }
            return notification
        }
    }

    // MARK: - Saving

    private struct Saved: Codable {
        var items: [YouTubeNotification]
        var readIds: Set<String>
        var knownIds: Set<String>
        /// nil in files saved before accounts were told apart
        var accountId: String?
        var pendingUnseen: Int?
        /// `inboxVersion` when saved; nil before the browse inbox
        var version: Int?
    }

    /// 2: the `FEnotifications_inbox` browse page, which lists far more than get_notification_menu did
    private static let inboxVersion = 2

    /// Ids kept beyond what's listed; older ones drop off
    private static let keptIds = 500

    private static var fileURL: URL {
        URL.applicationSupportDirectory.appending(path: "notifications.json")
    }

    private func restore() {
        guard let data = try? Data(contentsOf: Self.fileURL) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: data)
            items = saved.items
            readIds = saved.readIds
            knownIds = saved.knownIds
            accountId = saved.accountId
            pendingUnseen = saved.pendingUnseen ?? 0
            // An inbox saved from the older endpoint misses most; the next check records instead of alerting
            hasChecked = saved.version == Self.inboxVersion
            status = items.isEmpty ? .idle : .ready
        } catch {
            TopiLog.notifications.error("Saved notifications couldn't be read: \(error.localizedDescription)")
        }
    }

    private func save() {
        let listed = Set(items.map(\.id))
        if knownIds.count > Self.keptIds { knownIds = knownIds.intersection(listed) }
        if readIds.count > Self.keptIds { readIds = readIds.intersection(listed) }
        do {
            try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            let saved = Saved(
                items: items,
                readIds: readIds,
                knownIds: knownIds,
                accountId: accountId,
                pendingUnseen: pendingUnseen,
                version: Self.inboxVersion
            )
            try JSONEncoder().encode(saved).write(
                to: Self.fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
        } catch {
            TopiLog.notifications.error("Saving notifications failed: \(error.localizedDescription)")
        }
    }

    /// Signed out: forget this account's inbox
    func reset() {
        accountId = nil
        pendingClicks = []
        pendingUnseen = 0
        guard hasChecked || !items.isEmpty else { return }
        items = []
        readIds = []
        knownIds = []
        hasChecked = false
        continuation = nil
        status = .idle
        try? FileManager.default.removeItem(at: Self.fileURL)
        NotificationAlerts.shared.removeAllDelivered()
    }
}
