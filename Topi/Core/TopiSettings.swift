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
    case quarter = 0.25
    case half = 0.5
    case threeQuarters = 0.75
    case normal = 1
    case oneAndQuarter = 1.25
    case oneAndHalf = 1.5
    case oneAndThreeQuarters = 1.75
    case double = 2
    case twoAndHalf = 2.5
    case triple = 3

    var id: Double { rawValue }

    var label: String { Self.label(for: rawValue) }

    static func label(for speed: Double) -> String {
        String(format: "%g×", speed)
    }
}

/// What a download saves on a connection: a video height or the sound alone
nonisolated enum TopiDownloadQuality: String, CaseIterable, Identifiable {
    case audio
    case p360 = "360p"
    case p480 = "480p"
    case p720 = "720p"
    case p1080 = "1080p"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .audio: return "Audio Only"
        default: return rawValue
        }
    }

    /// The video height to ask SwiftyTube for; nil for audio alone
    var videoQuality: VideoQuality? {
        switch self {
        case .audio: return nil
        case .p360: return .p360
        case .p480: return .p480
        case .p720: return .p720
        case .p1080: return .p1080
        }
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
        static let historyPaused = "topi.settings.historyPaused"
        static let playbackSpeed = "topi.settings.playbackSpeed"
        static let autoplayNext = "topi.settings.autoplayNext"
        static let skipSeconds = "topi.settings.skipSeconds"
        static let resumePlayback = "topi.settings.resumePlayback"
        static let captionsOn = "topi.settings.captionsOn"
        static let captionLanguage = "topi.settings.captionLanguage"
        static let rememberAudioOnly = "topi.settings.rememberAudioOnly"
        static let lastAudioOnly = "topi.settings.lastAudioOnly"
        static let steadyVolume = "topi.settings.steadyVolume"
        static let dubbedAudio = "topi.settings.dubbedAudio"
        static let hideShorts = "topi.settings.hideShorts"
        static let hideLive = "topi.settings.hideLive"
        static let startTab = "topi.settings.startTab"
        static let watchedVideos = "topi.settings.watchedVideos"
        static let region = "topi.settings.region"
        static let sponsorBlockOn = "topi.settings.sponsorBlockOn"
        static let sponsorBlockActions = "topi.settings.sponsorBlockActions"
        static let returnDislikesOn = "topi.settings.returnDislikesOn"
        static let deArrowOn = "topi.settings.deArrowOn"
        static let deArrowThumbnails = "topi.settings.deArrowThumbnails"
        static let deArrowTitleCase = "topi.settings.deArrowTitleCase"
        static let deArrowRandomFrames = "topi.settings.deArrowRandomFrames"
        static let theme = "topi.settings.theme"
        static let hapticsOn = "topi.settings.hapticsOn"
        static let notificationAlerts = "topi.settings.notificationAlerts"
        static let downloadWifiQuality = "topi.settings.downloadWifiQuality"
        static let downloadCellularQuality = "topi.settings.downloadCellularQuality"
        static let downloadWifiOnly = "topi.settings.downloadWifiOnly"
        static let downloadAudioLanguage = "topi.settings.downloadAudioLanguage"
        static let downloadCaptions = "topi.settings.downloadCaptions"
        static let downloadCaptionLanguage = "topi.settings.downloadCaptionLanguage"
        static let downloadLikedVideos = "topi.settings.downloadLikedVideos"
        static let deleteWatchedDownloads = "topi.settings.deleteWatchedDownloads"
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

    // MARK: Downloads

    /// What downloads save on Wi‑Fi (and any connection that isn't metered)
    var downloadWifiQuality: TopiDownloadQuality {
        didSet { defaults.set(downloadWifiQuality.rawValue, forKey: Keys.downloadWifiQuality) }
    }

    /// What downloads save on mobile data and personal hotspots
    var downloadCellularQuality: TopiDownloadQuality {
        didSet { defaults.set(downloadCellularQuality.rawValue, forKey: Keys.downloadCellularQuality) }
    }

    var downloadWifiOnly: Bool {
        didSet { defaults.set(downloadWifiOnly, forKey: Keys.downloadWifiOnly) }
    }

    /// The dub downloads ask for, as a language code; nil keeps the original audio
    var downloadAudioLanguage: String? {
        didSet { defaults.set(downloadAudioLanguage, forKey: Keys.downloadAudioLanguage) }
    }

    /// Downloads save captions, in Topi and inside the file
    var downloadCaptions: Bool {
        didSet { defaults.set(downloadCaptions, forKey: Keys.downloadCaptions) }
    }

    /// The language downloaded captions are picked in; nil follows the Captions setting
    var downloadCaptionLanguage: String? {
        didSet { defaults.set(downloadCaptionLanguage, forKey: Keys.downloadCaptionLanguage) }
    }

    var effectiveDownloadCaptionLanguage: String {
        downloadCaptionLanguage ?? effectiveCaptionLanguage
    }

    var downloadLikedVideos: Bool {
        didSet { defaults.set(downloadLikedVideos, forKey: Keys.downloadLikedVideos) }
    }

    /// A download goes once you've watched it and moved on
    var deleteWatchedDownloads: Bool {
        didSet { defaults.set(deleteWatchedDownloads, forKey: Keys.deleteWatchedDownloads) }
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

    /// Videos louder than YouTube's target are turned down to it, as on YouTube
    var steadyVolume: Bool {
        didSet { defaults.set(steadyVolume, forKey: Keys.steadyVolume) }
    }

    /// Plays YouTube's pick of audio, which can be a dub in your language, instead of the original
    var dubbedAudio: Bool {
        didSet { defaults.set(dubbedAudio, forKey: Keys.dubbedAudio) }
    }

    /// The gain to play a stream of this loudness at, in dB: zero with Steady volume off
    func volumeGain(forLoudnessDb loudnessDb: Double?) -> Double {
        steadyVolume ? VolumeNormalization.gainDb(forLoudnessDb: loudnessDb) : 0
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
        captionLanguage ?? Self.deviceLanguage
    }

    /// The device's language, with its script when it isn't the usual one ("zh-Hant" on a Traditional Chinese device)
    static var deviceLanguage: String {
        let language = Locale.current.language
        guard let code = language.languageCode?.identifier else { return "en" }
        let script = Locale.Language(identifier: language.maximalIdentifier).script
        let usual = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier).script
        guard let script, script != usual else { return code }
        return "\(code)-\(script.identifier)"
    }

    // MARK: Feed

    var hideShorts: Bool {
        didSet {
            defaults.set(hideShorts, forKey: Keys.hideShorts)
            // Shorts can't be the start tab while they're hidden
            if hideShorts, startTab == .shorts { startTab = .home }
        }
    }

    /// Live streams and premieres left out of Home and Subscriptions
    var hideLive: Bool {
        didSet { defaults.set(hideLive, forKey: Keys.hideLive) }
    }

    var startTab: AppTab {
        didSet { defaults.set(startTab.rawValue, forKey: Keys.startTab) }
    }

    var watchedVideos: TopiWatchedVideos {
        didSet { defaults.set(watchedVideos.rawValue, forKey: Keys.watchedVideos) }
    }

    // MARK: Notifications

    /// New ones in YouTube's inbox also go out as system notifications
    var notificationAlerts: Bool {
        didSet { defaults.set(notificationAlerts, forKey: Keys.notificationAlerts) }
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

    /// One switch over the rest: while on, nothing watched or searched is kept here or sent to YouTube; the others keep their values
    var isHistoryPaused: Bool {
        didSet { defaults.set(isHistoryPaused, forKey: Keys.historyPaused) }
    }

    /// What gets recorded right now: each switch, unless history is paused
    var keepsWatchHistory: Bool { saveWatchHistory && !isHistoryPaused }
    var reportsWatchActivity: Bool { sendWatchActivity && !isHistoryPaused }
    var keepsSearchHistory: Bool { saveSearchHistory && !isHistoryPaused }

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

    /// Crowdsourced titles from DeArrow in place of clickbait ones
    var deArrowOn: Bool {
        didSet { defaults.set(deArrowOn, forKey: Keys.deArrowOn) }
    }

    /// DeArrow's thumbnails too, a frame picked by its users
    var deArrowThumbnails: Bool {
        didSet { defaults.set(deArrowThumbnails, forKey: Keys.deArrowThumbnails) }
    }

    /// Every title in Title Case, as DeArrow's extension does
    var deArrowTitleCase: Bool {
        didSet { defaults.set(deArrowTitleCase, forKey: Keys.deArrowTitleCase) }
    }

    /// A random frame when DeArrow's users haven't picked one, as its extension does
    var deArrowRandomFrames: Bool {
        didSet { defaults.set(deArrowRandomFrames, forKey: Keys.deArrowRandomFrames) }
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
        steadyVolume = bool(Keys.steadyVolume, default: true)
        dubbedAudio = bool(Keys.dubbedAudio, default: false)

        captionsOn = bool(Keys.captionsOn, default: false)
        captionLanguage = defaults.string(forKey: Keys.captionLanguage)

        hideShorts = bool(Keys.hideShorts, default: false)
        hideLive = bool(Keys.hideLive, default: false)
        startTab = defaults.string(forKey: Keys.startTab).flatMap(AppTab.init(rawValue:)) ?? .home
        watchedVideos = defaults.string(forKey: Keys.watchedVideos).flatMap(TopiWatchedVideos.init(rawValue:)) ?? .show
        region = defaults.string(forKey: Keys.region)

        let saveHistory = bool(Keys.saveWatchHistory, default: true)
        saveWatchHistory = saveHistory
        // Watch activity used to follow the history switch.
        sendWatchActivity = bool(Keys.sendWatchActivity, default: saveHistory)
        saveSearchHistory = bool(Keys.saveSearchHistory, default: true)
        isHistoryPaused = bool(Keys.historyPaused, default: false)

        sponsorBlockOn = bool(Keys.sponsorBlockOn, default: false)
        let rawActions = defaults.dictionary(forKey: Keys.sponsorBlockActions) as? [String: String] ?? [:]
        sponsorBlockActions = rawActions.reduce(into: [:]) { result, pair in
            if let category = SponsorBlockCategory(rawValue: pair.key),
               let action = SponsorBlockAction(rawValue: pair.value) {
                result[category] = action
            }
        }
        returnDislikesOn = bool(Keys.returnDislikesOn, default: false)
        deArrowOn = bool(Keys.deArrowOn, default: false)
        deArrowThumbnails = bool(Keys.deArrowThumbnails, default: true)
        // Like the extension, Title Case only when the device reads English
        deArrowTitleCase = bool(
            Keys.deArrowTitleCase,
            default: Locale.preferredLanguages.first?.hasPrefix("en") ?? true
        )
        deArrowRandomFrames = bool(Keys.deArrowRandomFrames, default: true)

        theme = defaults.string(forKey: Keys.theme).flatMap(AppearanceTheme.init(rawValue:)) ?? .system
        hapticsOn = bool(Keys.hapticsOn, default: true)
        notificationAlerts = bool(Keys.notificationAlerts, default: true)

        downloadWifiQuality = defaults.string(forKey: Keys.downloadWifiQuality)
            .flatMap(TopiDownloadQuality.init(rawValue:)) ?? .p720
        let storedCellular = defaults.string(forKey: Keys.downloadCellularQuality)
        downloadCellularQuality = storedCellular.flatMap(TopiDownloadQuality.init(rawValue:)) ?? .p360
        // Wi‑Fi Only used to be a Mobile Data choice
        downloadWifiOnly = bool(Keys.downloadWifiOnly, default: storedCellular == "waitForWiFi")
        downloadAudioLanguage = defaults.string(forKey: Keys.downloadAudioLanguage)
        downloadCaptions = bool(Keys.downloadCaptions, default: false)
        downloadCaptionLanguage = defaults.string(forKey: Keys.downloadCaptionLanguage)
        downloadLikedVideos = bool(Keys.downloadLikedVideos, default: false)
        deleteWatchedDownloads = bool(Keys.deleteWatchedDownloads, default: false)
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
