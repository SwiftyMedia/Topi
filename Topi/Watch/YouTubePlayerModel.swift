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

enum YouTubeStreamTarget {
    static func resolve(
        videoId: String,
        using client: InnerTubeClient,
        quality: VideoQuality,
        chain: [FallbackClient]? = nil,
        resolvedFormatHandler: (@Sendable (ResolvedFormatInfo) async -> Void)? = nil
    ) async throws -> String {
        var request = StreamResolveRequest(
            videoId: videoId,
            chain: chain ?? ClientFallbackChain.youtube,
            options: .default,
            policy: .playback
        )
        request.options.videoQuality = quality
        request.options.preferVideo = true

        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { id in
            try? await PoTokenGenerator.shared.generate(videoId: id, sessionId: nil)
        }
        providers.resolvedFormatHandler = resolvedFormatHandler

        let videoStream = try await StreamFallback.resolveVideo(
            request,
            using: client,
            providers: providers
        )
        let target: String
        switch videoStream {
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
        return target
    }
}

@MainActor
@Observable
final class YouTubePlayerModel {
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var streamTarget: String?

    private let video: YouTubeVideo
    private let client = InnerTubeClient(config: .youtube)
    private let store = YouTubeAuthStore()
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

    func load(forceRefresh: Bool = false) async {
        guard !isLoading else { return }
        if forceRefresh {
            await StreamCache.shared.remove(videoId: video.videoId)
            streamTarget = nil
        }
        guard streamTarget == nil else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await client.loadState(from: store)
        for attempt in 1...2 {
            do {
                streamTarget = try await YouTubeStreamTarget.resolve(
                    videoId: video.videoId,
                    using: client,
                    quality: TopiSettings.shared.videoQuality.swiftyTubeQuality,
                    chain: chain
                )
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

    func retry() async {
        await load(forceRefresh: true)
    }
}

private enum YouTubePlayerError: LocalizedError {
    case invalidStreamURL

    var errorDescription: String? {
        "The video returned an invalid stream URL."
    }
}
