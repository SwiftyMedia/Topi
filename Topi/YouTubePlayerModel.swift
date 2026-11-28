import Foundation
import Observation
import OSLog
import SwiftyTube

enum YouTubeStreamTarget {
    static func resolve(
        videoId: String,
        using client: InnerTubeClient,
        quality: VideoQuality,
        resolvedFormatHandler: (@Sendable (ResolvedFormatInfo) async -> Void)? = nil
    ) async throws -> String {
        var request = StreamResolveRequest(
            videoId: videoId,
            chain: ClientFallbackChain.youtube,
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

    init(video: YouTubeVideo) {
        self.video = video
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
                    quality: TopiSettings.shared.videoQuality.swiftyTubeQuality
                )
                return
            } catch {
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
