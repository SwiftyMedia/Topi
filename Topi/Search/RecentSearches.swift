//
//  RecentSearches.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import Observation

/// Searches you've run, newest first, kept on this device only.
@MainActor
@Observable
final class RecentSearches {
    static let shared = RecentSearches()

    private static let defaultsKey = "youtube.recentSearches"
    private static let limit = 30

    private(set) var queries: [String]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        queries = defaults.stringArray(forKey: Self.defaultsKey) ?? []
    }

    /// Moves `query` to the top, replacing any copy that differs only in case.
    func add(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        queries.removeAll { $0.caseInsensitiveCompare(query) == .orderedSame }
        queries.insert(query, at: 0)
        if queries.count > Self.limit {
            queries.removeLast(queries.count - Self.limit)
        }
        save()
    }

    func remove(_ query: String) {
        queries.removeAll { $0 == query }
        save()
    }

    func clear() {
        queries = []
        save()
    }

    /// Recent searches that start with what's typed (word starts count too).
    func matching(_ text: String, limit: Int = 3) -> [String] {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return [] }
        return Array(queries.filter { query in
            let lower = query.lowercased()
            return lower != text && (lower.hasPrefix(text) || lower.contains(" " + text))
        }.prefix(limit))
    }

    private func save() {
        defaults.set(queries, forKey: Self.defaultsKey)
    }
}
