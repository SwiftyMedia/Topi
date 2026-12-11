//
//  TopiPlayerManager.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import AVFoundation
import Foundation
import MediaPlayer
import Observation
import OSLog
import SwiftUI
import SwiftyTube
import UIKit

@MainActor
@Observable
final class TopiPlayerManager {
    private(set) var currentVideo: YouTubeVideo? {
        didSet { updateTrackCommands() }
    }
    private(set) var relatedVideos: [YouTubeVideo] = [] {
        didSet {
            visibleRelatedCache = nil
            updateTrackCommands()
        }
    }
    @ObservationIgnored private var visibleRelatedCache: FilteredVideos?
    private(set) var commentsContinuation: String?
    private(set) var likeCountText: String?
    private(set) var isLoadingStream = false
    private(set) var streamError: String?
    private(set) var streamTarget: String?
    private(set) var captionTracks: [YouTubeCaptionTrack] = []
    private(set) var selectedCaptionTrack: YouTubeCaptionTrack?
    private(set) var chapters: [YouTubeChapter] = []
    /// Frames the seek bar previews while scrubbing
    private(set) var storyboard: YouTubeStoryboard?
    /// While a finger drags the seek bar: controls stay up and the middle buttons make way for the preview
    var isScrubbing = false
    /// Description, upload date and subscriber count from the watch page.
    private(set) var videoDetails: YouTubeVideoDetails?
    /// Live chat while the current video is broadcasting, chat replay once
    /// its stream has ended; nil when it has no chat.
    private(set) var liveChat: LiveChatSource? {
        didSet { followLiveChat() }
    }
    /// The chat itself, followed while the expanded player is up, portrait
    /// or fullscreen. It lives here rather than in a view: fullscreen covers
    /// the portrait page, which would stop a view's task.
    let liveChatModel = LiveChatModel()
    @ObservationIgnored private var liveChatTask: Task<Void, Never>?
    @ObservationIgnored private var followedLiveChat: LiveChatSource?
    /// YouTube's reason a live stream has no chat.
    private(set) var chatUnavailableMessage: String?
    /// Videos queued with "Play next" or "Add to queue". They play before
    /// the playlist carries on or autoplay picks a related video.
    private(set) var queue: [YouTubeVideo] = [] {
        didSet { updateTrackCommands() }
    }
    /// The playlist being played through, when playback started from one.
    private(set) var playlist: PlaybackPlaylist? {
        didSet { updateTrackCommands() }
    }
    private(set) var isLoadingMorePlaylist = false
    /// Videos played before the current one, newest last, for Previous.
    private(set) var history: [YouTubeVideo] = [] {
        didSet { updateTrackCommands() }
    }
    /// Token for the next batch of related videos.
    private(set) var relatedContinuation: String?
    private(set) var isLoadingMoreRelated = false
    /// When playback pauses by itself; nil when the sleep timer is off.
    private(set) var sleepTimer: SleepTimer?
    /// Plays the audio stream alone, the thumbnail in place of the video.
    private(set) var isAudioOnly = TopiSettings.shared.rememberAudioOnly && TopiSettings.shared.lastAudioOnly
    /// Repeats the current video; off again when another starts
    private(set) var isLooping = false
    /// SponsorBlock segments in the current video, when it's turned on.
    private(set) var sponsorSegments: [SponsorSegment] = []

    enum QueueResult {
        /// Nothing was playing, so it started right away.
        case playing
        case queued
        case alreadyPlaying
    }

    var isExpanded = false {
        didSet {
            if !isExpanded { isFullscreen = false }
            followLiveChat()
        }
    }
    /// Fullscreen is its own landscape screen over the app; leaving it, from
    /// anywhere, takes that screen away.
    var isFullscreen = false {
        didSet {
            guard oldValue, !isFullscreen else { return }
            setZoomToFill(false)
            FullscreenPlayerPresenter.dismiss()
        }
    }
    private(set) var isZoomedToFill = false
    /// Asked for by the keyboard; the watch page opens fullscreen, since it holds what fullscreen shows
    var wantsFullscreen = false
    /// Shorts screens on screen right now, by tab; see `isShowingShorts(in:)`.
    private(set) var visibleShortsScreens: [AppTab: Int] = [:]

    let player = MpvPlayerController()
    /// Has the video on an AirPlay screen, which mpv can't do
    let handoff = AVHandoffPlayer()

    private weak var session: YouTubeAccountSession?
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var captionsTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var watchTimeReporter: YouTubeWatchTimeReporter?
    private var watchTimeTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var handoffTask: Task<Void, Never>?
    private var audioRouteTask: Task<Void, Never>?
    private var sponsorTask: Task<Void, Never>?
    /// Segments already skipped in this video: seeking back into one plays it.
    private var skippedSegmentIDs: Set<String> = []
    /// The furthest the video got since it last started, to spot Loop going round again
    @ObservationIgnored private var furthestPlayedPosition: Double = 0
    private var resumePosition: Double?
    /// The playing stream's loudness, for Steady volume
    private(set) var streamLoudnessDb: Double?
    /// The Stats panel is over the video
    var isShowingStats = false
    /// Where the last skip went. mpv reports the new position a moment
    /// later, so quick repeated skips build on this instead.
    private var lastSkip: (target: Double, at: Date)?
    private let progressStore = PlaybackProgressStore.shared
    private var remoteCommandTargets: [Any] = []
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var nowPlayingArtworkURL: String?

    func attach(session: YouTubeAccountSession) {
        self.session = session
        setUpHandoff()
        setUpPictureInPicture()
        player.onStateChange = { [weak self] _ in
            self?.keepScreenAwakeWhilePlaying()
        }
    }

    // MARK: - Playback

    /// Plays `video` now. Leaves the playlist being played unless the
    /// video is in it.
    /// - Parameter startAt: Start position in seconds (e.g. a timestamp
    ///   link); overrides the saved resume position.
    func playNow(_ video: YouTubeVideo, expand: Bool = true, startAt: Double? = nil) {
        if var list = playlist {
            if let index = list.videos.firstIndex(where: { $0.videoId == video.videoId }) {
                list.index = index
                playlist = list
            } else {
                playlist = nil
            }
        }
        begin(video, expand: expand, startAt: startAt)
    }

    /// Starts `video`, leaving the playlist as it is. `remembersCurrent`
    /// adds the video being left to the Previous history.
    private func begin(
        _ video: YouTubeVideo,
        expand: Bool,
        startAt: Double? = nil,
        remembersCurrent: Bool = true
    ) {
        endWatchTimeReporting()
        saveCurrentProgress()
        // Loop stays on through a reload or retry of the same video
        if currentVideo?.videoId != video.videoId {
            setLooping(false)
        }
        if remembersCurrent, let current = currentVideo, current.videoId != video.videoId {
            history.append(current)
            if history.count > Self.historyLimit {
                history.removeFirst(history.count - Self.historyLimit)
            }
        }
        currentVideo = video
        queue.removeAll { $0.videoId == video.videoId }

        let savedPosition = TopiSettings.shared.resumePlayback ? progressStore.position(for: video.videoId) : nil
        if video.isLive {
            resumePosition = nil
        } else if let startAt {
            resumePosition = startAt > 0 ? startAt : nil
        } else if let savedPosition, savedPosition < 3 {
            progressStore.remove(for: video.videoId)
            resumePosition = nil
        } else if let savedPosition,
                  let duration = video.durationSeconds,
                  savedPosition >= Double(duration) - 5 {
            // Finished last time; start from the beginning instead of at the
            // very end of the video.
            progressStore.remove(for: video.videoId)
            resumePosition = nil
        } else {
            resumePosition = savedPosition
        }

        isExpanded = expand
        setupRemoteCommands()
        startLoading(video: video, forceRefresh: false)
        updateNowPlaying()
        loadNowPlayingArtwork(for: video)
        prefetchPlaylistIfNeeded()
    }

    func togglePlayPause() {
        if player.state.isPlaying {
            player.pause()
            saveCurrentProgress()
        } else {
            player.resume()
        }
        updateNowPlaying()
    }

    func retryCurrent() {
        guard let currentVideo else { return }
        saveCurrentProgress()
        if player.positionSeconds > 0 {
            resumePosition = player.positionSeconds
        }
        startLoading(video: currentVideo, forceRefresh: true)
    }

    func dismissPlayer() {
        endWatchTimeReporting()
        setSleepTimer(nil)
        saveCurrentProgress()
        loadTask?.cancel()
        metadataTask?.cancel()
        captionsTask?.cancel()
        progressTask?.cancel()
        sponsorTask?.cancel()
        sponsorSegments = []
        player.clearSubtitles()
        player.onPlaybackEnded = nil
        player.stop()
        setLooping(false)
        endHandoff()
        currentVideo = nil
        streamTarget = nil
        streamError = nil
        streamLoudnessDb = nil
        likeCountText = nil
        isLoadingStream = false
        relatedVideos = []
        commentsContinuation = nil
        captionTracks = []
        selectedCaptionTrack = nil
        chapters = []
        storyboard = nil
        videoDetails = nil
        liveChat = nil
        chatUnavailableMessage = nil
        queue = []
        playlist = nil
        history = []
        relatedContinuation = nil
        resumePosition = nil
        lastSkip = nil
        nowPlayingArtwork = nil
        nowPlayingArtworkURL = nil
        isExpanded = false
        isFullscreen = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Internal Loading

    private func startLoading(video: YouTubeVideo, forceRefresh: Bool) {
        loadTask?.cancel()
        metadataTask?.cancel()
        captionsTask?.cancel()
        progressTask?.cancel()
        sponsorTask?.cancel()

        player.configure()
        player.stop()
        quietHandoffUntilNextLoads()
        player.clearSubtitles()
        player.setSpeed(playbackSpeed)
        streamTarget = nil
        streamError = nil
        streamLoudnessDb = nil
        likeCountText = nil
        relatedVideos = []
        captionTracks = []
        selectedCaptionTrack = nil
        chapters = []
        storyboard = nil
        videoDetails = nil
        liveChat = nil
        chatUnavailableMessage = nil
        relatedContinuation = nil
        isLoadingMoreRelated = false
        lastSkip = nil
        sponsorTask?.cancel()
        sponsorSegments = []
        skippedSegmentIDs = []
        furthestPlayedPosition = 0

        session?.recordWatch(video)

        loadTask = Task { [weak self] in
            await self?.resolveAndPlay(video: video, forceRefresh: forceRefresh)
        }
        metadataTask = Task { [weak self] in
            await self?.loadWatchMetadata(for: video)
        }
        captionsTask = Task { [weak self] in
            await self?.loadCaptionTracks(for: video.videoId, isLive: video.isLive)
        }
        progressTask = Task { [weak self] in
            await self?.trackProgress()
        }
        if TopiSettings.shared.sponsorBlockOn, !video.isLive {
            sponsorTask = Task { [weak self] in
                await self?.followSponsorSegments(in: video.videoId)
            }
        }
        player.onPlaybackEnded = { [weak self] in
            self?.autoplayNextIfNeeded()
        }
    }

    /// When the current video ends, the next one plays: see `advance`.
    private func autoplayNextIfNeeded() {
        guard currentVideo != nil, streamTarget != nil else { return }
        // mpv loops by itself; the handoff player starts over here
        if isLooping {
            seek(to: 0)
            player.resume()
            return
        }
        if sleepTimer == .endOfVideo {
            setSleepTimer(nil)
            return
        }
        advance(userInitiated: false)
    }

    private func resolveAndPlay(video: YouTubeVideo, forceRefresh: Bool) async {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        if forceRefresh {
            await StreamCache.shared.remove(videoId: video.videoId)
        }

        isLoadingStream = true
        streamError = nil
        defer { isLoadingStream = false }

        let quality = TopiSettings.shared.videoQuality.swiftyTubeQuality
        for attempt in 1...2 {
            if Task.isCancelled { return }
            do {
                // History and watch time are reported from the WEB player
                // response (see `startWatchTimeReporting`): stats URLs from
                // the stream's client aren't recorded.
                let resolved = try await YouTubeStreamTarget.resolveStream(
                    videoId: video.videoId,
                    using: client,
                    quality: quality,
                    audioOnly: isAudioOnly && !video.isLive
                )
                if Task.isCancelled { return }
                if resolved.isLive {
                    markCurrentVideoLive(video.videoId)
                }
                streamTarget = resolved.target
                streamLoudnessDb = resolved.loudnessDb
                applySteadyVolume()
                player.isLive = resolved.isLive
                player.play(
                    target: resolved.target,
                    startAt: resolved.isLive ? nil : resumePosition,
                    hlsBitrate: resolved.hlsBitrate
                )
                player.setSpeed(playbackSpeed)
                // A quality change loads a new stream: bring its captions along.
                if let track = selectedCaptionTrack {
                    selectCaptionTrack(track)
                }
                followHandoff(to: video, startAt: resolved.isLive ? nil : resumePosition)
                refreshPictureInPicture()
                return
            } catch let upcoming as UpcomingLiveStreamError {
                if Task.isCancelled { return }
                streamError = Self.upcomingMessage(upcoming)
                return
            } catch {
                if Task.isCancelled { return }
                if attempt == 1 {
                    await StreamCache.shared.remove(videoId: video.videoId)
                    continue
                }
                streamError = "This video couldn’t be played right now."
                TopiLog.player.error(
                    "Stream resolution failed after retry: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }

    private func loadWatchMetadata(for video: YouTubeVideo) async {
        let videoId = video.videoId
        let session = self.session
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        let subscriptionSnapshot = session?.subscriptionStateSnapshot()
        do {
            let nextJSON = try await client.next(videoId: videoId, client: .web)
            if Task.isCancelled { return }
            let watch = YouTubeWatchParser.watch(in: nextJSON, videoId: videoId)
            relatedVideos = watch.related.filter { !$0.isShort }
            relatedContinuation = watch.continuation
            likeCountText = watch.video?.likeCountText
            commentsContinuation = watch.commentsContinuation
            chapters = watch.chapters
            videoDetails = watch.details
            liveChat = watch.liveChat
            chatUnavailableMessage = watch.chatUnavailableMessage
            if watch.video?.isLive == true {
                markCurrentVideoLive(videoId)
            }
            fillMissingMetadata(from: watch.video, details: watch.details, for: videoId)
            if let isSubscribed = watch.isSubscribed,
               let channelId = watch.video?.channelId ?? video.channelId,
               let session,
               let subscriptionSnapshot {
                session.applyRemoteSubscriptionState(
                    channelId: channelId,
                    isSubscribed: isSubscribed,
                    snapshot: subscriptionSnapshot,
                    details: ChannelSubscriptionInfo(video: video)
                )
            }
            print("📊 [TopiPlayerManager] Loaded \(watch.related.count) related videos")
            print("📊 [TopiPlayerManager] Comments continuation: \(watch.commentsContinuation ?? "nil")")
            print("📊 [TopiPlayerManager] Watch video: \(watch.video?.title ?? "nil")")
            print("📊 [TopiPlayerManager] Chapters: \(watch.chapters.count)")
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("Watch metadata failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
                print("❌ [TopiPlayerManager] Watch metadata failed: \(error.localizedDescription)")
            }
        }
    }

    /// Videos opened from a bare id (e.g. a link in a description) start
    /// with no title or channel; take those from the watch page.
    private func fillMissingMetadata(from watchVideo: YouTubeVideo?, details: YouTubeVideoDetails?, for videoId: String) {
        guard var video = currentVideo, video.videoId == videoId else { return }
        var changed = false
        if video.title.isEmpty, let title = watchVideo?.title, !title.isEmpty {
            video.title = title
            changed = true
        }
        if video.channelTitle == nil, let channelTitle = watchVideo?.channelTitle {
            video.channelTitle = channelTitle
            changed = true
        }
        if video.channelId == nil, let channelId = watchVideo?.channelId {
            video.channelId = channelId
            changed = true
        }
        if video.channelAvatarURL == nil, let avatar = watchVideo?.channelAvatarURL {
            video.channelAvatarURL = avatar
            changed = true
        }
        // A live stream's "watching now" count is fresher on the watch page.
        if video.viewCountText == nil || video.isLive, let views = watchVideo?.viewCountText,
           views != video.viewCountText {
            video.viewCountText = views
            video.shortViewCountText = nil
            changed = true
        }
        if video.publishedTimeText == nil, let published = details?.relativeDateText {
            video.publishedTimeText = published
            changed = true
        }
        if video.thumbnailURL == nil {
            video.thumbnailURL = ArtworkURLs.fallback(for: videoId)
            changed = true
        }
        guard changed else { return }
        currentVideo = video
        updateNowPlaying()
        loadNowPlayingArtwork(for: video)
    }

    /// Captions, watch-time reporting and seek preview frames, from the web player response
    private func loadCaptionTracks(for videoId: String, isLive: Bool) async {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let playerJSON = try await client.player(videoId: videoId, client: .web)
            if Task.isCancelled { return }
            captionTracks = YouTubeWatchParser.captionTracks(in: playerJSON)
            storyboard = YouTubeWatchParser.storyboard(in: playerJSON)
            if TopiSettings.shared.captionsOn, selectedCaptionTrack == nil,
               let track = Self.preferredCaptionTrack(in: captionTracks) {
                selectCaptionTrack(track)
            }
            startWatchTimeReporting(for: videoId, playerJSON: playerJSON)
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("Caption tracks failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        // A guest's web response has no frames, so ask for them on their own
        guard storyboard == nil, !isLive, !Task.isCancelled,
              let board = try? await client.storyboard(videoId: videoId),
              !Task.isCancelled else { return }
        storyboard = board
    }

    // MARK: - Progress

    private func trackProgress() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if Task.isCancelled { return }
            saveCurrentProgress()
            updateNowPlaying()
        }
    }

    private func saveCurrentProgress() {
        // No resume positions while history is paused
        guard let video = currentVideo, !video.isLive, !TopiSettings.shared.isHistoryPaused else { return }
        let position = player.positionSeconds
        guard position.isFinite, position > 3 else { return }

        let duration = player.durationSeconds
        if duration > 0, position >= duration - 5 {
            progressStore.markFinished(video.videoId)
        } else {
            progressStore.save(position, duration: duration, for: video.videoId)
        }
    }

}

// MARK: - Now Playing & remote commands

extension TopiPlayerManager {

    private var isPlayingNow: Bool { player.state.isPlaying }

    /// The screen stays on while a video plays or starts, at any player size, and may sleep while paused
    private func keepScreenAwakeWhilePlaying() {
        switch player.state {
        case .loading, .buffering, .playing:
            UIApplication.shared.isIdleTimerDisabled = true
        case .idle, .paused, .failed:
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func setupRemoteCommands() {
        guard remoteCommandTargets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()

        remoteCommandTargets.append(center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.currentVideo != nil else { return }
                if !self.isPlayingNow {
                    self.player.resume()
                    self.updateNowPlaying()
                }
            }
            return .success
        })

        remoteCommandTargets.append(center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isPlayingNow {
                    self.player.pause()
                    self.saveCurrentProgress()
                    self.updateNowPlaying()
                }
            }
            return .success
        })

        remoteCommandTargets.append(center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        })

        remoteCommandTargets.append(center.seekForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player.seek(to: self.player.positionSeconds + Double(TopiSettings.shared.skipSeconds))
            }
            return .success
        })

        remoteCommandTargets.append(center.seekBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player.seek(to: max(self.player.positionSeconds - Double(TopiSettings.shared.skipSeconds), 0))
            }
            return .success
        })

        remoteCommandTargets.append(center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.player.seek(to: event.positionTime) }
            return .success
        })

        remoteCommandTargets.append(center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playNextVideo() }
            return .success
        })
        remoteCommandTargets.append(center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.playPreviousVideo() }
            return .success
        })
        updateTrackCommands()
    }

    private func updateTrackCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNextVideo
        // Previous always does something: with nothing before the video,
        // it starts it over.
        center.previousTrackCommand.isEnabled = currentVideo != nil
    }

    private func updateNowPlaying() {
        guard let video = currentVideo, streamTarget != nil else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        let position = max(player.positionSeconds, 0)
        let duration = player.durationSeconds
        let speed = playbackSpeed

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title.isEmpty ? "Untitled video" : video.title,
            MPMediaItemPropertyArtist: video.channelTitle ?? "YouTube",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlayingNow ? speed : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1
        ]
        if duration > 0, !video.isLive {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if video.isLive {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        if let artwork = nowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        if let playlist, playlist.current?.videoId == video.videoId {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = playlist.index
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = playlist.videos.count
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadNowPlayingArtwork(for video: YouTubeVideo) {
        guard let urlString = video.thumbnailURL,
              let url = URL(string: urlString) else { return }
        guard nowPlayingArtworkURL != urlString else { return }
        nowPlayingArtworkURL = urlString
        nowPlayingArtwork = nil
        Task {
            guard let image = await TopiImages.image(for: url) else { return }
            nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }

    private static func webVTTURL(from baseURL: String) -> String? {
        guard var components = URLComponents(string: baseURL) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "fmt" }
        items.append(URLQueryItem(name: "fmt", value: "vtt"))
        components.queryItems = items
        return components.url?.absoluteString
    }
}

// MARK: - Queue and related videos

extension TopiPlayerManager {
    // MARK: - Queue

    /// Puts `video` right after the current one, or plays it now when
    /// nothing is playing.
    @discardableResult
    func playNext(_ video: YouTubeVideo) -> QueueResult {
        enqueue(video) { queue.insert(video, at: 0) }
    }

    /// Puts `video` at the end of the queue, or plays it now when nothing
    /// is playing.
    @discardableResult
    func addToQueue(_ video: YouTubeVideo) -> QueueResult {
        enqueue(video) { queue.append(video) }
    }

    func removeFromQueue(_ videoId: String) {
        queue.removeAll { $0.videoId == videoId }
    }

    func clearQueue() {
        queue = []
    }

    /// Plays a queued video now. The playlist, if any, carries on after
    /// the queue.
    func playFromQueue(_ video: YouTubeVideo) {
        queue.removeAll { $0.videoId == video.videoId }
        begin(video, expand: isExpanded)
    }

    private func enqueue(_ video: YouTubeVideo, insert: () -> Void) -> QueueResult {
        guard let current = currentVideo else {
            playNow(video, expand: false)
            return .playing
        }
        guard current.videoId != video.videoId else { return .alreadyPlaying }
        queue.removeAll { $0.videoId == video.videoId }
        insert()
        return .queued
    }

    // MARK: - Related videos

    /// Loads the next batch of related videos. A batch of nothing but
    /// Shorts or repeats is skipped so the list keeps growing.
    func loadMoreRelated() async {
        guard !isLoadingMoreRelated, var token = relatedContinuation,
              let videoId = currentVideo?.videoId else { return }
        isLoadingMoreRelated = true
        defer {
            if currentVideo?.videoId == videoId { isLoadingMoreRelated = false }
        }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        for _ in 0..<3 {
            let page: YouTubeRelatedPage
            do {
                page = try await client.moreRelatedVideos(continuation: token, client: .web)
            } catch {
                TopiLog.player.debug("More related videos failed: \(error.localizedDescription, privacy: .public)")
                return
            }
            // The viewer moved on to another video meanwhile.
            guard currentVideo?.videoId == videoId, relatedContinuation == token else { return }
            var seen = Set(relatedVideos.map(\.videoId))
            seen.insert(videoId)
            let added = page.videos.filter { !$0.isShort && seen.insert($0.videoId).inserted }
            relatedVideos += added
            relatedContinuation = page.continuation == token ? nil : page.continuation
            TopiLog.player.debug("Related videos: \(added.count) more, next page: \(self.relatedContinuation != nil)")
            guard added.isEmpty, let next = relatedContinuation else { return }
            token = next
        }
    }
}

/// `visibleRelatedVideos` and the blocked channels and words it was filtered with
private struct FilteredVideos {
    let channels: [ContentFilter.BlockedChannel]
    let keywords: [String]
    let videos: [YouTubeVideo]
}

// MARK: - Next, previous and playlists

/// A playlist being played through, in play order (shuffled or not).
struct PlaybackPlaylist: Equatable {
    let id: String
    let title: String
    var videos: [YouTubeVideo]
    /// The playlist video playing, or the last one that did while queued
    /// videos play.
    var index: Int
    /// Loads the rest of a long playlist as playback gets near the end.
    var continuation: String?
    let isShuffled: Bool

    var current: YouTubeVideo? {
        videos.indices.contains(index) ? videos[index] : nil
    }

    var hasNext: Bool {
        index + 1 < videos.count || continuation != nil
    }
}

extension TopiPlayerManager {
    fileprivate static let historyLimit = 50

    /// Something would play on Next: a queued video, the playlist's next
    /// one, or a related video.
    var hasNextVideo: Bool {
        !queue.isEmpty || playlist?.hasNext == true || nextRelatedVideo != nil
    }

    /// There's a video to go back to (not counting starting this one over).
    var hasPreviousVideo: Bool {
        !history.isEmpty || (isOnPlaylistItem && (playlist?.index ?? 0) > 0)
    }

    /// Next: the queue, then the playlist, then the first related video.
    func playNextVideo() {
        advance(userInitiated: true)
    }

    /// Starts the video over when it's a few seconds in. Otherwise goes
    /// back: to the playlist's previous video, or the one played before.
    func playPreviousVideo() {
        if currentVideo?.isLive != true, (playbackPosition ?? 0) > 3 {
            seek(to: 0)
            return
        }
        if isOnPlaylistItem, let list = playlist, list.index > 0 {
            let target = list.videos[list.index - 1]
            if history.last?.videoId == target.videoId {
                history.removeLast()
            }
            playPlaylistItem(at: list.index - 1, remembersCurrent: false)
            return
        }
        if let previous = history.popLast() {
            // Going back into the playlist keeps its position in step.
            if var list = playlist,
               let index = list.videos.firstIndex(where: { $0.videoId == previous.videoId }) {
                list.index = index
                playlist = list
            }
            begin(previous, expand: isExpanded, remembersCurrent: false)
            return
        }
        seek(to: 0)
    }

    /// What follows the current video: queued videos first, then the
    /// playlist (both regardless of the autoplay setting), then the first
    /// related video, when Next was pressed or autoplay is on.
    fileprivate func advance(userInitiated: Bool) {
        if !queue.isEmpty {
            begin(queue.removeFirst(), expand: isExpanded)
            return
        }
        if let list = playlist {
            if list.index + 1 < list.videos.count {
                playPlaylistItem(at: list.index + 1, remembersCurrent: true)
                return
            }
            if list.continuation != nil {
                let videoId = currentVideo?.videoId
                Task {
                    await loadMorePlaylist()
                    guard currentVideo?.videoId == videoId, let list = playlist else { return }
                    if list.index + 1 < list.videos.count {
                        playPlaylistItem(at: list.index + 1, remembersCurrent: true)
                    } else {
                        finishPlaylist(userInitiated: userInitiated)
                    }
                }
                return
            }
            finishPlaylist(userInitiated: userInitiated)
            return
        }
        playRelated(userInitiated: userInitiated)
    }

    /// The playlist ran out: leave it, and carry on as after a single video.
    private func finishPlaylist(userInitiated: Bool) {
        playlist = nil
        playRelated(userInitiated: userInitiated)
    }

    private func playRelated(userInitiated: Bool) {
        guard userInitiated || (TopiSettings.shared.autoplayNext && currentVideo?.isLive != true),
              let next = nextRelatedVideo else { return }
        TopiLog.player.debug("Playing related next: \(next.videoId, privacy: .public)")
        begin(next, expand: isExpanded)
    }

    /// The first related video that isn't this one, "Not interested", blocked or just watched (lists loop back)
    private var nextRelatedVideo: YouTubeVideo? {
        guard let current = currentVideo else { return nil }
        let recent = Set(history.suffix(10).map(\.videoId))
        return visibleRelatedVideos.first {
            $0.videoId != current.videoId
                && !recent.contains($0.videoId)
                && session?.isNotInterested($0.videoId) != true
        }
    }

    /// Related videos without blocked channels and words, filtered again only when either changes
    var visibleRelatedVideos: [YouTubeVideo] {
        // Read every time, so views reading this follow the list and the filter
        let videos = relatedVideos
        let filter = ContentFilter.shared
        let channels = filter.channels
        let keywords = filter.keywords
        if let cache = visibleRelatedCache, cache.channels == channels, cache.keywords == keywords {
            return cache.videos
        }
        let visible = filter.visible(videos)
        visibleRelatedCache = FilteredVideos(channels: channels, keywords: keywords, videos: visible)
        return visible
    }

    private var isOnPlaylistItem: Bool {
        guard let current = playlist?.current, let video = currentVideo else { return false }
        return current.videoId == video.videoId
    }

    // MARK: - Playlists

    /// Plays a playlist from `index`, or shuffled, then keeps going through
    /// it. `continuation` loads the rest of a long playlist as it's reached.
    func playPlaylist(
        id: String,
        title: String,
        videos: [YouTubeVideo],
        startAt index: Int = 0,
        continuation: String? = nil,
        shuffled: Bool = false
    ) {
        guard !videos.isEmpty else { return }
        var items = videos
        var start = min(max(index, 0), items.count - 1)
        if shuffled {
            items.shuffle()
            start = 0
        }
        playlist = PlaybackPlaylist(
            id: id,
            title: title,
            videos: items,
            index: start,
            continuation: continuation,
            isShuffled: shuffled
        )
        begin(items[start], expand: true)
    }

    /// Loads a playlist's first page and plays it. False when it couldn't
    /// be loaded or has no playable videos.
    func playPlaylist(id: String, title: String, shuffled: Bool) async -> Bool {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        let plainId = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
        do {
            let json = try await client.browse(browseId: YouTubeFeeds.playlistBrowseId(plainId), client: .web)
            let videos = YouTubeFeedParser.videos(in: json).filter { !$0.isShort }
            guard !videos.isEmpty else { return false }
            playPlaylist(
                id: id,
                title: title,
                videos: videos,
                continuation: YouTubeFeedParser.continuation(in: json),
                shuffled: shuffled
            )
            return true
        } catch {
            TopiLog.player.error("Playlist load failed for \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Jumps to a video in the playlist being played.
    func playPlaylistItem(at index: Int) {
        playPlaylistItem(at: index, remembersCurrent: true)
    }

    private func playPlaylistItem(at index: Int, remembersCurrent: Bool) {
        guard var list = playlist, list.videos.indices.contains(index) else { return }
        list.index = index
        playlist = list
        begin(list.videos[index], expand: isExpanded, remembersCurrent: remembersCurrent)
    }

    /// Stops playing through the playlist; the current video keeps playing.
    func exitPlaylist() {
        playlist = nil
    }

    /// Appends the playlist's next page. A shuffled playlist shuffles the
    /// new videos in after the ones already lined up.
    func loadMorePlaylist() async {
        guard !isLoadingMorePlaylist, let list = playlist, let token = list.continuation else { return }
        isLoadingMorePlaylist = true
        defer { isLoadingMorePlaylist = false }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let json = try await client.browse(continuation: token, client: .web)
            guard var current = playlist, current.id == list.id, current.continuation == token else { return }
            var seen = Set(current.videos.map(\.videoId))
            var added = YouTubeFeedParser.videos(in: json).filter { !$0.isShort && seen.insert($0.videoId).inserted }
            if current.isShuffled {
                added.shuffle()
            }
            current.videos += added
            let next = YouTubeFeedParser.continuation(in: json)
            current.continuation = next == token ? nil : next
            playlist = current
        } catch {
            TopiLog.player.debug("Playlist continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Loads more of a long playlist a few videos before the end.
    fileprivate func prefetchPlaylistIfNeeded() {
        guard let list = playlist, list.continuation != nil, list.index >= list.videos.count - 3 else { return }
        Task { await loadMorePlaylist() }
    }
}

// MARK: - Watch time, sleep timer and audio only

extension TopiPlayerManager {
    enum SleepTimer: Equatable {
        /// Pauses `minutes` after it was set, at `endsAt`.
        case minutes(Int, endsAt: Date)
        case endOfVideo
    }

    /// Tells YouTube how far the video got, signed in and with watch
    /// activity on.
    /// The WEB `/player` response (fetched for captions) has the stats URLs
    /// YouTube records; the reporter decides when to ping.
    fileprivate func startWatchTimeReporting(for videoId: String, playerJSON: [String: Any]) {
        guard let session, session.isSignedIn, TopiSettings.shared.reportsWatchActivity,
              currentVideo?.videoId == videoId, watchTimeReporter?.videoId != videoId,
              let reporter = YouTubeWatchTimeReporter(
                  client: session.client,
                  playerResponse: playerJSON,
                  playlistId: playlist?.current?.videoId == videoId ? playlist?.id : nil
              ) else { return }
        watchTimeReporter = reporter
        watchTimeTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                // Paused mid-video: stop here, without a last ping
                if TopiSettings.shared.isHistoryPaused {
                    self.watchTimeReporter = nil
                    self.watchTimeTask = nil
                    return
                }
                guard let position = self.playbackPosition else { continue }
                let isPlaying: Bool
                switch self.player.state {
                case .playing, .buffering: isPlaying = true
                case .idle, .loading, .paused, .failed: isPlaying = false
                }
                await reporter.update(position: position, isPlaying: isPlaying, speed: self.playbackSpeed)
            }
        }
    }

    /// Sends the current video's last ping, from where it is now.
    fileprivate func endWatchTimeReporting() {
        watchTimeTask?.cancel()
        watchTimeTask = nil
        guard let reporter = watchTimeReporter else { return }
        watchTimeReporter = nil
        let position = playbackPosition
        Task { await reporter.finish(position: position) }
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
        TopiLog.player.debug(
            "Volume gain \(gain, privacy: .public) dB for loudness \(self.streamLoudnessDb ?? .nan, privacy: .public) dB"
        )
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

    func applyPlaybackSpeed() {
        player.setSpeed(playbackSpeed)
        updateNowPlaying()
    }

    /// Live streams always play at 1x: faster would just stall at the live edge.
    private var playbackSpeed: Double {
        currentVideo?.isLive == true ? 1 : TopiSettings.shared.playbackSpeed
    }

    /// "This live event will begin in 3 hours. Starts Dec 5 at 4:00 AM."
    private static func upcomingMessage(_ error: UpcomingLiveStreamError) -> String {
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
    private func markCurrentVideoLive(_ videoId: String) {
        guard var video = currentVideo, video.videoId == videoId, !video.isLive else { return }
        video.isLive = true
        currentVideo = video
        resumePosition = nil
        progressStore.remove(for: videoId)
        player.setSpeed(1)
        updateNowPlaying()
    }

    /// The track captions turn on with by default: one in the chosen
    /// language (written by people before auto-generated), else the
    /// video's own written captions. Auto-generated captions in another
    /// language are left off.
    static func preferredCaptionTrack(in tracks: [YouTubeCaptionTrack]) -> YouTubeCaptionTrack? {
        let language = baseLanguage(TopiSettings.shared.effectiveCaptionLanguage)
        let matching = tracks.filter { $0.languageCode.map(baseLanguage) == language }
        return matching.first { !$0.isAutoGenerated } ?? matching.first ?? tracks.first { !$0.isAutoGenerated }
    }

    /// "pt" for "pt-BR".
    private static func baseLanguage(_ code: String) -> String {
        String(code.lowercased().split(separator: "-").first ?? "")
    }

    func selectCaptionTrack(_ track: YouTubeCaptionTrack?) {
        guard let track else {
            selectedCaptionTrack = nil
            player.clearSubtitles()
            return
        }
        guard let baseURL = track.baseURL,
              let url = Self.webVTTURL(from: baseURL) else {
            selectedCaptionTrack = nil
            return
        }
        selectedCaptionTrack = track
        player.setSubtitle(url: url, title: track.name, language: track.languageCode)
    }
}

// MARK: - Picture in picture and AirPlay

extension TopiPlayerManager {
    /// The video can go into picture in picture: showing, not audio alone, and not on an AirPlay screen
    private var isPictureInPictureEligible: Bool {
        streamTarget != nil && !isAudioOnly && !handoff.isActive && !handoff.isPreparing
    }

    /// Leaving the app mid-video opens picture in picture by itself, like YouTube, when the video can go there
    fileprivate func refreshPictureInPicture() {
        player.allowsAutomaticPictureInPicture = isPictureInPictureEligible
    }

    fileprivate func setUpPictureInPicture() {
        player.allowsPictureInPicture = true
        let pictureInPicture = player.pictureInPicture
        pictureInPicture.onSetPlaying = { [weak self] playing in
            guard let self else { return }
            if playing {
                self.player.resume()
            } else {
                self.player.pause()
                self.saveCurrentProgress()
            }
            self.updateNowPlaying()
        }
        pictureInPicture.onSkip = { [weak self] seconds in
            self?.skip(by: seconds)
        }
        pictureInPicture.onRestoreUserInterface = { [weak self] in
            self?.isExpanded = true
        }
        pictureInPicture.onEnded = { [weak self] restored in
            // Closing the window in the background stops playback, as elsewhere; returning carries on
            guard let self, !restored, UIApplication.shared.applicationState != .active,
                  self.isPlayingNow else { return }
            self.player.pause()
            self.saveCurrentProgress()
            self.updateNowPlaying()
        }
    }

    fileprivate func setUpHandoff() {
        guard audioRouteTask == nil else { return }
        handoff.onPlaybackEnded = { [weak self] in
            self?.autoplayNextIfNeeded()
        }
        handoff.onFailure = { [weak self] in
            self?.takeBackFromHandoff(playing: true)
        }
        audioRouteTask = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: AVAudioSession.routeChangeNotification) {
                self?.followAudioRoute()
            }
        }
    }

    private var isAirPlayRouteActive: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }

    /// AirPlay hands the video to AVPlayer, which can put it on the screen
    /// (mpv would send the sound alone); leaving AirPlay hands it back.
    /// Audio-only playback stays with mpv.
    private func followAudioRoute() {
        if isAirPlayRouteActive {
            guard !handoff.isActive, !handoff.isPreparing, !isAudioOnly, streamTarget != nil else { return }
            handoffTask?.cancel()
            handoffTask = Task { [weak self] in
                _ = await self?.handOff()
            }
        } else if handoff.isActive {
            takeBackFromHandoff()
        }
    }

    /// A stream started in mpv; AVPlayer takes it too if it had the last video, else AirPlay may call for it
    fileprivate func followHandoff(to video: YouTubeVideo, startAt: Double?) {
        guard handoff.isActive else {
            followAudioRoute()
            return
        }
        if isAudioOnly {
            takeBackFromHandoff()
            return
        }
        // A quality change reloads mpv only.
        guard handoff.videoId != video.videoId else { return }
        handoffTask?.cancel()
        handoffTask = Task { [weak self] in
            await self?.continueHandoff(with: video, startAt: startAt)
        }
    }

    /// Loads the current video's HLS stream into AVPlayer, then switches
    /// over at mpv's position. False when the stream couldn't be loaded.
    private func handOff() async -> Bool {
        if handoff.isActive {
            return true
        }
        guard let video = currentVideo, streamTarget != nil else { return false }
        handoff.isPreparing = true
        defer { handoff.isPreparing = false }
        let startAt = video.isLive ? nil : (playbackPosition ?? resumePosition)
        guard let url = await hlsURL(for: video), currentVideo?.videoId == video.videoId,
              await handoff.load(url: url, videoId: video.videoId, at: startAt),
              !Task.isCancelled, currentVideo?.videoId == video.videoId else {
            if !handoff.isActive {
                handoff.reset()
            }
            return false
        }
        let wasPlaying: Bool
        switch player.state {
        case .playing, .buffering, .loading: wasPlaying = true
        case .idle, .paused, .failed: wasPlaying = false
        }
        // mpv kept playing while the stream loaded.
        let position = video.isLive ? nil : playbackPosition
        handoff.setSpeed(playbackSpeed)
        handoff.isActive = true
        player.handOff(to: handoff)
        if let position {
            await handoff.seekExactly(to: position)
        }
        if wasPlaying {
            handoff.resume()
        }
        refreshPictureInPicture()
        updateNowPlaying()
        return true
    }

    /// The next video started while AVPlayer had the video: load its stream
    /// too, or let mpv play it.
    private func continueHandoff(with video: YouTubeVideo, startAt: Double?) async {
        guard let url = await hlsURL(for: video), currentVideo?.videoId == video.videoId,
              await handoff.load(url: url, videoId: video.videoId, at: startAt),
              !Task.isCancelled, currentVideo?.videoId == video.videoId else {
            if currentVideo?.videoId == video.videoId, !Task.isCancelled {
                takeBackFromHandoff(playing: true)
            }
            return
        }
        handoff.setSpeed(playbackSpeed)
        handoff.resume()
        updateNowPlaying()
    }

    /// mpv carries on from where AVPlayer got to, playing if AVPlayer was
    /// unless `playing` says otherwise.
    private func takeBackFromHandoff(playing: Bool? = nil) {
        handoffTask?.cancel()
        handoffTask = nil
        guard handoff.isActive else {
            handoff.reset()
            refreshPictureInPicture()
            return
        }
        let position = currentVideo?.isLive == true ? nil : handoff.currentPosition
        let isPlaying = playing ?? handoff.isPlaying
        handoff.reset()
        player.takeBack(seekTo: position, playing: isPlaying)
        refreshPictureInPicture()
        updateNowPlaying()
    }

    /// AVPlayer, if it has the video, goes quiet while the next one loads.
    fileprivate func quietHandoffUntilNextLoads() {
        if handoff.isActive {
            handoff.pause()
        }
    }

    /// The player is closing: AVPlayer lets go without mpv picking up.
    fileprivate func endHandoff() {
        handoffTask?.cancel()
        handoffTask = nil
        handoff.reset()
        player.releaseStandIn()
        player.pictureInPicture.stop()
        refreshPictureInPicture()
    }

    /// A live stream's player target is already its HLS playlist; anything
    /// else asks a client that has one for every video.
    private func hlsURL(for video: YouTubeVideo) async -> URL? {
        if video.isLive, let target = streamTarget, target.hasPrefix("http") {
            return URL(string: target)
        }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let url = try await StreamFallback.resolveHLSManifest(videoId: video.videoId, using: client)
            return URL(string: url)
        } catch {
            if !Task.isCancelled {
                TopiLog.player.error("No HLS stream for \(video.videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }
}

// MARK: - Live chat

extension TopiPlayerManager {
    /// Starts or stops following the chat as the video or the expanded
    /// player changes.
    fileprivate func followLiveChat() {
        let source = isExpanded ? liveChat : nil
        guard source != followedLiveChat else { return }
        followedLiveChat = source
        liveChatTask?.cancel()
        liveChatTask = nil
        guard let source else {
            liveChatModel.reset()
            return
        }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        liveChatTask = Task { [weak self] in
            guard let model = self?.liveChatModel else { return }
            await model.run(source: source, client: client) { [weak self] in
                self?.playbackPosition
            }
        }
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

// MARK: - Shorts

extension TopiPlayerManager {
    /// While a Shorts pager is on screen the floating player steps aside;
    /// it comes back, paused, once you leave. Asked per tab so a tab switch
    /// settles it in the same frame: SwiftUI tells the old tab it's gone
    /// only after the new one is up.
    func isShowingShorts(in tab: AppTab) -> Bool {
        visibleShortsScreens[tab, default: 0] > 0
    }

    /// Counted rather than flagged: pushing one Shorts pager over another
    /// shows the new one before the old one goes.
    func shortsScreenAppeared(in tab: AppTab) {
        visibleShortsScreens[tab, default: 0] += 1
        pauseForExternalPlayback()
    }

    func shortsScreenDisappeared(in tab: AppTab) {
        visibleShortsScreens[tab] = max(0, visibleShortsScreens[tab, default: 0] - 1)
    }

    /// Pauses the main video (saving where it got to) so another player
    /// can have the sound.
    func pauseForExternalPlayback() {
        if player.state.isPlaying {
            player.pause()
            saveCurrentProgress()
            updateNowPlaying()
        }
    }
}

// MARK: - SponsorBlock

extension TopiPlayerManager {
    /// Loads the video's segments, then skips the ones set to skip as
    /// playback reaches them, once each.
    fileprivate func followSponsorSegments(in videoId: String) async {
        do {
            let segments = try await SponsorBlockClient.segments(for: videoId)
            guard !Task.isCancelled, currentVideo?.videoId == videoId else { return }
            sponsorSegments = segments
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("SponsorBlock failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        guard !sponsorSegments.isEmpty else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, currentVideo?.videoId == videoId else { return }
            skipSponsorSegmentIfNeeded()
        }
    }

    private func skipSponsorSegmentIfNeeded() {
        guard isPlayingNow, let position = playbackPosition else { return }
        // Loop goes back to the start without an event, so a jump from the end to the start skips them all again
        if isLooping, position < 2,
           furthestPlayedPosition > max(player.durationSeconds - 2, position + 1) {
            skippedSegmentIDs = []
            furthestPlayedPosition = position
        }
        furthestPlayedPosition = max(furthestPlayedPosition, position)
        let settings = TopiSettings.shared
        guard let segment = sponsorSegments.first(where: { segment in
            !skippedSegmentIDs.contains(segment.id)
                && position >= segment.start
                && position < segment.end - 0.5
                && settings.sponsorBlockAction(for: segment.category) == .skip
        }) else { return }
        skippedSegmentIDs.insert(segment.id)
        // A skip to the end wraps straight to the start while looping
        furthestPlayedPosition = max(furthestPlayedPosition, segment.end)
        seek(to: segment.end)
        updateNowPlaying()
        ToastCenter.shared.show("Skipped \(segment.category.title.lowercased())", systemImage: "forward.fill")
    }
}

// MARK: - Picture in picture on leaving the app

extension TopiPlayerManager {
    /// The system opens picture in picture itself on backgrounding; this only refreshes the player's say first
    func scenePhaseChanged(from oldPhase: ScenePhase, to phase: ScenePhase) {
        if oldPhase == .active, phase == .inactive {
            refreshPictureInPicture()
        }
    }
}
