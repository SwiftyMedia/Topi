//
//  YouTubeAccountSession.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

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

/// Display metadata cached for a subscribed channel.
struct ChannelSubscriptionInfo: Codable, Sendable, Hashable {
    var title: String?
    var thumbnailURL: String?
    var handle: String?

    init(title: String? = nil, thumbnailURL: String? = nil, handle: String? = nil) {
        self.title = title
        self.thumbnailURL = thumbnailURL
        self.handle = handle
    }

    init(video: YouTubeVideo) {
        self.init(
            title: video.channelTitle,
            thumbnailURL: video.channelAvatarURL
        )
    }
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
    private(set) var channelSubscriptions: [String: ChannelSubscriptionInfo] = [:]
    private(set) var channelNotificationPreferences: [String: YouTubeNotificationPreference] = [:]
    /// Videos marked "Not interested" this session, with the feedback that
    /// was sent so it can be undone. Their rows show "Video removed".
    private(set) var notInterestedVideos: [String: YouTubeFeedback] = [:]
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
    /// Last auth state written to the Keychain, so unchanged cookies aren't
    /// rewritten every time the app leaves the foreground.
    private var lastPersistedAuth: AuthState?

    init(
        client: InnerTubeClient = InnerTubeClient(config: .youtube),
        store: YouTubeAuthStore = YouTubeAuthStore()
    ) {
        self.client = client
        self.store = store
        self.localHistory = Self.loadPersistedHistory(key: historyDefaultsKey)
        self.savedVideos = Self.loadPersistedHistory(key: savedVideosDefaultsKey)
        if let stored = UserDefaults.standard.dictionary(forKey: Self.subscribedChannelsDefaultsKey) {
            self.channelSubscriptions = stored.compactMapValues { value in
                guard let dict = value as? [String: Any] else { return nil }
                return ChannelSubscriptionInfo(
                    title: dict["title"] as? String,
                    thumbnailURL: dict["thumbnailURL"] as? String,
                    handle: dict["handle"] as? String
                )
            }
        } else if let legacyIds = UserDefaults.standard.stringArray(forKey: Self.subscribedChannelsDefaultsKey) {
            // Migrate the old id-only format; details fill in from feeds/watch.
            self.channelSubscriptions = Dictionary(
                uniqueKeysWithValues: legacyIds.map { ($0, ChannelSubscriptionInfo()) }
            )
        }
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
        await client.loadState(from: store)
        let saved = await client.currentAuth()
        guard saved != .guest else {
            state = .signedOut
            return
        }
        lastPersistedAuth = saved

        do {
            try await verifyAccount()
            return
        } catch AccountSessionError.accountNotAvailable {
            // Cookies are present but the account menu answers as a guest:
            // the rotating tokens went stale. Google reissues them through a
            // silent accounts.google.com round trip.
            TopiLog.auth.notice("Saved YouTube session looks stale; trying a silent token refresh")
            if await refreshStaleSession(from: saved) { return }
            // Google didn't accept the session, so it can't be revived.
            // Forget it so the next launch doesn't retry the slow round trip.
            try? await store.clear()
            lastPersistedAuth = nil
        } catch {
            // Network and server errors keep the saved session for next time.
            TopiLog.auth.error("Saved YouTube session could not be verified: \(error.localizedDescription, privacy: .public)")
        }
        await client.updateAuth(.guest)
        state = .signedOut
    }

    /// Writes the client's current auth to the Keychain. YouTube rotates the
    /// `__Secure-*PSIDTS`/`PSIDCC` cookies on mutations and the client
    /// absorbs them in memory; without saving them, the next launch starts
    /// from stale cookies and the session eventually drops to signed out.
    func persistRotatedAuth() async {
        guard isSignedIn else { return }
        let auth = await client.currentAuth()
        guard auth != .guest, !auth.cookies.isEmpty, auth != lastPersistedAuth else { return }
        do {
            try await store.save(auth)
            lastPersistedAuth = auth
        } catch {
            TopiLog.auth.error("Could not save rotated YouTube cookies: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Runs SwiftyTube's silent token refresh and adopts the reissued cookies
    /// if they verify. Returns false when a real sign-in is needed.
    private func refreshStaleSession(from saved: AuthState) async -> Bool {
        let reissued = await SessionTokenRefresher.shared.refreshRotatedTokens(baseCookies: saved.cookies)
        guard !reissued.isEmpty,
              let sapisid = SessionImporter.extractSAPISID(from: reissued) else {
            return false
        }
        var refreshed = saved
        refreshed.cookies = reissued
        refreshed.sapisid = sapisid
        await client.updateAuth(refreshed)
        do {
            try await verifyAccount()
            try await store.save(refreshed)
            lastPersistedAuth = refreshed
            TopiLog.auth.notice("Silent YouTube token refresh succeeded")
            return true
        } catch {
            TopiLog.auth.error("Refreshed YouTube session still failed: \(error.localizedDescription, privacy: .public)")
            return false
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
            lastPersistedAuth = auth
            await client.updateAuth(auth)
            try await verifyAccount()
        } catch {
            try? await store.clear()
            lastPersistedAuth = nil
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
        lastPersistedAuth = nil
        await clearWebCookies()
        await client.updateAuth(.guest)
        likedVideoIds.removeAll()
        dislikedVideoIds.removeAll()
        channelSubscriptions.removeAll()
        channelNotificationPreferences.removeAll()
        notInterestedVideos.removeAll()
        playlistMembershipCache.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.subscribedChannelsDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.notificationPrefsDefaultsKey)
        state = .signedOut
    }

    // MARK: - Subscriptions

    func isSubscribed(_ channelId: String?) -> Bool {
        guard isSignedIn, let channelId, !channelId.isEmpty else { return false }
        return channelSubscriptions[channelId] != nil
    }

    /// Channels for the subscriptions screen, sorted by display title.
    var subscribedChannelsList: [(id: String, info: ChannelSubscriptionInfo)] {
        channelSubscriptions
            .map { (id: $0.key, info: $0.value) }
            .sorted { ($0.info.title ?? $0.id) < ($1.info.title ?? $1.id) }
    }

    /// Marks channels seen in the subscriptions feed as subscribed, so the
    /// watch page can show the right pill state for existing subscriptions.
    /// Video rows carry the channel title/avatar used by the subscriptions
    /// screen; existing details are kept when a row lacks them.
    func markSubscribedChannels(_ videos: [YouTubeVideo]) {
        var changed = false
        for video in videos {
            guard let channelId = video.channelId, !channelId.isEmpty else { continue }
            let info = ChannelSubscriptionInfo(video: video)
            if channelSubscriptions[channelId] == nil {
                channelSubscriptions[channelId] = info
                changed = true
            } else if let existing = channelSubscriptions[channelId] {
                var merged = existing
                if merged.title == nil { merged.title = info.title }
                if merged.thumbnailURL == nil { merged.thumbnailURL = info.thumbnailURL }
                if merged != existing {
                    channelSubscriptions[channelId] = merged
                    changed = true
                }
            }
        }
        if changed { persistSubscribedChannels() }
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
        snapshot: SubscriptionStateSnapshot,
        details: ChannelSubscriptionInfo? = nil
    ) {
        guard isSignedIn, !channelId.isEmpty else { return }
        guard !snapshot.isMutating,
              snapshot.version == subscriptionVersion else { return }

        let wasSubscribed = channelSubscriptions[channelId] != nil
        guard wasSubscribed != isSubscribed else { return }

        if isSubscribed {
            channelSubscriptions[channelId] = details ?? ChannelSubscriptionInfo()
        } else {
            channelSubscriptions.removeValue(forKey: channelId)
        }
        persistSubscribedChannels()
    }

    func toggleSubscription(
        for channelId: String,
        details: ChannelSubscriptionInfo? = nil
    ) async {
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

        let previousInfo = channelSubscriptions[channelId]
        let wasSubscribed = previousInfo != nil
        if wasSubscribed {
            channelSubscriptions.removeValue(forKey: channelId)
        } else {
            channelSubscriptions[channelId] = details ?? ChannelSubscriptionInfo()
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
            if let previousInfo {
                channelSubscriptions[channelId] = previousInfo
            } else {
                channelSubscriptions.removeValue(forKey: channelId)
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
    /// `videoId` should be one of the channel's videos when known (the
    /// endpoint's params are minted per watch page); otherwise one is
    /// resolved from the channel page.
    func setNotificationPreference(
        _ preference: YouTubeNotificationPreference,
        for channelId: String,
        videoId: String? = nil
    ) async {
        guard isSignedIn, !channelId.isEmpty else { return }
        guard channelNotificationPreferences[channelId] != preference else { return }

        let previous = channelNotificationPreferences[channelId]
        channelNotificationPreferences[channelId] = preference
        persistNotificationPreferences()

        do {
            let resolvedVideoId: String
            if let videoId {
                resolvedVideoId = videoId
            } else {
                resolvedVideoId = try await channelVideoId(for: channelId)
            }
            _ = try await client.setChannelNotificationPreference(
                videoId: resolvedVideoId,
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

    /// Any video id on the channel's page — the notification endpoint's
    /// params are minted per watch page, so one of its videos is required.
    private func channelVideoId(for channelId: String) async throws -> String {
        let json = try await client.browse(browseId: channelId, client: .web)
        var stack: [Any] = [json]
        while let node = stack.popLast() {
            if let dict = node as? [String: Any] {
                if let videoId = dict["videoId"] as? String, videoId.count == 11 {
                    return videoId
                }
                stack.append(contentsOf: dict.values)
            } else if let array = node as? [Any] {
                stack.append(contentsOf: array)
            }
        }
        throw AccountSessionError.channelVideoNotFound
    }

    // MARK: - Playlists

    /// Playlist `browseId` for the user's playlist aggregation page.
    static let playlistAggregationBrowseId = "FEplaylist_aggregation"

    /// The user's playlists (Watch Later excluded — it's a fixed row in the
    /// picker). Requires a signed-in session.
    func userPlaylists() async throws -> [YouTubePlaylist] {
        let json = try await client.browse(
            browseId: Self.playlistAggregationBrowseId,
            client: .web
        )
        return YouTubeFeedParser.playlists(in: json)
    }

    /// Adds a video to a playlist via `browse/edit_playlist`.
    /// Accepts raw ids or `VL`-prefixed browse ids (and `WL` for Watch Later).
    func addVideoToPlaylist(_ video: YouTubeVideo, playlistId: String) async throws {
        guard isSignedIn else {
            requestSignIn()
            throw CancellationError()
        }
        var id = playlistId
        if id.hasPrefix("VL") { id = String(id.dropFirst(2)) }
        let actions = PlaylistEditAction.dictionaries([.addVideo(videoId: video.videoId)])
        _ = try await client.editPlaylist(playlistId: id, actions: actions, client: .web)
        playlistMembershipCache["\(id)|\(video.videoId)"] = true
    }

    /// In-memory "does this playlist contain this video" cache. Keyed
    /// "playlistId|videoId" with playlist ids normalized (no VL prefix).
    /// Cleared on sign-out; positives are also set eagerly by
    /// `addVideoToPlaylist`.
    private var playlistMembershipCache: [String: Bool] = [:]

    /// Whether `videoId` appears in the playlist. YouTube has no membership
    /// endpoint, so this pages the playlist's `VL` browse until the video is
    /// found or pages run out (capped). Results are cached in memory.
    func playlistContainsVideo(_ videoId: String, playlistId: String) async -> Bool {
        var id = playlistId
        if id.hasPrefix("VL") { id = String(id.dropFirst(2)) }
        let key = "\(id)|\(videoId)"
        if let cached = playlistMembershipCache[key] { return cached }

        var found = false
        var token: String?
        var pages = 0
        repeat {
            let json: [String: Any]
            do {
                if let token {
                    json = try await client.browse(continuation: token, client: .web)
                } else {
                    json = try await client.browse(
                        browseId: YouTubeFeeds.playlistBrowseId(id),
                        client: .web
                    )
                }
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { return false }
                TopiLog.library.error(
                    "Playlist membership check failed for \(id, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
                return false
            }
            if YouTubeFeedParser.videos(in: json).contains(where: { $0.videoId == videoId }) {
                found = true
                break
            }
            let next = YouTubeFeedParser.continuation(in: json)
            token = (next != token) ? next : nil
            pages += 1
        } while token != nil && pages < 5

        playlistMembershipCache[key] = found
        return found
    }

    /// Removes a video from a playlist. Pages the playlist to find the
    /// entry's `setVideoId` (required by `ACTION_REMOVE_VIDEO`), then edits.
    func removeVideoFromPlaylist(_ video: YouTubeVideo, playlistId: String) async throws {
        guard isSignedIn else {
            requestSignIn()
            throw CancellationError()
        }
        var id = playlistId
        if id.hasPrefix("VL") { id = String(id.dropFirst(2)) }

        var setVideoId: String?
        var token: String?
        var pages = 0
        repeat {
            let json: [String: Any]
            if let token {
                json = try await client.browse(continuation: token, client: .web)
            } else {
                json = try await client.browse(
                    browseId: YouTubeFeeds.playlistBrowseId(id),
                    client: .web
                )
            }
            if let found = YouTubeFeedParser.setVideoId(forVideoId: video.videoId, in: json) {
                setVideoId = found
                break
            }
            let next = YouTubeFeedParser.continuation(in: json)
            token = (next != token) ? next : nil
            pages += 1
        } while token != nil && pages < 10

        guard let setVideoId else {
            throw NSError(
                domain: "Topi.Playlists",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Video wasn’t found in that playlist."]
            )
        }

        let actions = PlaylistEditAction.dictionaries([.removeVideo(setVideoId: setVideoId)])
        _ = try await client.editPlaylist(playlistId: id, actions: actions, client: .web)
        playlistMembershipCache["\(id)|\(video.videoId)"] = false
    }

    /// Creates a playlist and returns its id, or nil if the response didn't
    /// carry one.
    func createPlaylist(title: String) async throws -> String? {
        guard isSignedIn else {
            requestSignIn()
            throw CancellationError()
        }
        let json = try await client.createPlaylist(title: title, client: .web)
        return PlaylistEditAction.extractPlaylistId(from: json)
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
        let raw = channelSubscriptions.mapValues { info in
            [
                "title": info.title ?? "",
                "thumbnailURL": info.thumbnailURL ?? "",
                "handle": info.handle ?? ""
            ] as [String: String]
        }
        UserDefaults.standard.set(raw, forKey: Self.subscribedChannelsDefaultsKey)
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
    case channelVideoNotFound
}

// MARK: - Not interested

extension YouTubeAccountSession {
    func isNotInterested(_ videoId: String) -> Bool {
        notInterestedVideos[videoId] != nil
    }

    /// Tells YouTube to stop recommending the video. The row is replaced
    /// right away and comes back if YouTube refuses.
    func markNotInterested(_ video: YouTubeVideo) async {
        guard let feedback = video.notInterested else { return }
        guard isSignedIn else {
            requestSignIn()
            return
        }
        notInterestedVideos[video.videoId] = feedback
        do {
            guard try await client.sendFeedback(feedback, client: .web) else {
                throw InnerTubeError.decodingFailed
            }
        } catch {
            notInterestedVideos[video.videoId] = nil
            ToastCenter.shared.show("Couldn’t remove the video", systemImage: "exclamationmark.circle")
            TopiLog.library.error("Not interested failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Takes "Not interested" back, the "Undo" on the removed row.
    func undoNotInterested(_ videoId: String) async {
        guard let feedback = notInterestedVideos[videoId], feedback.undoToken != nil else { return }
        notInterestedVideos[videoId] = nil
        do {
            guard try await client.sendFeedback(feedback, undo: true, client: .web) else {
                throw InnerTubeError.decodingFailed
            }
        } catch {
            notInterestedVideos[videoId] = feedback
            ToastCenter.shared.show("Couldn’t undo", systemImage: "exclamationmark.circle")
            TopiLog.library.error("Undo Not interested failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - Likes, history and saved videos

extension YouTubeAccountSession {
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
        var video = video
        // A recommendation's feedback token means nothing in history.
        video.notInterested = nil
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
            var video = video
            video.notInterested = nil
            savedVideos.insert(video, at: 0)
        }
        persistSavedVideos()
    }
}
