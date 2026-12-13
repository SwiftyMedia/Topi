//
//  DownloadJob.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import SwiftyTube
import UIKit

/// Bytes fetched so far, read by the Downloads list a few times a second
nonisolated final class DownloadMeter: @unchecked Sendable {
    private let lock = NSLock()
    private var parts: [String: (done: Int64, total: Int64)] = [:]
    private var merging: Double?
    /// The audio's size can change once its AAC copy is found: the bar never goes back
    private var highest: Double = 0

    func set(_ part: String, done: Int64, total: Int64) {
        lock.withLock { parts[part] = (done, total) }
    }

    func setMerging(_ fraction: Double) {
        lock.withLock { merging = fraction }
    }

    /// Fetching fills the first 95%, merging the rest
    var fraction: Double {
        lock.withLock {
            let total = parts.values.reduce(Int64(0)) { $0 + $1.total }
            let done = parts.values.reduce(Int64(0)) { $0 + min($1.done, $1.total) }
            let now = merging.map { 0.95 + 0.05 * $0 } ?? (total > 0 ? 0.95 * Double(done) / Double(total) : 0)
            highest = max(highest, now)
            return highest
        }
    }
}

/// What one download fetches, worked out from its options and the settings when it starts
nonisolated struct DownloadRequest: Sendable {
    let quality: TopiDownloadQuality
    let audioTrack: AudioTrackPreference
    let captions: CaptionRequest?
}

/// One video's download, from its streams to the file in Documents/Downloads; the video fetches once resolved, with the AAC lookup, thumbnail and captions beside it
nonisolated enum DownloadJob {
    enum JobError: LocalizedError {
        case noSpace

        var errorDescription: String? { "There isn’t enough free space on this device." }
    }

    /// Fetches and merges `item`, and returns it saved
    @concurrent
    static func run(_ item: DownloadItem, request: DownloadRequest, client: InnerTubeClient, meter: DownloadMeter) async throws -> DownloadItem {
        let video = item.video
        let folder = TopiDownloadStore.partsDirectory(for: item.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        async let cover = saveCover(for: video, in: folder)
        // An audio file has nowhere to show captions
        async let captions = DownloadCaptions.save(item.id, wanted: request.quality == .audio ? nil : request.captions, using: client, in: folder)
        let files = (video: folder.appendingPathComponent("video.part"), audio: folder.appendingPathComponent("audio.part"))

        var plan = try await DownloadResolver.resolve(item.id, for: request, using: client)
        // Room for the parts and the merged copy, with some to spare
        let needed = [plan.video, plan.audio].compactMap { $0?.streamLength }.reduce(0, +) * 2 + 100_000_000
        let free = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let free, free > 0, free < needed { throw JobError.noSpace }
        // A link that expires part way is resolved again, and the fetch carries on with the pieces it has
        for attempt in 1... {
            do {
                plan = try await fetch(plan, of: item.id, to: files, using: client, meter: meter)
                break
            } catch ChunkedFetcher.FetchError.expired(let status) where attempt < 3 {
                TopiLog.downloads.warning("Link refused (\(status)) for \(item.id, privacy: .public), resolving again")
                await StreamFallback.streamFailed(videoId: item.id, using: client)
                plan = try await DownloadResolver.resolve(item.id, for: request, using: client)
            }
        }

        let isAudio = plan.video == nil
        let merged = folder.appendingPathComponent(isAudio ? "merged.m4a" : "merged.mp4")
        var parts = DownloadMuxer.Parts(
            video: isAudio ? nil : files.video,
            audio: plan.audio == nil ? nil : files.audio,
            audioIsAAC: plan.audioIsAAC,
            cover: await cover,
            captions: await captions,
            duration: plan.duration ?? video.durationSeconds.map(Double.init)
        )
        do {
            try await DownloadMuxer.mux(parts, of: video, to: merged) { meter.setMerging($0) }
        } catch where parts.captions != nil && !(error is CancellationError) {
            // Captions FFmpeg can't read don't cost the video
            TopiLog.downloads.error("Merging with captions failed for \(item.id, privacy: .public), saving without them")
            parts.captions = nil
            try await DownloadMuxer.mux(parts, of: video, to: merged) { meter.setMerging($0) }
        }
        meter.setMerging(1)

        let destination = TopiDownloadStore.fileURL(for: video, isAudio: isAudio)
        try TopiDownloadStore.move(merged, over: destination)
        if let cover = parts.cover { try? TopiDownloadStore.move(cover, over: TopiDownloadStore.thumbnailURL(for: item.id)) }
        var saved = item
        saved.captions = parts.captions.flatMap { keepCaptions($0, for: item.id) }
        try? FileManager.default.removeItem(at: folder)

        let height = isAudio ? nil : await DownloadMuxer.videoHeight(of: destination)
        saved.fileName = destination.lastPathComponent
        saved.bytes = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        saved.qualityLabel = height.map { "\($0)p" } ?? "Audio"
        saved.loudnessDb = plan.loudnessDb
        saved.audioLanguage = plan.dubLanguage
        saved.finishedAt = .now
        return saved
    }

    /// The captions beside the downloads, for Topi to show without a connection
    private static func keepCaptions(_ fetched: DownloadCaptions.Fetched, for videoId: String) -> SavedCaptions? {
        let kept = TopiDownloadStore.captionsURL(for: videoId)
        guard (try? TopiDownloadStore.move(fetched.file, over: kept)) != nil else { return nil }
        return SavedCaptions(
            languageCode: fetched.track.languageCode ?? "",
            name: fetched.track.name,
            isAutoGenerated: fetched.track.isAutoGenerated,
            fileName: kept.lastPathComponent
        )
    }

    /// Both parts at once; opus audio waits only for its AAC copy's lookup, while the video is already coming in
    private static func fetch(
        _ plan: DownloadPlan,
        of videoId: String,
        to files: (video: URL, audio: URL),
        using client: InnerTubeClient,
        meter: DownloadMeter
    ) async throws -> DownloadPlan {
        var plan = plan
        if let estimate = plan.audio?.streamLength { meter.set("audio", done: 0, total: estimate) }
        // Connections per part: two fill most lines (8 MB/s here either way); more help on fast Wi‑Fi
        let videoURL = plan.video
        async let videoFetch: Void = fetchPart(videoURL, to: files.video, name: "video", connections: 3, meter: meter)
        // Only the same language: an AAC copy of the original doesn't replace a dub
        if plan.video != nil, plan.audio != nil, !plan.audioIsAAC,
           let aac = try? await DownloadResolver.audio(videoId, track: plan.audioTrack, using: client),
           aac.audioIsAAC, aac.dubLanguage == plan.dubLanguage, let url = aac.audio {
            plan.audio = url
            plan.audioIsAAC = true
        }
        try await fetchPart(plan.audio, to: files.audio, name: "audio", connections: 2, meter: meter)
        try await videoFetch
        return plan
    }

    private static func fetchPart(_ url: URL?, to file: URL, name: String, connections: Int, meter: DownloadMeter) async throws {
        guard let url else { return }
        try await ChunkedFetcher.fetch(url, to: file, connections: connections) { meter.set(name, done: $0, total: $1) }
    }

    /// The thumbnail as a JPEG, for the Downloads list offline and as an audio file's artwork
    private static func saveCover(for video: YouTubeVideo, in folder: URL) async -> URL? {
        let candidates = ["maxresdefault", "hqdefault"].map { "https://i.ytimg.com/vi/\(video.videoId)/\($0).jpg" }
            + [video.thumbnailURL].compactMap { $0 }
        let file = folder.appendingPathComponent("cover.jpg")
        for candidate in candidates {
            guard let url = URL(string: candidate),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85),
                  (try? jpeg.write(to: file)) != nil else { continue }
            return file
        }
        return nil
    }
}
