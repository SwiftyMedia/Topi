//
//  YouTubeAuthStore.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import SwiftyTube

actor YouTubeAuthStore: AuthStateProvider {
    private let secureStore: SecureStore
    private let key = "youtube-auth-state"

    init(service: String = "com.topi.app.auth") {
        secureStore = SecureStore(service: service)
    }

    func save(_ state: AuthState) throws {
        let data = try JSONEncoder().encode(state)
        try secureStore.save(data, for: key)
    }

    func clear() throws {
        try secureStore.delete(for: key)
    }

    private func load() -> AuthState? {
        guard let data = try? secureStore.load(for: key) else { return nil }
        return try? JSONDecoder().decode(AuthState.self, from: data)
    }

    func cookies() async -> [String: String] { load()?.cookies ?? [:] }
    func sapisid() async -> String? { load()?.sapisid }
    func visitorData() async -> String? { load()?.visitorData }
    func dataSyncId() async -> String? { load()?.dataSyncId }
    func authUserIndex() async -> Int? { load()?.authUserIndex }
    func pageId() async -> String? { load()?.pageId }
}
