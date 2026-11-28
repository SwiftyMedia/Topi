import Foundation
import Observation
import OSLog
import SwiftyTube

@MainActor
@Observable
final class YouTubePlayerModel {
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var streamURL: URL?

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
            streamURL = nil
        }
        guard streamURL == nil else { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await client.loadState(from: store)
        for attempt in 1...2 {
            do {
                var request = StreamResolveRequest(
                    videoId: video.videoId,
                    chain: ClientFallbackChain.youtube,
                    options: .default,
                    policy: .playback
                )
                request.options.videoQuality = .p720
                request.options.preferVideo = true
                var providers = StreamResolveProviders.live
                providers.poTokenProvider = { videoId in
                    do {
                        return try await PoTokenGenerator.shared.generate(
                            videoId: videoId,
                            sessionId: nil
                        )
                    } catch {
                        return nil
                    }
                }

                let result = try await StreamFallback.resolveFirstValid(
                    request,
                    using: client,
                    providers: providers
                )
                guard let url = URL(string: result.streamUrl) else {
                    throw YouTubePlayerError.invalidStreamURL
                }
                streamURL = url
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
