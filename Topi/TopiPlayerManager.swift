import Foundation
import Observation
import OSLog
import SwiftUI
import SwiftyTube

@MainActor
@Observable
final class TopiPlayerManager {
    private(set) var currentVideo: YouTubeVideo?
    private(set) var relatedVideos: [YouTubeVideo] = []
    private(set) var commentsContinuation: String?
    private(set) var likeCountText: String?
    private(set) var isLoadingStream = false
    private(set) var streamError: String?
    private(set) var streamTarget: String?

    var isExpanded = false
    var isFullscreen = false

    let player = MpvPlayerController()

    private weak var session: YouTubeAccountSession?
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?

    func attach(session: YouTubeAccountSession) {
        self.session = session
    }

    // MARK: - Playback

    func playNow(_ video: YouTubeVideo, expand: Bool = true) {
        currentVideo = video
        isExpanded = expand
        startLoading(video: video, forceRefresh: false)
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
        likeCountText = nil
        isLoadingStream = false
        relatedVideos = []
        commentsContinuation = nil
        isExpanded = false
        isFullscreen = false
    }

    // MARK: - Internal Loading

    private func startLoading(video: YouTubeVideo, forceRefresh: Bool) {
        loadTask?.cancel()
        metadataTask?.cancel()

        player.configure()
        player.stop()
        streamTarget = nil
        streamError = nil
        likeCountText = nil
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
            relatedVideos = watch.related.filter { !$0.isShort }
            likeCountText = watch.video?.likeCountText
            commentsContinuation = watch.commentsContinuation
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
}
