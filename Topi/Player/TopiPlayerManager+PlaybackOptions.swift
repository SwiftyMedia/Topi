//
//  TopiPlayerManager+PlaybackOptions.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import AVFoundation
import Foundation
import OSLog
import SwiftyTube

// MARK: - Sleep timer, looping and audio only

extension TopiPlayerManager {
    enum SleepTimer: Equatable {
        /// Pauses `minutes` after it was set, at `endsAt`.
        case minutes(Int, endsAt: Date)
        case endOfVideo
    }

    /// Pauses playback this many minutes from now.
    func setSleepTimer(minutes: Int) {
        setSleepTimer(.minutes(minutes, endsAt: Date().addingTimeInterval(Double(minutes) * 60)))
    }

    /// Pauses playback at a time, or when the current video ends; nil
    /// turns the timer off.
    func setSleepTimer(_ timer: SleepTimer?) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimer = timer
        // A looping video never ends
        if timer == .endOfVideo, isLooping {
            setLooping(false)
        }
        guard case .minutes(_, let date) = timer else { return }
        sleepTimerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0)))
            guard let self, !Task.isCancelled else { return }
            self.player.pause()
            self.sleepTimer = nil
            self.sleepTimerTask = nil
            self.updateNowPlaying()
        }
    }

    /// Repeats the video until turned off or another starts; exclusive with the "End of video" sleep timer
    func setLooping(_ isOn: Bool) {
        isLooping = isOn
        player.setLooping(isOn)
        if isOn, sleepTimer == .endOfVideo {
            setSleepTimer(nil)
        }
    }

    /// Turns Steady volume on or off, for this video and the ones after
    func setSteadyVolume(_ isOn: Bool) {
        TopiSettings.shared.steadyVolume = isOn
        applySteadyVolume()
    }

    /// Sets the player's gain for the stream's loudness and the setting
    func applySteadyVolume() {
        let gain = TopiSettings.shared.volumeGain(forLoudnessDb: streamLoudnessDb)
        player.setVolumeGain(gain)
    }

    /// Switches between the video and its audio alone, keeping the position.
    func setAudioOnly(_ isOn: Bool) {
        guard isAudioOnly != isOn else { return }
        isAudioOnly = isOn
        if TopiSettings.shared.rememberAudioOnly {
            TopiSettings.shared.lastAudioOnly = isOn
        }
        reloadStreamAtCurrentPosition()
    }
}

// MARK: - Playback options

extension TopiPlayerManager {
    /// Where the current video is, in seconds; nil while its stream is still
    /// loading (the player may still report the previous video's position).
    var playbackPosition: TimeInterval? {
        guard streamTarget != nil else { return nil }
        switch player.state {
        case .playing, .paused, .buffering:
            return player.positionSeconds
        case .idle, .loading, .failed:
            return nil
        }
    }

    /// Seeks the current video to an absolute position in seconds.
    func seek(to seconds: Double) {
        lastSkip = nil
        player.seek(to: seconds)
    }

    /// Jumps forward or back from where the video is, staying inside it.
    /// Live streams don't skip.
    func skip(by seconds: Double) {
        guard streamTarget != nil, currentVideo?.isLive != true else { return }
        let base: Double
        if let lastSkip, Date().timeIntervalSince(lastSkip.at) < 1 {
            base = lastSkip.target
        } else {
            base = player.positionSeconds
        }
        var target = max(base + seconds, 0)
        let duration = player.durationSeconds
        if duration > 0 {
            target = min(target, max(duration - 1, 0))
        }
        lastSkip = (target, Date())
        player.seek(to: target)
        updateNowPlaying()
    }

    /// The long-press speed: 2×, or 3× when already at 2× or more
    var speedBoost: Double {
        playbackSpeed >= 2 ? 3 : 2
    }

    /// Long-press: plays at the boost speed until released, then back to the chosen speed
    func setSpeedBoost(_ active: Bool) {
        guard currentVideo?.isLive != true else { return }
        player.setSpeed(active ? speedBoost : playbackSpeed)
    }

    /// Re-resolves the stream after a quality change, keeping the current
    /// playback position instead of restarting the video.
    func reloadStreamAtCurrentPosition() {
        guard let video = currentVideo, streamTarget != nil else { return }
        saveCurrentProgress()
        let position = player.positionSeconds
        if position.isFinite, position > 3 {
            resumePosition = position
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            await StreamCache.shared.remove(videoId: video.videoId)
            await self.resolveAndPlay(video: video, forceRefresh: false)
        }
    }

    /// The track to ask for: the one picked for this video, else the Dubbed Audio setting
    var audioTrackPreference: AudioTrackPreference {
        if let id = selectedAudioTrackId { return .track(id) }
        return TopiSettings.shared.dubbedAudio ? .youtubeDefault : .original
    }

    /// The track that preference plays, matching how the stream was picked
    var currentAudioTrack: AudioTrack? {
        let original = audioTracks.first(where: \.isOriginal) ?? audioTracks.first
        switch audioTrackPreference {
        case .track(let id): return audioTracks.first { $0.id == id } ?? original
        case .youtubeDefault: return audioTracks.first { $0.audioIsDefault == true } ?? original
        default: return original
        }
    }

    /// Plays another language from where the video is
    func selectAudioTrack(_ track: AudioTrack) {
        guard track.id != currentAudioTrack?.id else { return }
        selectedAudioTrackId = track.id
        reloadStreamAtCurrentPosition()
    }

    func applyPlaybackSpeed() {
        player.setSpeed(playbackSpeed)
        updateNowPlaying()
    }

    /// Live streams always play at 1x: faster would just stall at the live edge.
    var playbackSpeed: Double {
        currentVideo?.isLive == true ? 1 : TopiSettings.shared.playbackSpeed
    }

    /// "This live event will begin in 3 hours. Starts Dec 5 at 4:00 AM."
    static func upcomingMessage(_ error: UpcomingLiveStreamError) -> String {
        var parts: [String] = []
        if let reason = error.reason, !reason.isEmpty {
            parts.append(reason)
        }
        if let start = error.scheduledStartTime {
            let date = start.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            parts.append("Starts \(date).")
        }
        return parts.isEmpty ? "This live stream hasn’t started yet." : parts.joined(separator: " ")
    }

    /// Switches the current video to live handling once the stream or the
    /// watch page says it's broadcasting; feed rows don't always know.
    func markCurrentVideoLive(_ videoId: String) {
        guard var video = currentVideo, video.videoId == videoId, !video.isLive else { return }
        video.isLive = true
        currentVideo = video
        resumePosition = nil
        progressStore.remove(for: videoId)
        player.setSpeed(1)
        updateNowPlaying()
    }

    /// The track captions turn on with by default, in the language picked in Settings
    static func preferredCaptionTrack(in tracks: [YouTubeCaptionTrack]) -> YouTubeCaptionTrack? {
        YouTubeCaptionTrack.best(in: tracks, language: TopiSettings.shared.effectiveCaptionLanguage)
    }

    func selectCaptionTrack(_ track: YouTubeCaptionTrack?) {
        defer { syncCastCaptions() }
        guard let track else {
            selectedCaptionTrack = nil
            player.clearSubtitles()
            return
        }
        // A download's captions are a file already
        guard let baseURL = track.baseURL,
              let url = baseURL.hasPrefix("file:") ? URL(string: baseURL)?.path : Self.webVTTURL(from: baseURL) else {
            selectedCaptionTrack = nil
            return
        }
        selectedCaptionTrack = track
        player.setSubtitle(url: url, title: track.name, language: track.languageCode)
    }
}

// MARK: - Zoom

extension TopiPlayerManager {
    /// Pinch to zoom in fullscreen: crops the picture to fill the screen,
    /// in mpv and in AVPlayer alike.
    func setZoomToFill(_ fill: Bool) {
        guard isZoomedToFill != fill else { return }
        isZoomedToFill = fill
        player.setZoomToFill(fill)
        handoff.videoView.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}

extension YouTubeCaptionTrack {
    /// The video's track in `language`: the creator's own, else auto-generated; nil when it has none in it
    nonisolated static func best(in tracks: [YouTubeCaptionTrack], language: String) -> YouTubeCaptionTrack? {
        let wanted = languageKey(language)
        let matching = tracks.filter { $0.languageCode.map(languageKey) == wanted }
        return matching.first { !$0.isAutoGenerated } ?? matching.first
    }

    /// Language and script, so YouTube's codes meet the picker's: "he-Hebr" for "iw", "zh-Hant" for "zh-TW", "en-Latn" for "en-GB"
    private nonisolated static func languageKey(_ code: String) -> String {
        let language = Locale.Language(identifier: Locale.canonicalLanguageIdentifier(from: code))
        let maximal = Locale.Language(identifier: language.maximalIdentifier)
        return [maximal.languageCode?.identifier, maximal.script?.identifier].compactMap { $0 }.joined(separator: "-")
    }
}
