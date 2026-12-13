//
//  TopiPlayerManager+Cast.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import OSLog
import SwiftyTube

// MARK: - Google Cast

extension TopiPlayerManager {
    var cast: CastController { .shared }

    func setUpCast() {
        cast.onSessionStarted = { [weak self] in
            self?.handOffToCast()
        }
        cast.onSessionEnded = { [weak self] position, wasPlaying in
            self?.takeBackFromCast(at: position, playing: wasPlaying)
        }
        cast.onPlaybackEnded = { [weak self] in
            self?.autoplayNextIfNeeded()
        }
        cast.onFailure = { [weak self] in
            guard let self else { return }
            self.takeBackFromCast(at: self.cast.positionSeconds, playing: true)
        }
    }

    /// A device just connected: mpv pauses and the device picks the video up where it was
    func handOffToCast() {
        guard cast.isConnected, let video = currentVideo, streamTarget != nil, !cast.isActive else { return }
        // AirPlay's AVPlayer lets go first, after giving its position
        let handoffPosition = handoff.isActive ? handoff.currentPosition : nil
        let wasPlaying = handoff.isActive ? handoff.isPlaying : player.state.isPlaying || player.state.isWaiting
        if handoff.isActive {
            endHandoff()
        }
        let startAt = video.isLive ? nil : (handoffPosition ?? playbackPosition ?? resumePosition)
        cast.isActive = true
        player.handOff(to: cast)
        refreshPictureInPicture()
        updateNowPlaying()
        cast.loadTask?.cancel()
        cast.loadTask = Task { [weak self] in
            await self?.loadOnCast(video, startAt: startAt, autoplay: wasPlaying)
        }
    }

    /// A stream started in mpv; the device plays it too while it has the video
    func followCast(to video: YouTubeVideo, startAt: Double?) {
        guard cast.isConnected else { return }
        guard cast.isActive else {
            handOffToCast()
            return
        }
        // A quality or audio change reloads mpv only
        guard cast.videoId != video.videoId else { return }
        cast.loadTask?.cancel()
        cast.loadTask = Task { [weak self] in
            await self?.loadOnCast(video, startAt: startAt, autoplay: true)
        }
    }

    private func loadOnCast(_ video: YouTubeVideo, startAt: Double?, autoplay: Bool) async {
        guard let media = await castMedia(for: video) else {
            if !Task.isCancelled, currentVideo?.videoId == video.videoId {
                takeBackFromCast(at: startAt, playing: autoplay)
            }
            return
        }
        guard !Task.isCancelled, cast.isActive, currentVideo?.videoId == video.videoId else { return }
        cast.load(media, startAt: startAt, autoplay: autoplay, speed: playbackSpeed)
        updateNowPlaying()
    }

    /// The video through the local relay: YouTube's MP4 files as DASH, or its HLS for a live stream (or when that fails)
    private func castMedia(for video: YouTubeVideo) async -> CastMedia? {
        do {
            var served = video.isLive ? nil : try? await mp4Stream(for: video)
            if served == nil {
                guard let manifest = await hlsURL(for: video), !Task.isCancelled else { return nil }
                served = try await CastStreamProxy.shared.serve(manifest: manifest, deviceAddress: cast.deviceAddress)
            }
            guard let served, !Task.isCancelled else { return nil }
            var media = CastMedia(
                videoId: video.videoId,
                url: served.url,
                isLive: video.isLive,
                format: served.format,
                title: video.title,
                channel: video.channelTitle,
                thumbnailURL: URL(string: video.thumbnailURL ?? ArtworkURLs.fallback(for: video.videoId)),
                duration: video.durationSeconds.map(Double.init)
            )
            // The caption list loads beside the stream: wait for it, so the device gets every track
            await captionsTask?.value
            guard !Task.isCancelled, currentVideo?.videoId == video.videoId else { return nil }
            let tracks = captionTracks.filter { $0.baseURL != nil }
            let sources = tracks.compactMap { track in
                track.baseURL.flatMap { $0.hasPrefix("file:") ? URL(string: $0) : Self.webVTTURL(from: $0).flatMap(URL.init(string:)) }
            }
            if sources.count == tracks.count {
                media.captions = Array(zip(tracks, await CastStreamProxy.shared.serveCaptions(sources)))
                media.selectedCaption = selectedCaptionTrack
            }
            return media
        } catch {
            TopiLog.player.error("Cast relay failed for \(video.videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// H.264 up to 1080p with AAC, as downloads get them, in the audio track playing here
    private func mp4Stream(for video: YouTubeVideo) async throws -> CastStreamProxy.Served {
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        let request = DownloadRequest(quality: .p1080, audioTrack: audioTrackPreference, captions: nil)
        var plan = try await DownloadResolver.resolve(video.videoId, for: request, using: client)
        if plan.audio != nil, !plan.audioIsAAC {
            plan.audio = try await DownloadResolver.audio(video.videoId, track: plan.audioTrack, using: client).audio
        }
        guard let videoURL = plan.video else { throw CastStreamProxy.ProxyError.notMP4 }
        let duration = plan.duration ?? video.durationSeconds.map(Double.init) ?? 0
        return try await CastStreamProxy.shared.serve(video: videoURL, audio: plan.audio, duration: duration, deviceAddress: cast.deviceAddress)
    }

    /// The device shows the captions picked here; a track it wasn't loaded with reloads it where it is
    func syncCastCaptions() {
        guard cast.isActive, let video = currentVideo, !cast.showCaptions(selectedCaptionTrack) else { return }
        let position = cast.positionSeconds
        let playing = cast.state != .paused
        cast.loadTask?.cancel()
        cast.loadTask = Task { [weak self] in
            await self?.loadOnCast(video, startAt: video.isLive ? nil : position, autoplay: playing)
        }
    }

    /// mpv carries on from where the device got to
    func takeBackFromCast(at position: Double?, playing: Bool) {
        cast.loadTask?.cancel()
        cast.loadTask = nil
        guard cast.isActive else { return }
        cast.isActive = false
        Task { await CastStreamProxy.shared.stop() }
        guard player.standIn === cast else { return }
        player.takeBack(seekTo: currentVideo?.isLive == true ? nil : position, playing: playing)
        refreshPictureInPicture()
        updateNowPlaying()
    }

    /// The player is closing: the device stops, the session stays for the next video
    func endCasting() {
        cast.loadTask?.cancel()
        cast.loadTask = nil
        guard cast.isActive else { return }
        cast.isActive = false
        cast.stopMedia()
        Task { await CastStreamProxy.shared.stop() }
    }
}
