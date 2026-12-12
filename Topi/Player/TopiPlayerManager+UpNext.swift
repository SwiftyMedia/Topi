//
//  TopiPlayerManager+UpNext.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import OSLog
import SwiftyTube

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
    /// A mix, which `next` keeps extending from its last video
    var isMix = false

    var current: YouTubeVideo? {
        videos.indices.contains(index) ? videos[index] : nil
    }

    var hasNext: Bool {
        index + 1 < videos.count || continuation != nil || isMix
    }
}

extension TopiPlayerManager {
    static let historyLimit = 50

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
    func advance(userInitiated: Bool) {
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
        shuffled: Bool = false,
        isMix: Bool = false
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
            isShuffled: shuffled,
            isMix: isMix
        )
        begin(items[start], expand: true)
    }

    /// Loads a playlist's first page and plays it. False when it couldn't
    /// be loaded or has no playable videos.
    func playPlaylist(id: String, title: String, shuffled: Bool) async -> Bool {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        let plainId = id.hasPrefix("VL") ? String(id.dropFirst(2)) : id
        if YouTubeFeeds.isMix(plainId) {
            return await playMix(id: plainId, title: title, shuffled: shuffled, using: client)
        }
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

    /// Starts a mix from YouTube's first pick; it keeps growing as it plays
    private func playMix(id: String, title: String, shuffled: Bool, using client: InnerTubeClient) async -> Bool {
        do {
            let json = try await client.next(playlistId: id, client: .web)
            guard let panel = YouTubePlaylistPanelParser.panel(in: json) else { return false }
            let videos = panel.videos.filter { !$0.isShort }
            guard !videos.isEmpty else { return false }
            playPlaylist(
                id: id,
                title: panel.title.isEmpty ? title : panel.title,
                videos: videos,
                shuffled: shuffled,
                isMix: panel.isInfinite
            )
            return true
        } catch {
            TopiLog.player.error("Mix load failed for \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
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

    /// Appends the playlist's next page, or a mix's next videos. A shuffled
    /// playlist shuffles the new videos in after the ones already lined up.
    func loadMorePlaylist() async {
        guard !isLoadingMorePlaylist, let list = playlist, list.continuation != nil || list.isMix else { return }
        isLoadingMorePlaylist = true
        defer { isLoadingMorePlaylist = false }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        do {
            let fetched: [YouTubeVideo]
            var next: String?
            if list.isMix, let last = list.videos.last {
                // A mix grows from its last video: `next` lists that one and what follows
                let mixId = list.id.hasPrefix("VL") ? String(list.id.dropFirst(2)) : list.id
                let json = try await client.next(
                    videoId: last.videoId, playlistId: mixId, index: list.videos.count - 1, client: .web
                )
                fetched = YouTubePlaylistPanelParser.panel(in: json)?.videos ?? []
            } else if let token = list.continuation {
                let json = try await client.browse(continuation: token, client: .web)
                fetched = YouTubeFeedParser.videos(in: json)
                let following = YouTubeFeedParser.continuation(in: json)
                next = following == token ? nil : following
            } else {
                return
            }
            guard var current = playlist, current.id == list.id, current.videos.count == list.videos.count else { return }
            var seen = Set(current.videos.map(\.videoId))
            var added = fetched.filter { !$0.isShort && seen.insert($0.videoId).inserted }
            if current.isShuffled {
                added.shuffle()
            }
            current.videos += added
            if current.isMix {
                // Nothing new means the mix has run out
                current.isMix = !added.isEmpty
            } else {
                current.continuation = next
            }
            playlist = current
        } catch {
            TopiLog.player.debug("Playlist continuation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Loads more of a long playlist a few videos before the end.
    func prefetchPlaylistIfNeeded() {
        guard let list = playlist, list.continuation != nil || list.isMix, list.index >= list.videos.count - 3 else { return }
        Task { await loadMorePlaylist() }
    }
}

/// `visibleRelatedVideos` and the blocked channels and words it was filtered with
struct FilteredVideos {
    let channels: [ContentFilter.BlockedChannel]
    let keywords: [String]
    let videos: [YouTubeVideo]
}
