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
                return
            }
            try await verifyAccount()
        } catch {
            TopiLog.auth.error("Saved YouTube session could not be verified: \(error.localizedDescription, privacy: .public)")
            state = .signedOut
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
