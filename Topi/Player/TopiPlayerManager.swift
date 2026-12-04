//
//  TopiPlayerManager.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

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
        didSet { updateTrackCommands() }
    }
    private(set) var commentsContinuation: String?
    private(set) var likeCountText: String?
    private(set) var isLoadingStream = false
    private(set) var streamError: String?
    private(set) var streamTarget: String?
    private(set) var captionTracks: [YouTubeCaptionTrack] = []
    private(set) var selectedCaptionTrack: YouTubeCaptionTrack?
    private(set) var chapters: [YouTubeChapter] = []
    /// Description, upload date and subscriber count from the watch page.
    private(set) var videoDetails: YouTubeVideoDetails?
    /// Live chat while the current video is broadcasting, chat replay once
    /// its stream has ended; nil when it has no chat.
    private(set) var liveChat: LiveChatSource?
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

    enum QueueResult {
        /// Nothing was playing, so it started right away.
        case playing
        case queued
        case alreadyPlaying
    }

    var isExpanded = false
    var isFullscreen = false

    let player = MpvPlayerController()

    private weak var session: YouTubeAccountSession?
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var captionsTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var resumePosition: Double?
    /// Where the last skip went. mpv reports the new position a moment
    /// later, so quick repeated skips build on this instead.
    private var lastSkip: (target: Double, at: Date)?
    private let progressStore = PlaybackProgressStore.shared
    private var remoteCommandTargets: [Any] = []
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var nowPlayingArtworkURL: String?

    func attach(session: YouTubeAccountSession) {
        self.session = session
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
        saveCurrentProgress()
        if remembersCurrent, let current = currentVideo, current.videoId != video.videoId {
            history.append(current)
            if history.count > Self.historyLimit {
                history.removeFirst(history.count - Self.historyLimit)
            }
        }
        currentVideo = video
        queue.removeAll { $0.videoId == video.videoId }

        let savedPosition = progressStore.position(for: video.videoId)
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
        if case .playing = player.state {
            player.pause()
            saveCurrentProgress()
        } else {
            player.resume()
        }
        updateNowPlaying()
    }

    func pauseForExternalPlayback() {
        if case .playing = player.state {
            player.pause()
            saveCurrentProgress()
            updateNowPlaying()
        }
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
        saveCurrentProgress()
        loadTask?.cancel()
        metadataTask?.cancel()
        captionsTask?.cancel()
        progressTask?.cancel()
        player.clearSubtitles()
        player.onPlaybackEnded = nil
        player.stop()
        currentVideo = nil
        streamTarget = nil
        streamError = nil
        likeCountText = nil
        isLoadingStream = false
        relatedVideos = []
        commentsContinuation = nil
        captionTracks = []
        selectedCaptionTrack = nil
        chapters = []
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

        player.configure()
        player.stop()
        player.clearSubtitles()
        player.setSpeed(playbackSpeed)
        streamTarget = nil
        streamError = nil
        likeCountText = nil
        relatedVideos = []
        captionTracks = []
        selectedCaptionTrack = nil
        chapters = []
        videoDetails = nil
        liveChat = nil
        chatUnavailableMessage = nil
        relatedContinuation = nil
        isLoadingMoreRelated = false
        lastSkip = nil

        session?.recordWatch(video)

        loadTask = Task { [weak self] in
            await self?.resolveAndPlay(video: video, forceRefresh: forceRefresh)
        }
        metadataTask = Task { [weak self] in
            await self?.loadWatchMetadata(for: video)
        }
        captionsTask = Task { [weak self] in
            await self?.loadCaptionTracks(for: video.videoId)
        }
        progressTask = Task { [weak self] in
            await self?.trackProgress()
        }
        player.onPlaybackEnded = { [weak self] in
            self?.autoplayNextIfNeeded()
        }
    }

    /// When the current video ends, the next one plays: see `advance`.
    private func autoplayNextIfNeeded() {
        guard currentVideo != nil, streamTarget != nil else { return }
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
                let resolved = try await YouTubeStreamTarget.resolveStream(
                    videoId: video.videoId,
                    using: client,
                    quality: quality
                ) { [weak self] info in
                    guard let trackingUrl = info.playbackUrl else { return }
                    await self?.session?.registerRemotePlayback(trackingUrl: trackingUrl)
                }
                if Task.isCancelled { return }
                if resolved.isLive {
                    markCurrentVideoLive(video.videoId)
                }
                streamTarget = resolved.target
                player.play(
                    target: resolved.target,
                    startAt: resolved.isLive ? nil : resumePosition,
                    hlsBitrate: resolved.hlsBitrate
                )
                player.setSpeed(playbackSpeed)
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

    private func loadCaptionTracks(for videoId: String) async {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let playerJSON = try await client.player(videoId: videoId, client: .web)
            if Task.isCancelled { return }
            captionTracks = YouTubeWatchParser.captionTracks(in: playerJSON)
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("Caption tracks failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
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
        guard let video = currentVideo, !video.isLive else { return }
        let position = player.positionSeconds
        guard position.isFinite, position > 3 else { return }

        let duration = player.durationSeconds
        if duration > 0, position >= duration - 5 {
            progressStore.markFinished(video.videoId)
        } else {
            progressStore.save(position, duration: duration, for: video.videoId)
        }
    }

    // MARK: - Now Playing & remote commands

    private var isPlayingNow: Bool {
        if case .playing = player.state { return true }
        return false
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
                self.player.seek(to: self.player.positionSeconds + 10)
            }
            return .success
        })

        remoteCommandTargets.append(center.seekBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.player.seek(to: max(self.player.positionSeconds - 10, 0))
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
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { return }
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

    /// The first related video that isn't this one, wasn't marked "Not
    /// interested" and wasn't just watched (related lists usually lead
    /// straight back to the previous video).
    private var nextRelatedVideo: YouTubeVideo? {
        guard let current = currentVideo else { return nil }
        let recent = Set(history.suffix(10).map(\.videoId))
        return relatedVideos.first {
            $0.videoId != current.videoId
                && !recent.contains($0.videoId)
                && session?.isNotInterested($0.videoId) != true
        }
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

    /// Long-press: plays at 2× until released, then back to the chosen speed.
    func setSpeedBoost(_ active: Bool) {
        guard currentVideo?.isLive != true else { return }
        player.setSpeed(active ? 2 : playbackSpeed)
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
