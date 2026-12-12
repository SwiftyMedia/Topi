//
//  YouTubePlayerModel.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// What the player needs to start a video.
struct ResolvedStreamTarget {
    /// mpv target: a URL, an HLS multivariant playlist or an EDL pair.
    let target: String
    /// Broadcasting right now.
    let isLive: Bool
    /// Live only: HLS variant bandwidth for mpv's `hls-bitrate`.
    let hlsBitrate: Int?
    /// Against YouTube's target, in dB, for Steady volume; nil when unknown
    let loudnessDb: Double?
}

enum YouTubeStreamTarget {
    /// Throws `UpcomingLiveStreamError` for streams that haven't started.
    static func resolveStream(
        videoId: String,
        using client: InnerTubeClient,
        quality: VideoQuality,
        chain: [FallbackClient]? = nil,
        audioOnly: Bool = false,
        audioTrack: AudioTrackPreference = .original,
        resolvedFormatHandler: (@Sendable (ResolvedFormatInfo) async -> Void)? = nil
    ) async throws -> ResolvedStreamTarget {
        var request = StreamResolveRequest(
            videoId: videoId,
            chain: chain ?? ClientFallbackChain.youtube,
            options: .default,
            policy: .playback
        )
        request.options.videoQuality = quality
        request.options.preferVideo = true
        request.options.audioTrack = audioTrack
        // Checks a client's URLs once per 10 minutes; a stream mpv can't open is reported and resolved again
        request.policy.trustRecentlyValidatedClients = true

        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { id in
            try? await PoTokenGenerator.shared.generate(videoId: id, sessionId: nil)
        }
        providers.resolvedFormatHandler = resolvedFormatHandler

        // Audio alone: the best audio format, validated. A video that has
        // none (a live stream not flagged as one) falls back to video.
        if audioOnly {
            var audioRequest = request
            audioRequest.options.preferVideo = false
            if let result = try? await StreamFallback.resolveFirstValid(
                audioRequest, using: client, providers: providers
            ), !result.streamUrl.isEmpty {
                return ResolvedStreamTarget(
                    target: result.streamUrl,
                    isLive: false,
                    hlsBitrate: nil,
                    loudnessDb: result.loudnessDb
                )
            }
        }

        let resolved = try await StreamFallback.resolveVideoStream(
            request,
            using: client,
            providers: providers
        )
        let target: String
        switch resolved.stream {
        case .muxed(let url):
            target = url
        case .split(let videoURL, let audioURL, let duration):
            target = StreamFallback.combineVideoAndAudio(
                videoURL: videoURL,
                audioURL: audioURL,
                duration: duration
            )
        case .hls(let url):
            target = url
        }
        guard !target.isEmpty else {
            throw YouTubePlayerError.invalidStreamURL
        }
        return ResolvedStreamTarget(
            target: target,
            isLive: resolved.isLive,
            hlsBitrate: resolved.hlsVariantBandwidth,
            loudnessDb: resolved.loudnessDb
        )
    }
}

@MainActor
@Observable
final class YouTubePlayerModel {
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var streamTarget: String?
    /// The stream's loudness, for Steady volume
    private(set) var loudnessDb: Double?

    private let video: YouTubeVideo
    private let chain: [FallbackClient]?

    /// Chain order that resolves a Short in ~1 `/player` call: the mobile,
    /// TVHTML5 and WEB clients return a muxed format directly, while the
    /// direct-URL clients up front usually return nothing playable.
    static let shortsChain: [FallbackClient] = [
        FallbackClient(client: .mobile, skipValidation: false),
        FallbackClient(client: .tvHtml5, skipValidation: false),
        FallbackClient(client: .web, skipValidation: true)
    ] + ClientFallbackChain.youtube

    init(video: YouTubeVideo, chain: [FallbackClient]? = nil) {
        self.video = video
        self.chain = chain
    }

    /// Resolves the stream with the app's shared client, so requests carry
    /// the session's current (rotated) cookies.
    func load(using client: InnerTubeClient, forceRefresh: Bool = false) async {
        guard !isLoading else { return }
        if forceRefresh {
            await StreamCache.shared.remove(videoId: video.videoId)
            streamTarget = nil
        }
        guard streamTarget == nil else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        for attempt in 1...2 {
            do {
                let resolved = try await YouTubeStreamTarget.resolveStream(
                    videoId: video.videoId,
                    using: client,
                    quality: TopiSettings.shared.videoQuality.swiftyTubeQuality,
                    chain: chain
                )
                loudnessDb = resolved.loudnessDb
                streamTarget = resolved.target
                return
            } catch {
                // A swipe-away cancels the task; that's not a playback failure.
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    return
                }
                if attempt == 1 {
                    await StreamCache.shared.remove(videoId: video.videoId)
                    continue
                }
                errorMessage = "This video couldn’t be played right now."
                TopiLog.player.error(
                    "Stream resolution failed after retry: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }

    func retry(using client: InnerTubeClient) async {
        await load(using: client, forceRefresh: true)
    }
}

private enum YouTubePlayerError: LocalizedError {
    case invalidStreamURL

    var errorDescription: String? {
        "The video returned an invalid stream URL."
    }
}
