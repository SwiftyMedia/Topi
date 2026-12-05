//
//  TopiSettings.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Network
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

/// What the Home and Subscriptions feeds do with videos you've finished.
enum TopiWatchedVideos: String, CaseIterable, Identifiable {
    case show
    case dim
    case hide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .show: return "Show"
        case .dim: return "Dim"
        case .hide: return "Hide"
        }
    }
}

/// Light, dark, or whatever the device uses.
enum AppearanceTheme: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

@MainActor
@Observable
final class TopiSettings {
    static let shared = TopiSettings()

    private enum Keys {
        static let videoQuality = "topi.settings.videoQuality"
        static let cellularQuality = "topi.settings.cellularQuality"
        static let saveWatchHistory = "topi.settings.saveWatchHistory"
        static let sendWatchActivity = "topi.settings.sendWatchActivity"
        static let saveSearchHistory = "topi.settings.saveSearchHistory"
        static let playbackSpeed = "topi.settings.playbackSpeed"
        static let autoplayNext = "topi.settings.autoplayNext"
        static let skipSeconds = "topi.settings.skipSeconds"
        static let resumePlayback = "topi.settings.resumePlayback"
        static let captionsOn = "topi.settings.captionsOn"
        static let captionLanguage = "topi.settings.captionLanguage"
        static let rememberAudioOnly = "topi.settings.rememberAudioOnly"
        static let lastAudioOnly = "topi.settings.lastAudioOnly"
        static let hideShorts = "topi.settings.hideShorts"
        static let watchedVideos = "topi.settings.watchedVideos"
        static let region = "topi.settings.region"
        static let sponsorBlockOn = "topi.settings.sponsorBlockOn"
        static let sponsorBlockActions = "topi.settings.sponsorBlockActions"
        static let returnDislikesOn = "topi.settings.returnDislikesOn"
        static let theme = "topi.settings.theme"
        static let hapticsOn = "topi.settings.hapticsOn"
    }

    /// Double-tap and lock screen skips, in seconds.
    static let skipChoices = [5, 10, 15, 30]

    @ObservationIgnored private let defaults = UserDefaults.standard

    // MARK: Playback

    /// Quality on Wi‑Fi (and any connection that isn't metered).
    var wifiQuality: TopiVideoQuality {
        didSet { defaults.set(wifiQuality.rawValue, forKey: Keys.videoQuality) }
    }

    /// Quality on mobile data and personal hotspots.
    var cellularQuality: TopiVideoQuality {
        didSet { defaults.set(cellularQuality.rawValue, forKey: Keys.cellularQuality) }
    }

    /// The quality for the connection in use. Changing it from the player
    /// changes that connection's setting.
    var videoQuality: TopiVideoQuality {
        get { NetworkMonitor.shared.isMetered ? cellularQuality : wifiQuality }
        set {
            if NetworkMonitor.shared.isMetered {
                cellularQuality = newValue
            } else {
                wifiQuality = newValue
            }
        }
    }

    var playbackSpeed: Double {
        didSet { defaults.set(playbackSpeed, forKey: Keys.playbackSpeed) }
    }

    var autoplayNext: Bool {
        didSet { defaults.set(autoplayNext, forKey: Keys.autoplayNext) }
    }

    var skipSeconds: Int {
        didSet { defaults.set(skipSeconds, forKey: Keys.skipSeconds) }
    }

    /// Videos pick up where they were left; off, they always start at 0:00.
    var resumePlayback: Bool {
        didSet { defaults.set(resumePlayback, forKey: Keys.resumePlayback) }
    }

    /// Audio only stays on from one video, and launch, to the next.
    var rememberAudioOnly: Bool {
        didSet { defaults.set(rememberAudioOnly, forKey: Keys.rememberAudioOnly) }
    }

    /// Whether audio only was on last, for `rememberAudioOnly`.
    var lastAudioOnly: Bool {
        didSet { defaults.set(lastAudioOnly, forKey: Keys.lastAudioOnly) }
    }

    // MARK: Captions

    /// Captions turn on by themselves when a video has them.
    var captionsOn: Bool {
        didSet { defaults.set(captionsOn, forKey: Keys.captionsOn) }
    }

    /// Language code captions are picked in; nil follows the device.
    var captionLanguage: String? {
        didSet { defaults.set(captionLanguage, forKey: Keys.captionLanguage) }
    }

    /// `captionLanguage`, or the device's language.
    var effectiveCaptionLanguage: String {
        captionLanguage ?? Locale.current.language.languageCode?.identifier ?? "en"
    }

    // MARK: Feed

    var hideShorts: Bool {
        didSet { defaults.set(hideShorts, forKey: Keys.hideShorts) }
    }

    var watchedVideos: TopiWatchedVideos {
        didSet { defaults.set(watchedVideos.rawValue, forKey: Keys.watchedVideos) }
    }

    /// Country code YouTube picks content for; nil follows the device.
    var region: String? {
        didSet { defaults.set(region, forKey: Keys.region) }
    }

    /// `region`, or the device's.
    var effectiveRegion: String {
        region ?? Locale.current.region?.identifier ?? "US"
    }

    /// Always English: SwiftyTube reads YouTube's English text ("1.2K
    /// views", "3 days ago") to understand what a page shows.
    var youtubeLocale: YouTubeLocale {
        YouTubeLocale(gl: effectiveRegion, hl: "en")
    }

    // MARK: Privacy

    /// Watched videos go into History on this device.
    var saveWatchHistory: Bool {
        didSet { defaults.set(saveWatchHistory, forKey: Keys.saveWatchHistory) }
    }

    /// Signed in, YouTube hears what you watch: it goes into your YouTube
    /// history and shapes recommendations.
    var sendWatchActivity: Bool {
        didSet { defaults.set(sendWatchActivity, forKey: Keys.sendWatchActivity) }
    }

    var saveSearchHistory: Bool {
        didSet { defaults.set(saveSearchHistory, forKey: Keys.saveSearchHistory) }
    }

    // MARK: Extras

    var sponsorBlockOn: Bool {
        didSet { defaults.set(sponsorBlockOn, forKey: Keys.sponsorBlockOn) }
    }

    /// What happens to each kind of segment; see `SponsorBlockCategory`.
    var sponsorBlockActions: [SponsorBlockCategory: SponsorBlockAction] {
        didSet {
            let raw = Dictionary(uniqueKeysWithValues: sponsorBlockActions.map { ($0.key.rawValue, $0.value.rawValue) })
            defaults.set(raw, forKey: Keys.sponsorBlockActions)
        }
    }

    func sponsorBlockAction(for category: SponsorBlockCategory) -> SponsorBlockAction {
        sponsorBlockActions[category] ?? category.defaultAction
    }

    var returnDislikesOn: Bool {
        didSet { defaults.set(returnDislikesOn, forKey: Keys.returnDislikesOn) }
    }

    // MARK: Appearance

    var theme: AppearanceTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    var hapticsOn: Bool {
        didSet { defaults.set(hapticsOn, forKey: Keys.hapticsOn) }
    }

    // MARK: -

    private init() {
        let defaults = UserDefaults.standard
        func bool(_ key: String, default value: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
        }

        let wifi = defaults.string(forKey: Keys.videoQuality).flatMap(TopiVideoQuality.init(rawValue:)) ?? .p720
        wifiQuality = wifi
        // Mobile data starts out matching what was picked before there were two.
        cellularQuality = defaults.string(forKey: Keys.cellularQuality).flatMap(TopiVideoQuality.init(rawValue:)) ?? wifi

        let storedSpeed = defaults.double(forKey: Keys.playbackSpeed)
        playbackSpeed = storedSpeed > 0 ? min(max(storedSpeed, 0.25), 3) : 1
        autoplayNext = bool(Keys.autoplayNext, default: true)
        let storedSkip = defaults.integer(forKey: Keys.skipSeconds)
        skipSeconds = Self.skipChoices.contains(storedSkip) ? storedSkip : 10
        resumePlayback = bool(Keys.resumePlayback, default: true)
        rememberAudioOnly = bool(Keys.rememberAudioOnly, default: false)
        lastAudioOnly = bool(Keys.lastAudioOnly, default: false)

        captionsOn = bool(Keys.captionsOn, default: false)
        captionLanguage = defaults.string(forKey: Keys.captionLanguage)

        hideShorts = bool(Keys.hideShorts, default: false)
        watchedVideos = defaults.string(forKey: Keys.watchedVideos).flatMap(TopiWatchedVideos.init(rawValue:)) ?? .show
        region = defaults.string(forKey: Keys.region)

        let saveHistory = bool(Keys.saveWatchHistory, default: true)
        saveWatchHistory = saveHistory
        // Watch activity used to follow the history switch.
        sendWatchActivity = bool(Keys.sendWatchActivity, default: saveHistory)
        saveSearchHistory = bool(Keys.saveSearchHistory, default: true)

        sponsorBlockOn = bool(Keys.sponsorBlockOn, default: false)
        let rawActions = defaults.dictionary(forKey: Keys.sponsorBlockActions) as? [String: String] ?? [:]
        sponsorBlockActions = rawActions.reduce(into: [:]) { result, pair in
            if let category = SponsorBlockCategory(rawValue: pair.key),
               let action = SponsorBlockAction(rawValue: pair.value) {
                result[category] = action
            }
        }
        returnDislikesOn = bool(Keys.returnDislikesOn, default: false)

        theme = defaults.string(forKey: Keys.theme).flatMap(AppearanceTheme.init(rawValue:)) ?? .system
        hapticsOn = bool(Keys.hapticsOn, default: true)
    }
}

/// Whether the connection is metered (mobile data, a personal hotspot), for
/// the per-connection video quality.
@MainActor
@Observable
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    private(set) var isMetered = false

    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let metered = path.isExpensive || path.usesInterfaceType(.cellular)
            Task { @MainActor [weak self] in
                guard let self, self.isMetered != metered else { return }
                self.isMetered = metered
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.topi.network-monitor"))
    }
}
