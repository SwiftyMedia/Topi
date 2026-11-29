//
//  LibraryModel.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class LibraryModel {
    private(set) var remoteHistory: [YouTubeVideo] = []
    private(set) var isLoadingHistory = false
    private(set) var isLoadingMoreHistory = false
    private(set) var historyError: String?
    private(set) var historyContinuation: String?

    private(set) var likedVideos: [YouTubeVideo] = []
    private(set) var isLoadingLikes = false
    private(set) var isLoadingMoreLikes = false
    private(set) var likesError: String?
    private(set) var likesContinuation: String?

    func mergedHistory(local: [YouTubeVideo]) -> [YouTubeVideo] {
        var seen = Set<String>()
        var combined: [YouTubeVideo] = []
        for video in local + remoteHistory {
            if seen.insert(video.videoId).inserted {
                combined.append(video)
            }
        }
        return combined
    }

    func refreshHistory(using session: YouTubeAccountSession) async {
        guard session.isSignedIn else {
            remoteHistory = []
            historyContinuation = nil
            historyError = nil
            return
        }
        guard !isLoadingHistory else { return }

        isLoadingHistory = true
        historyError = nil
        defer { isLoadingHistory = false }

        do {
            let response = try await session.client.browse(
                browseId: YouTubeFeeds.history,
                client: .web
            )
            remoteHistory = YouTubeFeedParser.videos(in: response)
            historyContinuation = YouTubeFeedParser.continuation(in: response)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            if remoteHistory.isEmpty && session.localHistory.isEmpty {
                historyError = "Watch history couldn’t be loaded right now."
            }
            TopiLog.library.error("History feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMoreHistory(using session: YouTubeAccountSession) async {
        guard session.isSignedIn,
              let token = historyContinuation,
              !isLoadingMoreHistory,
              !isLoadingHistory else { return }

        isLoadingMoreHistory = true
        defer { isLoadingMoreHistory = false }

        do {
            let response = try await session.client.browse(
                continuation: token,
                client: .web
            )
            let newVideos = YouTubeFeedParser.videos(in: response)
            let existingIDs = Set(remoteHistory.map(\.videoId))
            remoteHistory.append(contentsOf: newVideos.filter { !existingIDs.contains($0.videoId) })
            let nextToken = YouTubeFeedParser.continuation(in: response)
            historyContinuation = (nextToken != token) ? nextToken : nil
        } catch {
            TopiLog.library.error("History continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func refreshLikes(using session: YouTubeAccountSession) async {
        guard session.isSignedIn else {
            likedVideos = []
            likesContinuation = nil
            likesError = nil
            return
        }
        guard !isLoadingLikes else { return }

        isLoadingLikes = true
        likesError = nil
        defer { isLoadingLikes = false }

        do {
            let response = try await session.client.browse(
                browseId: YouTubeFeeds.playlistBrowseId(YouTubeFeeds.likedVideosPlaylistId),
                client: .web
            )
            let videos = YouTubeFeedParser.videos(in: response)
            likedVideos = videos
            likesContinuation = YouTubeFeedParser.continuation(in: response)
            session.markLikedVideos(videos)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            if likedVideos.isEmpty {
                likesError = "Liked videos couldn’t be loaded right now."
            }
            TopiLog.library.error("Liked videos feed failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMoreLikes(using session: YouTubeAccountSession) async {
        guard session.isSignedIn,
              let token = likesContinuation,
              !isLoadingMoreLikes,
              !isLoadingLikes else { return }

        isLoadingMoreLikes = true
        defer { isLoadingMoreLikes = false }

        do {
            let response = try await session.client.browse(
                continuation: token,
                client: .web
            )
            let newVideos = YouTubeFeedParser.videos(in: response)
            let existingIDs = Set(likedVideos.map(\.videoId))
            let unique = newVideos.filter { !existingIDs.contains($0.videoId) }
            likedVideos.append(contentsOf: unique)
            session.markLikedVideos(unique)
            let nextToken = YouTubeFeedParser.continuation(in: response)
            likesContinuation = (nextToken != token) ? nextToken : nil
        } catch {
            TopiLog.library.error("Liked videos continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clearRemote() {
        remoteHistory = []
        historyContinuation = nil
        historyError = nil
        likedVideos = []
        likesContinuation = nil
        likesError = nil
    }
}
