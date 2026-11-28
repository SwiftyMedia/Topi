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

@MainActor
@Observable
final class TopiSettings {
    static let shared = TopiSettings()

    private enum Keys {
        static let videoQuality = "topi.settings.videoQuality"
        static let saveWatchHistory = "topi.settings.saveWatchHistory"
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
    }
}
