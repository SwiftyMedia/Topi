//
//  TopiPlayerManager+LiveRewind.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import OSLog
import SwiftyTube

/// What mpv plays for a live stream
struct LiveSource: Equatable {
    /// The local proxy's URL for the stream; the stream's own URL when the proxy couldn't start
    let target: String
    let bitrate: Int?
    /// How far back the stream goes; nil when it isn't proxied
    let window: HLSLiveWindow?

    /// How far behind live a fresh load starts, so one slow segment doesn't stall playback
    static let edgeSeconds: Double = 15
}

/// Where live playback sits in a stream's rewind window, measured from where a fresh load lands
struct LiveRewind: Equatable {
    let window: HLSLiveWindow
    /// How far behind the live edge playback was at `startedAt`
    var startLag: Double
    var startedAt: Date
    /// mpv's position at `startedAt`; nil until the stream plays
    var startPosition: Double?

    /// The furthest back a rewind reaches; the oldest segments drop out as the window slides
    var maxLag: Double {
        max(window.seconds - LiveSource.edgeSeconds - window.segmentSeconds * 3, 0)
    }

    /// Seconds behind live: the starting lag, plus any time since that didn't play (pauses, buffering)
    func lag(at date: Date, position: Double) -> Double {
        guard let startPosition else { return startLag }
        let played = max(position - startPosition, 0)
        return min(max(startLag + date.timeIntervalSince(startedAt) - played, 0), maxLag)
    }

    /// Close enough to the edge to call it live
    func isAtEdge(lag: Double) -> Bool {
        lag <= max(window.segmentSeconds * 2, 10)
    }
}

extension TopiPlayerManager {
    /// Shortest window worth a seek bar; streams with rewinding off list a few segments
    static let minimumRewindSeconds: Double = 120

    /// Serves the live stream to mpv through SwiftyTube's proxy, cut to the variant it plays, so it starts
    /// quickly and doesn't stall; the stream's own URL when that fails
    func prepareLiveSource(for target: String, bitrate: Int?) async -> LiveSource {
        do {
            guard let base = URL(string: target) else { throw StreamError.noStreamUrl }
            let playlist = try await HLSMultivariantPlaylist.fetch(url: target)
            let trimmed = HLSMultivariantPlaylist.singleVariant(of: playlist, baseURL: base, bandwidth: bitrate) ?? playlist
            let loaded = try await HLSLiveProxy.shared.load(
                multivariant: trimmed,
                baseURL: base,
                behindLive: LiveSource.edgeSeconds
            )
            return LiveSource(target: loaded.url.absoluteString, bitrate: bitrate, window: loaded.window)
        } catch {
            TopiLog.player.error("Live proxy failed, playing directly: \(error.localizedDescription, privacy: .public)")
            return LiveSource(target: target, bitrate: bitrate, window: nil)
        }
    }

    /// Shows the rewind bar when the stream keeps enough of itself, then anchors once it plays
    func beginLiveRewind(_ source: LiveSource) {
        guard let window = source.window, window.seconds >= Self.minimumRewindSeconds else { return }
        liveRewind = LiveRewind(window: window, startLag: 0, startedAt: .now, startPosition: nil)
        anchorLiveRewind()
    }

    /// Seconds behind the live edge now
    var liveLag: Double {
        liveRewind?.lag(at: .now, position: player.positionSeconds) ?? 0
    }

    /// Plays from `seconds` behind live; close to zero rejoins the edge
    func seekLive(behind seconds: Double) {
        guard var rewind = liveRewind, let source = liveSource, currentVideo?.isLive == true else { return }
        let toEdge = rewind.isAtEdge(lag: seconds)
        let behind = toEdge ? 0 : min(seconds, rewind.maxLag)
        rewind.startLag = behind
        rewind.startedAt = .now
        rewind.startPosition = nil
        liveRewind = rewind
        let videoId = currentVideo?.videoId
        Task {
            guard let url = await HLSLiveProxy.shared.restart(behindLive: LiveSource.edgeSeconds + behind),
                  currentVideo?.videoId == videoId, liveSource != nil else { return }
            liveSource = LiveSource(target: url.absoluteString, bitrate: source.bitrate, window: source.window)
            player.play(target: url.absoluteString, hlsBitrate: source.bitrate, liveStartIndex: 0)
            anchorLiveRewind()
        }
    }

    /// Forgets the live stream, and stops the proxy fetching ahead for it
    func stopLiveSource() {
        guard let source = liveSource else { return }
        liveSource = nil
        if source.window != nil {
            Task { await HLSLiveProxy.shared.stop() }
        }
    }

    /// Starts the lag clock once the (re)loaded stream plays, so loading time doesn't count
    private func anchorLiveRewind() {
        liveAnchorTask?.cancel()
        liveAnchorTask = Task { [weak self] in
            let deadline = Date.now.addingTimeInterval(90)
            var lastPosition: Double?
            while Date.now < deadline {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                guard self.player.state == .playing else {
                    lastPosition = nil
                    continue
                }
                // mpv says it's playing before the first frame, so wait for the clock to move
                let position = self.player.positionSeconds
                guard let last = lastPosition, position > last else {
                    lastPosition = position
                    continue
                }
                guard var rewind = self.liveRewind, rewind.startPosition == nil else { return }
                rewind.startedAt = .now
                rewind.startPosition = position
                self.liveRewind = rewind
                return
            }
        }
    }
}
