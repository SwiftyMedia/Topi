//
//  TopiSettings.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import SwiftyTube

enum TopiVideoQuality: String, CaseIterable, Identifiable {
    case p360 = "360p"
    case p480 = "480p"
    case p720 = "720p"
    case p1080 = "1080p"

    var id: String { rawValue }

    var swiftyTubeQuality: VideoQuality {
        switch self {
        case .p360: return .p360
        case .p480: return .p480
        case .p720: return .p720
        case .p1080: return .p1080
        }
    }
}

enum TopiPlaybackSpeed: Double, CaseIterable, Identifiable {
    case half = 0.5
    case threeQuarters = 0.75
    case normal = 1
    case oneAndQuarter = 1.25
    case oneAndHalf = 1.5
    case oneAndThreeQuarters = 1.75
    case double = 2

    var id: Double { rawValue }

    var label: String { Self.label(for: rawValue) }

    static func label(for speed: Double) -> String {
        String(format: "%g×", speed)
    }
}

@MainActor
@Observable
final class TopiSettings {
    static let shared = TopiSettings()

    private enum Keys {
        static let videoQuality = "topi.settings.videoQuality"
        static let saveWatchHistory = "topi.settings.saveWatchHistory"
        static let playbackSpeed = "topi.settings.playbackSpeed"
        static let autoplayNext = "topi.settings.autoplayNext"
    }

    var videoQuality: TopiVideoQuality {
        didSet {
            UserDefaults.standard.set(videoQuality.rawValue, forKey: Keys.videoQuality)
        }
    }

    var saveWatchHistory: Bool {
        didSet {
            UserDefaults.standard.set(saveWatchHistory, forKey: Keys.saveWatchHistory)
        }
    }

    var playbackSpeed: Double {
        didSet {
            UserDefaults.standard.set(playbackSpeed, forKey: Keys.playbackSpeed)
        }
    }

    var autoplayNext: Bool {
        didSet {
            UserDefaults.standard.set(autoplayNext, forKey: Keys.autoplayNext)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let rawQuality = defaults.string(forKey: Keys.videoQuality),
           let parsed = TopiVideoQuality(rawValue: rawQuality) {
            self.videoQuality = parsed
        } else {
            self.videoQuality = .p720
        }

        if defaults.object(forKey: Keys.saveWatchHistory) != nil {
            self.saveWatchHistory = defaults.bool(forKey: Keys.saveWatchHistory)
        } else {
            self.saveWatchHistory = true
        }

        let storedSpeed = defaults.double(forKey: Keys.playbackSpeed)
        self.playbackSpeed = storedSpeed > 0 ? min(max(storedSpeed, 0.25), 3) : 1

        self.autoplayNext = defaults.object(forKey: Keys.autoplayNext) == nil
            ? true
            : defaults.bool(forKey: Keys.autoplayNext)
    }
}
