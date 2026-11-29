import Foundation
import Observation
import OSLog
import SwiftyTube
import WebKit

/// Snapshot of subscription mutations taken before a watch-page request, so
/// its (possibly stale) subscribe state can be ignored if the user toggled a
/// subscription while the request was in flight.
struct SubscriptionStateSnapshot: Sendable {
    let version: Int
    let isMutating: Bool
}

@MainActor
@Observable
final class YouTubeAccountSession {
    enum State: Equatable {
        case loading
        case signedOut
        case signingIn
        case signedIn(AccountInfo)
    }

    private(set) var state: State = .loading
    private(set) var likedVideoIds: Set<String> = []
    private(set) var dislikedVideoIds: Set<String> = []
    private(set) var localHistory: [YouTubeVideo] = []
    private(set) var savedVideos: [YouTubeVideo] = []
    private(set) var subscribedChannelIds: Set<String> = []
    private(set) var channelNotificationPreferences: [String: YouTubeNotificationPreference] = [:]
    private var subscriptionVersion = 0
    private var inFlightSubscriptionChanges = 0
    var isShowingWebLogin = false
    var isShowingAccountSheet = false

    let client: InnerTubeClient
    private let store: YouTubeAuthStore
    private let historyDefaultsKey = "topi.watchHistory.v1"
    private let savedVideosDefaultsKey = "topi.savedVideos.v1"
    private static let subscribedChannelsDefaultsKey = "topi.subscribedChannels.v1"
    private static let notificationPrefsDefaultsKey = "topi.notificationPrefs.v1"
    private let maxLocalHistoryCount = 200
    private var hasLoadedSession = false

    init(
        client: InnerTubeClient = InnerTubeClient(config: .youtube),
        store: YouTubeAuthStore = YouTubeAuthStore()
    ) {
        self.client = client
        self.store = store
        self.localHistory = Self.loadPersistedHistory(key: historyDefaultsKey)
        self.savedVideos = Self.loadPersistedHistory(key: savedVideosDefaultsKey)
        self.subscribedChannelIds = Set(
            UserDefaults.standard.stringArray(forKey: Self.subscribedChannelsDefaultsKey) ?? []
        )
        let storedPrefs = UserDefaults.standard.dictionary(forKey: Self.notificationPrefsDefaultsKey) ?? [:]
        self.channelNotificationPreferences = storedPrefs.compactMapValues {
            ($0 as? String).flatMap(YouTubeNotificationPreference.init(rawValue:))
        }
    }

    var isSignedIn: Bool {
        if case .signedIn = state { return true }
        return false
    }

    var account: AccountInfo? {
        if case .signedIn(let info) = state { return info }
        return nil
    }

    func loadSavedSessionIfNeeded() async {
        guard !hasLoadedSession else { return }
        hasLoadedSession = true
        await loadSavedSession()
    }

    func loadSavedSession() async {
        do {
            await client.loadState(from: store)
            guard await client.currentAuth() != .guest else {
                state = .signedOut
                return
            }
            try await verifyAccount()
        } catch {
            await client.updateAuth(.guest)
            TopiLog.auth.error("Saved YouTube session could not be verified: \(error.localizedDescription, privacy: .public)")
            state = .signedOut
        }
    }

    func requestSignIn() {
        if case .signedOut = state {
            state = .signingIn
        }
        isShowingWebLogin = true
    }

    func cancelSignIn() {
        isShowingWebLogin = false
        if case .signingIn = state {
            state = .signedOut
        }
    }

    func finishLogin(with session: (cookies: [String: String], sapisid: String)) async {
        isShowingWebLogin = false
        let auth = AuthState(cookies: session.cookies, sapisid: session.sapisid)
        do {
            try await store.save(auth)
            await client.updateAuth(auth)
            try await verifyAccount()
        } catch {
            try? await store.clear()
            await client.updateAuth(.guest)
            state = .signedOut
            TopiLog.auth.error("YouTube login verification failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func signOut() async {
        do {
            try await store.clear()
        } catch {
            TopiLog.auth.error("Could not clear YouTube session: \(error.localizedDescription, privacy: .public)")
        }
        await clearWebCookies()
        await client.updateAuth(.guest)
        likedVideoIds.removeAll()
        dislikedVideoIds.removeAll()
        subscribedChannelIds.removeAll()
        channelNotificationPreferences.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.subscribedChannelsDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.notificationPrefsDefaultsKey)
        state = .signedOut
    }

    // MARK: - Likes

    func isLiked(_ videoId: String) -> Bool {
        likedVideoIds.contains(videoId)
    }

    func isDisliked(_ videoId: String) -> Bool {
        dislikedVideoIds.contains(videoId)
    }

    func markLikedVideos(_ videos: [YouTubeVideo]) {
        for video in videos {
            likedVideoIds.insert(video.videoId)
            dislikedVideoIds.remove(video.videoId)
        }
    }

    func toggleLike(for video: YouTubeVideo) async {
        guard isSignedIn else {
            requestSignIn()
            return
        }
        let videoId = video.videoId
        let wasLiked = likedVideoIds.contains(videoId)
        let wasDisliked = dislikedVideoIds.contains(videoId)

        if wasLiked {
            likedVideoIds.remove(videoId)
        } else {
            likedVideoIds.insert(videoId)
            dislikedVideoIds.remove(videoId)
        }

        do {
            if wasLiked {
                _ = try await client.unlike(videoId: videoId, client: .web)
            } else {
                _ = try await client.like(videoId: videoId, client: .web)
            }
        } catch {
            if wasLiked {
                likedVideoIds.insert(videoId)
            } else {
                likedVideoIds.remove(videoId)
            }
            if wasDisliked {
                dislikedVideoIds.insert(videoId)
            }
            TopiLog.library.error("Like toggle failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func toggleDislike(for video: YouTubeVideo) async {
        guard isSignedIn else {
            requestSignIn()
            return
        }
        let videoId = video.videoId
        let wasDisliked = dislikedVideoIds.contains(videoId)
        let wasLiked = likedVideoIds.contains(videoId)

        if wasDisliked {
            dislikedVideoIds.remove(videoId)
        } else {
            dislikedVideoIds.insert(videoId)
            likedVideoIds.remove(videoId)
        }

        do {
            if wasDisliked {
                _ = try await client.unlike(videoId: videoId, client: .web)
            } else {
                _ = try await client.dislike(videoId: videoId, client: .web)
            }
        } catch {
            if wasDisliked {
                dislikedVideoIds.insert(videoId)
            } else {
                dislikedVideoIds.remove(videoId)
            }
            if wasLiked {
                likedVideoIds.insert(videoId)
            }
            TopiLog.library.error("Dislike toggle failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Watch History

    func recordWatch(_ video: YouTubeVideo) {
        guard TopiSettings.shared.saveWatchHistory else { return }
        localHistory.removeAll { $0.videoId == video.videoId }
        localHistory.insert(video, at: 0)
        if localHistory.count > maxLocalHistoryCount {
            localHistory = Array(localHistory.prefix(maxLocalHistoryCount))
        }
        persistHistory()
    }

    func clearLocalHistory() {
        localHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: historyDefaultsKey)
    }

    // MARK: - Saved Videos (local)

    func isSaved(_ videoId: String) -> Bool {
        savedVideos.contains { $0.videoId == videoId }
    }

    func toggleSave(for video: YouTubeVideo) {
        if let index = savedVideos.firstIndex(where: { $0.videoId == video.videoId }) {
            savedVideos.remove(at: index)
        } else {
            savedVideos.insert(video, at: 0)
        }
        persistSavedVideos()
    }

    // MARK: - Subscriptions

    func isSubscribed(_ channelId: String?) -> Bool {
        guard isSignedIn, let channelId, !channelId.isEmpty else { return false }
        return subscribedChannelIds.contains(channelId)
    }

    /// Marks channels seen in the subscriptions feed as subscribed, so the
    /// watch page can show the right pill state for existing subscriptions.
    func markSubscribedChannels(_ channelIds: [String]) {
        let newIds = Set(channelIds.filter { !$0.isEmpty })
        guard !newIds.isSubset(of: subscribedChannelIds) else { return }
        subscribedChannelIds.formUnion(newIds)
        persistSubscribedChannels()
    }

    /// Capture before fetching `/next`, then pass to
    /// `applyRemoteSubscriptionState` so stale responses can’t undo a local
    /// toggle that happened in the meantime.
    func subscriptionStateSnapshot() -> SubscriptionStateSnapshot {
        SubscriptionStateSnapshot(
            version: subscriptionVersion,
            isMutating: inFlightSubscriptionChanges > 0
        )
    }

    /// Applies the watch page’s authoritative subscribe state, including
    /// `false`, so subscriptions removed on the web are reflected locally.
    func applyRemoteSubscriptionState(
        channelId: String,
        isSubscribed: Bool,
        snapshot: SubscriptionStateSnapshot
    ) {
        guard isSignedIn, !channelId.isEmpty else { return }
        guard !snapshot.isMutating,
              snapshot.version == subscriptionVersion else { return }

        let wasSubscribed = subscribedChannelIds.contains(channelId)
        guard wasSubscribed != isSubscribed else { return }

        if isSubscribed {
            subscribedChannelIds.insert(channelId)
        } else {
            subscribedChannelIds.remove(channelId)
        }
        persistSubscribedChannels()
    }

    func toggleSubscription(for channelId: String) async {
        guard !channelId.isEmpty else { return }
        guard isSignedIn else {
            requestSignIn()
            return
        }

        subscriptionVersion &+= 1
        inFlightSubscriptionChanges += 1
        defer {
            inFlightSubscriptionChanges = max(0, inFlightSubscriptionChanges - 1)
        }

        let wasSubscribed = subscribedChannelIds.contains(channelId)
        if wasSubscribed {
            subscribedChannelIds.remove(channelId)
        } else {
            subscribedChannelIds.insert(channelId)
        }
        persistSubscribedChannels()

        do {
            if wasSubscribed {
                _ = try await client.unsubscribe(channelId: channelId, client: .web)
                channelNotificationPreferences.removeValue(forKey: channelId)
                persistNotificationPreferences()
            } else {
                _ = try await client.subscribe(channelId: channelId, client: .web)
            }
        } catch {
            if wasSubscribed {
                subscribedChannelIds.insert(channelId)
            } else {
                subscribedChannelIds.remove(channelId)
            }
            persistSubscribedChannels()
            TopiLog.library.error(
                "Subscription toggle failed for \(channelId, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    // MARK: - Notification preferences

    /// YouTube's default for new subscriptions is Personalized.
    func notificationPreference(for channelId: String?) -> YouTubeNotificationPreference {
        guard let channelId, !channelId.isEmpty else { return .personalized }
        return channelNotificationPreferences[channelId] ?? .personalized
    }

    /// Optimistically applies the preference, then syncs it to YouTube via
    /// `notification/modify_channel_preference`; rolls back on failure.
    func setNotificationPreference(
        _ preference: YouTubeNotificationPreference,
        for channelId: String
    ) async {
        guard isSignedIn, !channelId.isEmpty else { return }
        guard channelNotificationPreferences[channelId] != preference else { return }

        let previous = channelNotificationPreferences[channelId]
        channelNotificationPreferences[channelId] = preference
        persistNotificationPreferences()

        do {
            _ = try await client.setChannelNotificationPreference(
                channelId: channelId,
                preference: preference,
                client: .web
            )
        } catch {
            if let previous {
                channelNotificationPreferences[channelId] = previous
            } else {
                channelNotificationPreferences.removeValue(forKey: channelId)
            }
            persistNotificationPreferences()
            TopiLog.library.error(
                "Notification preference failed for \(channelId, privacy: .public): \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    func registerRemotePlayback(trackingUrl: String) async {
        guard isSignedIn, TopiSettings.shared.saveWatchHistory else { return }
        do {
            try await client.registerPlayback(trackingUrl: trackingUrl, client: .web)
        } catch {
            TopiLog.player.debug("Remote playback tracking failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Helpers

    private func verifyAccount() async throws {
        let account = try await client.accountInfo(client: .web)
        guard account.name != "Guest", !account.name.isEmpty else {
            throw AccountSessionError.accountNotAvailable
        }
        state = .signedIn(account)
    }

    private func clearWebCookies() async {
        let dataStore = WKWebsiteDataStore.default()
        let cookies = await withCheckedContinuation { continuation in
            dataStore.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        for cookie in cookies where cookie.domain.contains("youtube.com") || cookie.domain.contains("google.com") {
            await withCheckedContinuation { continuation in
                dataStore.httpCookieStore.delete(cookie) {
                    continuation.resume()
                }
            }
        }
    }

    private func persistHistory() {
        guard let data = try? JSONEncoder().encode(localHistory) else { return }
        UserDefaults.standard.set(data, forKey: historyDefaultsKey)
    }

    private func persistSavedVideos() {
        guard let data = try? JSONEncoder().encode(savedVideos) else { return }
        UserDefaults.standard.set(data, forKey: savedVideosDefaultsKey)
    }

    private func persistSubscribedChannels() {
        UserDefaults.standard.set(
            Array(subscribedChannelIds),
            forKey: Self.subscribedChannelsDefaultsKey
        )
    }

    private func persistNotificationPreferences() {
        let raw = channelNotificationPreferences.mapValues(\.rawValue)
        UserDefaults.standard.set(raw, forKey: Self.notificationPrefsDefaultsKey)
    }

    private static func loadPersistedHistory(key: String) -> [YouTubeVideo] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([YouTubeVideo].self, from: data) else {
            return []
        }
        return decoded
    }
}

private enum AccountSessionError: Error {
    case accountNotAvailable
}
