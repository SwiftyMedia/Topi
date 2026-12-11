//
//  TopiPlayerManager+Queue.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import OSLog
import SwiftyTube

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
