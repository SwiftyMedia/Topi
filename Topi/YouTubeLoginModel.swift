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
        case failed(String)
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
                TopiLog.home.notice("Saved session is guest; loading public recommendations")
                state = .signedOut
                await refreshHome()
                return
            }
            try await verifyAccount()
            TopiLog.home.notice("Saved session verified; loading personalized recommendations")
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
            TopiLog.auth.notice("YouTube login completed")
        } catch {
            try? await store.clear()
            await client.updateAuth(.guest)
            state = .failed("We couldn’t verify this YouTube account. Please try again.")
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
            let auth = await client.currentAuth()
            let mode = auth.cookies.isEmpty ? "guest" : "authenticated"
            TopiLog.home.notice("Fetching home feed browseId=\(YouTubeFeeds.home) mode=\(mode) client=WEB")
            let response = try await client.browse(
                browseId: YouTubeFeeds.home,
                client: .web
            )
            let parsedVideos = YouTubeFeedParser.videos(in: response)
            let shelves = YouTubeFeedParser.shelves(in: response)
            let shelfVideos = shelves.flatMap(\.videos)
            recommendations = parsedVideos.isEmpty ? shelfVideos : parsedVideos
            let responseKeys = response.keys.sorted().joined(separator: ",")
            let shelfTitles = shelves.compactMap(\.title).joined(separator: " | ")
            let diagnostics =
                "Home feed response keys=[\(responseKeys)] shelves=\(shelves.count) "
                    + "videos=\(parsedVideos.count) shelfVideos=\(shelfVideos.count) "
                    + "selected=\(recommendations.count)"
            TopiLog.home.notice("\(diagnostics, privacy: .public)")
            if !shelfTitles.isEmpty {
                TopiLog.home.debug("Home feed shelf titles=\(shelfTitles)")
            }
            if let first = recommendations.first {
                TopiLog.home.debug("First recommendation id=\(first.videoId) title=\(first.title)")
            }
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
