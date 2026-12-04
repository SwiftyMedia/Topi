//
//  PlaybackProgressStore.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import Foundation
import Observation

/// Remembers where each video was left off so replays can resume, and how
/// much of it was watched for the red bar under thumbnails.
@MainActor
@Observable
final class PlaybackProgressStore {
    static let shared = PlaybackProgressStore()

    private static let defaultsKey = "topi.playbackProgress.v1"
    private static let fractionsKey = "topi.playbackFraction.v1"

    @ObservationIgnored private let defaults = UserDefaults.standard
    private var progress: [String: Double]
    /// Share of the video watched, 0...1. Kept after a video is finished
    /// (as 1) so its thumbnail still shows it as watched.
    private var fractions: [String: Double]

    private init() {
        progress = (defaults.dictionary(forKey: Self.defaultsKey) ?? [:]).compactMapValues { $0 as? Double }
        fractions = (defaults.dictionary(forKey: Self.fractionsKey) ?? [:]).compactMapValues { $0 as? Double }
    }

    func position(for videoId: String) -> Double? {
        progress[videoId]
    }

    /// How much of the video has been watched, for its thumbnail. Falls back
    /// to the saved position for progress saved before fractions were kept.
    func watchedFraction(for videoId: String, durationSeconds: Int?) -> Double? {
        if let fraction = fractions[videoId] { return fraction }
        guard let position = progress[videoId], let durationSeconds, durationSeconds > 0 else { return nil }
        return min(position / Double(durationSeconds), 1)
    }

    func save(_ seconds: Double, duration: Double, for videoId: String) {
        guard seconds.isFinite, seconds > 0 else { return }
        if let existing = progress[videoId], abs(existing - seconds) < 0.5 {
            return
        }
        progress[videoId] = seconds
        if duration.isFinite, duration > 0 {
            fractions[videoId] = min(seconds / duration, 1)
        }
        persist()
    }

    /// Watched to the end: the next play starts over, and the thumbnail
    /// shows a full bar.
    func markFinished(_ videoId: String) {
        guard progress[videoId] != nil || fractions[videoId] != 1 else { return }
        progress.removeValue(forKey: videoId)
        fractions[videoId] = 1
        persist()
    }

    func remove(for videoId: String) {
        let hadPosition = progress.removeValue(forKey: videoId) != nil
        let hadFraction = fractions.removeValue(forKey: videoId) != nil
        guard hadPosition || hadFraction else { return }
        persist()
    }

    func clear() {
        guard !progress.isEmpty || !fractions.isEmpty else { return }
        progress.removeAll()
        fractions.removeAll()
        defaults.removeObject(forKey: Self.defaultsKey)
        defaults.removeObject(forKey: Self.fractionsKey)
    }

    private func persist() {
        defaults.set(progress, forKey: Self.defaultsKey)
        defaults.set(fractions, forKey: Self.fractionsKey)
    }
}
