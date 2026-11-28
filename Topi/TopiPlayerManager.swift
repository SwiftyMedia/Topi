import Foundation
import Observation
import OSLog
import SwiftUI
import SwiftyTube

@MainActor
@Observable
final class TopiPlayerManager {
    private(set) var currentVideo: YouTubeVideo?
    private(set) var queue: [YouTubeVideo] = []
    private(set) var currentIndex: Int?
    private(set) var relatedVideos: [YouTubeVideo] = []
    private(set) var isLoadingStream = false
    private(set) var streamError: String?
    private(set) var streamTarget: String?

    var isExpanded = false
    var isFullscreen = false

    let player = MpvPlayerController()

    private weak var session: YouTubeAccountSession?
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?

    init() {
        player.onPlaybackEnded = { [weak self] in
            self?.handlePlaybackEnded()
        }
    }

    func attach(session: YouTubeAccountSession) {
        self.session = session
    }

    var hasNext: Bool {
        guard let currentIndex else { return false }
        return currentIndex + 1 < queue.count
    }

    var hasPrevious: Bool {
        guard let currentIndex else { return false }
        return currentIndex > 0
    }

    var upNext: [YouTubeVideo] {
        guard let currentIndex, currentIndex + 1 < queue.count else { return [] }
        return Array(queue[(currentIndex + 1)...])
    }

    // MARK: - Playback & Queue Actions

    func playNow(_ video: YouTubeVideo, expand: Bool = true) {
        if let existingIndex = queue.firstIndex(where: { $0.videoId == video.videoId }) {
            playFromQueue(at: existingIndex, expand: expand)
            return
        }

        if let currentIndex, !queue.isEmpty {
            let insertIndex = min(currentIndex + 1, queue.count)
            queue.insert(video, at: insertIndex)
            playFromQueue(at: insertIndex, expand: expand)
        } else {
            queue = [video]
            playFromQueue(at: 0, expand: expand)
        }
    }

    func playQueue(_ videos: [YouTubeVideo], startAt index: Int = 0, expand: Bool = true) {
        guard !videos.isEmpty else { return }
        let safeIndex = max(0, min(index, videos.count - 1))
        queue = videos
        playFromQueue(at: safeIndex, expand: expand)
    }

    func playNext(_ video: YouTubeVideo) {
        guard currentVideo != nil, let currentIndex else {
            playNow(video, expand: false)
            return
        }

        if let existingIndex = queue.firstIndex(where: { $0.videoId == video.videoId }) {
            if existingIndex == currentIndex { return }
            let removed = queue.remove(at: existingIndex)
            let adjustedCurrent = existingIndex < currentIndex ? currentIndex - 1 : currentIndex
            self.currentIndex = adjustedCurrent
            let target = min(adjustedCurrent + 1, queue.count)
            queue.insert(removed, at: target)
        } else {
            let target = min(currentIndex + 1, queue.count)
            queue.insert(video, at: target)
        }
    }

    func enqueue(_ video: YouTubeVideo) {
        guard currentVideo != nil else {
            playNow(video, expand: false)
            return
        }
        guard !queue.contains(where: { $0.videoId == video.videoId }) else { return }
        queue.append(video)
    }

    func playFromQueue(at index: Int, expand: Bool? = nil) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        let video = queue[index]
        currentVideo = video
        if let expand {
            isExpanded = expand
        }
        startLoading(video: video, forceRefresh: false)
    }

    func skipToNext() {
        guard let currentIndex, currentIndex + 1 < queue.count else { return }
        playFromQueue(at: currentIndex + 1)
    }

    func skipToPrevious() {
        guard let currentIndex, currentIndex > 0 else { return }
        playFromQueue(at: currentIndex - 1)
    }

    func removeFromQueue(at offsets: IndexSet) {
        guard let currentIndex else {
            queue.remove(atOffsets: offsets)
            return
        }

        let currentVideoId = queue.indices.contains(currentIndex) ? queue[currentIndex].videoId : nil
        let removingCurrent = offsets.contains(currentIndex)
        queue.remove(atOffsets: offsets)

        if queue.isEmpty {
            dismissPlayer()
            return
        }

        if removingCurrent {
            let nextIndex = min(currentIndex, queue.count - 1)
            playFromQueue(at: nextIndex)
        } else if let currentVideoId,
                  let updatedIndex = queue.firstIndex(where: { $0.videoId == currentVideoId }) {
            self.currentIndex = updatedIndex
        }
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let currentVideoId = currentIndex.flatMap { queue.indices.contains($0) ? queue[$0].videoId : nil }
        queue.move(fromOffsets: source, toOffset: destination)
        if let currentVideoId {
            currentIndex = queue.firstIndex(where: { $0.videoId == currentVideoId })
        }
    }

    func clearUpNext() {
        guard let currentIndex, queue.indices.contains(currentIndex) else { return }
        let keepCount = currentIndex + 1
        if queue.count > keepCount {
            queue.removeSubrange(keepCount...)
        }
    }

    func togglePlayPause() {
        if case .playing = player.state {
            player.pause()
        } else {
            player.resume()
        }
    }

    func pauseForExternalPlayback() {
        if case .playing = player.state {
            player.pause()
        }
    }

    func retryCurrent() {
        guard let currentVideo else { return }
        startLoading(video: currentVideo, forceRefresh: true)
    }

    func dismissPlayer() {
        loadTask?.cancel()
        metadataTask?.cancel()
        player.stop()
        currentVideo = nil
        streamTarget = nil
        streamError = nil
        isLoadingStream = false
        relatedVideos = []
        queue = []
        currentIndex = nil
        isExpanded = false
        isFullscreen = false
    }

    // MARK: - Internal Loading

    private func handlePlaybackEnded() {
        if TopiSettings.shared.autoplayQueue && hasNext {
            skipToNext()
        }
    }

    private func startLoading(video: YouTubeVideo, forceRefresh: Bool) {
        loadTask?.cancel()
        metadataTask?.cancel()

        player.configure()
        player.stop()
        streamTarget = nil
        streamError = nil
        relatedVideos = []

        session?.recordWatch(video)

        loadTask = Task { [weak self] in
            await self?.resolveAndPlay(video: video, forceRefresh: forceRefresh)
        }
        metadataTask = Task { [weak self] in
            await self?.loadWatchMetadata(for: video.videoId)
        }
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
                let resolvedTarget = try await YouTubeStreamTarget.resolve(
                    videoId: video.videoId,
                    using: client,
                    quality: quality
                ) { [weak self] info in
                    guard let trackingUrl = info.playbackUrl else { return }
                    await self?.session?.registerRemotePlayback(trackingUrl: trackingUrl)
                }
                if Task.isCancelled { return }
                streamTarget = resolvedTarget
                player.play(target: resolvedTarget)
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

    private func loadWatchMetadata(for videoId: String) async {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let nextJSON = try await client.next(videoId: videoId, client: .web)
            if Task.isCancelled { return }
            let watch = YouTubeWatchParser.watch(in: nextJSON, videoId: videoId)
            relatedVideos = watch.related
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("Watch metadata failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
