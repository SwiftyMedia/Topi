//
//  PlaybackProgressStore.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import Foundation

/// Remembers where each video was left off so replays can resume.
@MainActor
final class PlaybackProgressStore {
    static let shared = PlaybackProgressStore()

    private static let defaultsKey = "topi.playbackProgress.v1"

    private let defaults = UserDefaults.standard
    private var progress: [String: Double]

    private init() {
        let stored = defaults.dictionary(forKey: Self.defaultsKey) ?? [:]
        progress = stored.compactMapValues { $0 as? Double }
    }

    func position(for videoId: String) -> Double? {
        progress[videoId]
    }

    func save(_ seconds: Double, for videoId: String) {
        guard seconds.isFinite, seconds > 0 else { return }
        if let existing = progress[videoId], abs(existing - seconds) < 0.5 {
            return
        }
        progress[videoId] = seconds
        persist()
    }

    func remove(for videoId: String) {
        guard progress.removeValue(forKey: videoId) != nil else { return }
        persist()
    }

    func clear() {
        guard !progress.isEmpty else { return }
        progress.removeAll()
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    private func persist() {
        defaults.set(progress, forKey: Self.defaultsKey)
    }
}
