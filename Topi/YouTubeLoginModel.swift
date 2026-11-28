import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class YouTubeLoginModel {
    enum State: Equatable {
        case loading
        case signedOut
        case signingIn
        case signedIn(AccountInfo)
    }

    private(set) var state: State = .loading
    private(set) var recommendations: [YouTubeVideo] = []
    private(set) var isLoadingRecommendations = false
    private(set) var recommendationError: String?
    private let client: InnerTubeClient
    private let store: YouTubeAuthStore

    init(
        client: InnerTubeClient = InnerTubeClient(config: .youtube),
        store: YouTubeAuthStore = YouTubeAuthStore()
    ) {
        self.client = client
        self.store = store
    }

    func loadSavedSession() async {
        do {
            await client.loadState(from: store)
            guard await client.currentAuth() != .guest else {
                state = .signedOut
                await refreshHome()
                return
            }
            try await verifyAccount()
            await refreshHome()
        } catch {
            await client.updateAuth(.guest)
            TopiLog.auth.error("Saved YouTube session could not be verified: \(error.localizedDescription, privacy: .public)")
            state = .signedOut
            await refreshHome()
        }
    }

    func beginLogin() {
        state = .signingIn
    }

    func finishLogin(with session: (cookies: [String: String], sapisid: String)) async {
        let auth = AuthState(cookies: session.cookies, sapisid: session.sapisid)
        do {
            try await store.save(auth)
            await client.updateAuth(auth)
            try await verifyAccount()
            await refreshHome()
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
        await client.updateAuth(.guest)
        state = .signedOut
        await refreshHome()
    }

    func refreshHome() async {
        guard !isLoadingRecommendations else {
            TopiLog.home.debug("Skipping refresh because another home request is already running")
            return
        }
        isLoadingRecommendations = true
        recommendationError = nil
        defer { isLoadingRecommendations = false }

        do {
            let response = try await client.browse(
                browseId: YouTubeFeeds.home,
                client: .web
            )
            let parsedVideos = YouTubeFeedParser.videos(in: response)
            let shelves = YouTubeFeedParser.shelves(in: response)
            let shelfVideos = shelves.flatMap(\.videos)
            recommendations = parsedVideos.isEmpty ? shelfVideos : parsedVideos
        } catch {
            recommendationError = "Recommendations are unavailable right now."
            TopiLog.home.error("YouTube home feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func verifyAccount() async throws {
        let account = try await client.accountInfo()
        guard account.name != "Guest", !account.name.isEmpty else {
            throw LoginError.accountNotAvailable
        }
        state = .signedIn(account)
    }
}

private enum LoginError: Error {
    case accountNotAvailable
}
