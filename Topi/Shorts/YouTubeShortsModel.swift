//
//  YouTubeShortsModel.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// Metadata for one Short, fetched lazily from `/next` like YouPipe's
/// per-page `VideoInfo` lookup.
struct ShortInfo {
    var video: YouTubeVideo
    var commentsContinuation: String?
}

@MainActor
@Observable
final class YouTubeShortsModel {
    private(set) var videoIds: [String] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?

    private var continuation: String?
    private var didLoadInitial = false
    private var infos: [String: ShortInfo] = [:]

    private let client = InnerTubeClient(config: .youtube)
    private let store = YouTubeAuthStore()

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            await client.loadState(from: store)
            let page = try await client.shorts()
            videoIds = page.videoIds
            continuation = page.continuation
            didLoadInitial = true
            infos = [:]
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "Shorts are unavailable right now."
            TopiLog.shorts.error("Shorts feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMore() async {
        guard didLoadInitial,
              !isLoading,
              !isLoadingMore,
              let continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            let page = try await client.shorts(continuation: continuation)
            var seen = Set(videoIds)
            videoIds.append(contentsOf: page.videoIds.filter { seen.insert($0).inserted })
            self.continuation = page.continuation
        } catch {
            TopiLog.shorts.error("Shorts continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Title/channel/comments token for a Short, cached per id.
    func info(for videoId: String) async -> ShortInfo? {
        if let cached = infos[videoId] { return cached }
        do {
            await client.loadState(from: store)
            let json = try await client.next(videoId: videoId, client: .web)
            let watch = YouTubeWatchParser.watch(in: json, videoId: videoId)
            guard var video = watch.video else { return nil }
            video.isShort = true
            let info = ShortInfo(video: video, commentsContinuation: watch.commentsContinuation)
            infos[videoId] = info
            return info
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                return nil
            }
            TopiLog.shorts.error("Short info failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
