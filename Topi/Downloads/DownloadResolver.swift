//
//  DownloadResolver.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import SwiftyTube

/// What one download fetches: a video part and an audio part, or one file that has both
nonisolated struct DownloadPlan: Sendable {
    var video: URL?
    var audio: URL?
    var audioIsAAC: Bool
    var duration: Double?
    var loudnessDb: Double?
    /// The language asked for, kept for the AAC lookup
    var audioTrack: AudioTrackPreference

    /// The dub's language from the audio link's xtags ("acont=dubbed:lang=es"); nil for the original
    var dubLanguage: String? {
        guard let xtags = (audio ?? video)?.queryValue("xtags") else { return nil }
        var tags: [String: String] = [:]
        for pair in xtags.split(separator: ":") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { tags[String(parts[0])] = String(parts[1]) }
        }
        guard let kind = tags["acont"], kind != "original" else { return nil }
        return tags["lang"]
    }
}

/// Finds the streams a download fetches: H.264 video at the chosen height with AAC sound, or the sound alone
nonisolated enum DownloadResolver {
    enum ResolveError: LocalizedError {
        case live
        case noStream

        var errorDescription: String? {
            switch self {
            case .live: return "Live streams can’t be downloaded."
            case .noStream: return "No downloadable version of this video was found."
            }
        }
    }

    /// Trusts a client whose links passed a check in the last 10 minutes, as playback does: the check took 1–2 s a video, and the fetch resolves a failing link again
    static func resolve(_ videoId: String, for download: DownloadRequest, using client: InnerTubeClient) async throws -> DownloadPlan {
        guard let height = download.quality.videoQuality else {
            return try await audio(videoId, track: download.audioTrack, using: client)
        }
        var request = StreamResolveRequest(videoId: videoId, chain: ClientFallbackChain.youtube, policy: .download)
        request.policy.preferAAC = false
        request.policy.trustRecentlyValidatedClients = true
        request.options.videoQuality = height
        request.options.preferVideo = true
        request.options.audioTrack = download.audioTrack

        var resolved = try await StreamFallback.resolveVideoStream(request, using: client, providers: providers)
        if resolved.isLive { throw ResolveError.live }
        if case .hls = resolved.stream {
            // HLS is a playlist of pieces; the clients after VISIONOS and IOS hand out whole files
            request.chain = ClientFallbackChain.youtube.filter { !["VISIONOS", "IOS"].contains($0.client.clientName) }
            resolved = try await StreamFallback.resolveVideoStream(request, using: client, providers: providers)
        }

        switch resolved.stream {
        case .muxed(let string):
            guard let url = URL(string: string) else { throw ResolveError.noStream }
            return DownloadPlan(
                video: url,
                audioIsAAC: true,
                duration: url.queryValue("dur").flatMap(Double.init),
                loudnessDb: resolved.loudnessDb,
                audioTrack: download.audioTrack
            )
        case .split(let videoString, let audioString, let duration):
            guard let video = URL(string: videoString), let audio = URL(string: audioString) else { throw ResolveError.noStream }
            return DownloadPlan(
                video: video,
                audio: audio,
                audioIsAAC: audio.queryValue("mime")?.lowercased().contains("mp4") == true,
                duration: video.queryValue("dur").flatMap(Double.init) ?? duration.map(Double.init),
                loudnessDb: resolved.loudnessDb,
                audioTrack: download.audioTrack
            )
        case .hls:
            throw ResolveError.noStream
        }
    }

    /// The best audio, AAC first (the split resolve picks opus, which most players outside Topi can't open)
    static func audio(_ videoId: String, track: AudioTrackPreference, using client: InnerTubeClient) async throws -> DownloadPlan {
        var options = StreamResolveOptions.default
        options.preferVideo = false
        options.audioTrack = track
        options.downloadQuality = .high
        var request = StreamResolveRequest.download(videoId: videoId, options: options)
        request.policy.trustRecentlyValidatedClients = true
        let result = try await StreamFallback.resolveFirstValid(request, using: client, providers: providers)
        guard let url = URL(string: result.streamUrl) else { throw ResolveError.noStream }
        let mime = result.mimeType.lowercased()
        return DownloadPlan(
            audio: url,
            audioIsAAC: mime.contains("mp4a") || mime.contains("aac"),
            duration: url.queryValue("dur").flatMap(Double.init) ?? result.duration.map(Double.init),
            loudnessDb: result.loudnessDb,
            audioTrack: track
        )
    }

    private static var providers: StreamResolveProviders {
        var providers = StreamResolveProviders.live
        providers.poTokenProvider = { id in
            try? await PoTokenGenerator.shared.generate(videoId: id, sessionId: nil)
        }
        return providers
    }
}
