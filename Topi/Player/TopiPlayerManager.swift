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
    // Setters and helpers are internal only so the TopiPlayerManager+ files can reach them; views just read
    var currentVideo: YouTubeVideo? {
        didSet { updateTrackCommands() }
    }
    var relatedVideos: [YouTubeVideo] = [] {
        didSet {
            visibleRelatedCache = nil
            updateTrackCommands()
        }
    }
    @ObservationIgnored var visibleRelatedCache: FilteredVideos?
    private(set) var commentsContinuation: String?
    private(set) var likeCountText: String?
    private(set) var isLoadingStream = false
    /// Set once a stream that wouldn't play was resolved again, so a second failure shows the error
    private var hasRetriedStream = false
    private(set) var streamError: String?
    private(set) var streamTarget: String?
    private(set) var captionTracks: [YouTubeCaptionTrack] = []
    var selectedCaptionTrack: YouTubeCaptionTrack?
    /// A live stream's rewind window and where playback sits in it; nil when it can't be rewound
    var liveRewind: LiveRewind?
    /// What mpv plays for the live stream, so rewinding reloads the same variant
    var liveSource: LiveSource?
    @ObservationIgnored var liveAnchorTask: Task<Void, Never>?
    /// The video's audio languages when it has more than one, original first
    private(set) var audioTracks: [AudioTrack] = []
    /// The track picked in the player for this video; nil follows the Dubbed Audio setting
    var selectedAudioTrackId: String?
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
    @ObservationIgnored var liveChatTask: Task<Void, Never>?
    @ObservationIgnored var followedLiveChat: LiveChatSource?
    /// YouTube's reason a live stream has no chat.
    private(set) var chatUnavailableMessage: String?
    /// Videos queued with "Play next" or "Add to queue". They play before
    /// the playlist carries on or autoplay picks a related video.
    var queue: [YouTubeVideo] = [] {
        didSet { updateTrackCommands() }
    }
    /// The playlist being played through, when playback started from one.
    var playlist: PlaybackPlaylist? {
        didSet { updateTrackCommands() }
    }
    var isLoadingMorePlaylist = false
    /// Videos played before the current one, newest last, for Previous.
    var history: [YouTubeVideo] = [] {
        didSet { updateTrackCommands() }
    }
    /// Token for the next batch of related videos.
    var relatedContinuation: String?
    var isLoadingMoreRelated = false
    /// When playback pauses by itself; nil when the sleep timer is off.
    var sleepTimer: SleepTimer?
    /// Plays the audio stream alone, the thumbnail in place of the video.
    var isAudioOnly = TopiSettings.shared.rememberAudioOnly && TopiSettings.shared.lastAudioOnly
    /// Repeats the current video; off again when another starts
    var isLooping = false
    /// SponsorBlock segments in the current video, when it's turned on.
    var sponsorSegments: [SponsorSegment] = []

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
    var isZoomedToFill = false
    /// Asked for by the keyboard; the watch page opens fullscreen, since it holds what fullscreen shows
    var wantsFullscreen = false
    /// Shorts screens on screen right now, by tab; see `isShowingShorts(in:)`.
    var visibleShortsScreens: [AppTab: Int] = [:]

    let player = MpvPlayerController()
    /// Has the video on an AirPlay screen, which mpv can't do
    let handoff = AVHandoffPlayer()

    weak var session: YouTubeAccountSession?
    var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var captionsTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    var watchTimeReporter: YouTubeWatchTimeReporter?
    var watchTimeTask: Task<Void, Never>?
    var sleepTimerTask: Task<Void, Never>?
    var handoffTask: Task<Void, Never>?
    var audioRouteTask: Task<Void, Never>?
    private var sponsorTask: Task<Void, Never>?
    /// Segments already skipped in this video: seeking back into one plays it.
    var skippedSegmentIDs: Set<String> = []
    /// The furthest the video got since it last started, to spot Loop going round again
    @ObservationIgnored var furthestPlayedPosition: Double = 0
    var resumePosition: Double?
    /// The playing stream's loudness, for Steady volume
    private(set) var streamLoudnessDb: Double?
    /// The Stats panel is over the video
    var isShowingStats = false
    /// Where the last skip went. mpv reports the new position a moment
    /// later, so quick repeated skips build on this instead.
    var lastSkip: (target: Double, at: Date)?
    let progressStore = PlaybackProgressStore.shared
    var remoteCommandTargets: [Any] = []
    var nowPlayingArtwork: MPMediaItemArtwork?
    var nowPlayingArtworkURL: String?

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
    func begin(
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
        audioTracks = []
        selectedAudioTrackId = nil
        liveRewind = nil
        stopLiveSource()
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
        audioTracks = []
        selectedAudioTrackId = nil
        liveRewind = nil
        stopLiveSource()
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
        hasRetriedStream = false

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
        player.onPlaybackFailed = { [weak self] hadLoaded in
            self?.recoverFromStreamFailure(of: video, hadLoaded: hadLoaded)
        }
    }

    /// mpv couldn't open the stream or lost it: tells SwiftyTube, so it checks
    /// that client's URLs again, and resolves once more from where it was
    private func recoverFromStreamFailure(of video: YouTubeVideo, hadLoaded: Bool) {
        guard currentVideo?.videoId == video.videoId, !isLoadingStream else { return }
        guard !hasRetriedStream else {
            streamError = "This video couldn’t be played right now."
            return
        }
        hasRetriedStream = true
        if hadLoaded, !video.isLive, player.positionSeconds > 0 {
            resumePosition = player.positionSeconds
        }
        TopiLog.player.notice("Stream failed to open or mid-play, resolving \(video.videoId, privacy: .public) again")
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await StreamFallback.streamFailed(videoId: video.videoId, using: client)
            await self?.resolveAndPlay(video: video, forceRefresh: true)
        }
    }

    /// When the current video ends, the next one plays: see `advance`.
    func autoplayNextIfNeeded() {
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

    func resolveAndPlay(video: YouTubeVideo, forceRefresh: Bool) async {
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
                    audioOnly: isAudioOnly && !video.isLive,
                    audioTrack: audioTrackPreference
                )
                if Task.isCancelled { return }
                if resolved.isLive {
                    markCurrentVideoLive(video.videoId)
                }
                let live = resolved.isLive
                    ? await prepareLiveSource(for: resolved.target, bitrate: resolved.hlsBitrate)
                    : nil
                if Task.isCancelled { return }
                streamTarget = resolved.target
                streamLoudnessDb = resolved.loudnessDb
                applySteadyVolume()
                player.isLive = resolved.isLive
                player.play(
                    target: live?.target ?? resolved.target,
                    startAt: resolved.isLive ? nil : resumePosition,
                    hlsBitrate: resolved.hlsBitrate,
                    // The proxy's playlist starts where playback should
                    liveStartIndex: live?.window != nil ? 0 : nil
                )
                if let live {
                    liveSource = live
                    beginLiveRewind(live)
                }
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
            audioTracks = FormatSelector.audioTracks(inPlayer: playerJSON)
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

    func saveCurrentProgress() {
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
