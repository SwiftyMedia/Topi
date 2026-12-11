//
//  DeArrow.swift
//  Topi
//
//  Created by 686udjie on 09/12/2026.
//

import Foundation
import Observation
import OSLog
import SwiftUI
import SwiftyTube

/// What DeArrow knows about a video
struct DeArrowBranding: Equatable {
    /// Its users' title, ready to show
    var title: String?
    /// The same title with DeArrow's ">" keep-as-is marks, for Title Case
    var markedTitle: String?
    var thumbnail: DeArrowThumbnail
    /// The server's random point, 0–1, clear of sponsor segments
    var randomTime: Double?
    var videoDuration: Double?
}

enum DeArrowThumbnail: Equatable {
    /// No submission won
    case none
    /// Its users voted to keep YouTube's
    case original
    /// The frame at this many seconds
    case frame(Double)
}

/// One hash prefix's answer; rows watch only their own bucket so one arriving doesn't redraw every row
@Observable
private final class Bucket {
    /// nil until fetched
    var brandings: [String: DeArrowBranding]?
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var failedAt: Date?
}

/// Crowdsourced titles and thumbnails from DeArrow; titles send four chars of the id's SHA-256, thumbnails the id
@MainActor
final class DeArrowStore {
    static let shared = DeArrowStore()
    /// A failed bucket waits this long before rows ask again
    private static let retryDelay: TimeInterval = 5 * 60

    private var buckets: [String: Bucket] = [:]
    private var prefixes: [String: String] = [:]
    private var formattedTitles: [String: String] = [:]

    private init() {}

    private var settings: TopiSettings { .shared }

    /// DeArrow's title when on and present, else YouTube's, in Title Case when that's on too
    func title(for video: YouTubeVideo) -> String {
        guard !video.title.isEmpty else { return "Untitled video" }
        guard settings.deArrowOn else { return video.title }
        let branding = branding(for: video.videoId)
        guard settings.deArrowTitleCase else { return branding?.title ?? video.title }
        if let marked = branding?.markedTitle {
            return formatted(marked, isSubmitted: true)
        }
        return formatted(video.title, isSubmitted: false)
    }

    /// The frame DeArrow's users picked, or with random frames on, the extension's random pick if none
    func thumbnailURL(for video: YouTubeVideo) -> URL? {
        guard settings.deArrowOn, settings.deArrowThumbnails,
              let brandings = bucket(for: video.videoId).brandings else { return nil }
        let branding = brandings[video.videoId]
        switch branding?.thumbnail ?? .none {
        case .frame(let time):
            return Self.frameURL(videoId: video.videoId, time: time, isRandom: false)
        case .original:
            return nil
        case .none:
            guard settings.deArrowRandomFrames, !video.isLive,
                  let time = Self.randomFrameTime(videoId: video.videoId, branding: branding, duration: video.durationSeconds)
            else { return nil }
            return Self.frameURL(videoId: video.videoId, time: time, isRandom: true)
        }
    }

    /// Fetches the video's hash bucket once; later calls for any video in it return straight away
    func load(_ videoId: String) async {
        guard settings.deArrowOn, !videoId.isEmpty else { return }
        let prefix = prefix(for: videoId)
        let bucket = bucket(prefix: prefix)
        guard bucket.brandings == nil else { return }
        if let task = bucket.task {
            await task.value
            return
        }
        if let failedAt = bucket.failedAt, Date.now.timeIntervalSince(failedAt) < Self.retryDelay { return }
        let task = Task {
            let brandings = await Self.fetch(prefix: prefix)
            bucket.task = nil
            // A failure is left unset, so an appearance after `retryDelay` tries again
            if let brandings {
                bucket.brandings = brandings
            } else {
                bucket.failedAt = .now
            }
        }
        bucket.task = task
        await task.value
    }

    private func branding(for videoId: String) -> DeArrowBranding? {
        bucket(for: videoId).brandings?[videoId]
    }

    private func bucket(for videoId: String) -> Bucket {
        bucket(prefix: prefix(for: videoId))
    }

    private func bucket(prefix: String) -> Bucket {
        if let bucket = buckets[prefix] { return bucket }
        let bucket = Bucket()
        buckets[prefix] = bucket
        return bucket
    }

    private func prefix(for videoId: String) -> String {
        if let cached = prefixes[videoId] { return cached }
        let prefix = AjayServer.hashPrefix(for: videoId)
        prefixes[videoId] = prefix
        return prefix
    }

    private func formatted(_ title: String, isSubmitted: Bool) -> String {
        let key = (isSubmitted ? "1" : "0") + title
        if let cached = formattedTitles[key] { return cached }
        let result = DeArrowTitleCase.format(title, isSubmitted: isSubmitted)
        formattedTitles[key] = result
        return result
    }

    // MARK: Thumbnails

    /// The thumbnail server only has frames it made earlier, so random times must match the extension's
    nonisolated private static func frameURL(videoId: String, time: Double, isRandom: Bool) -> URL? {
        var components = URLComponents(string: "https://dearrow-thumb.ajay.app/api/v1/getThumbnail")
        components?.queryItems = [
            URLQueryItem(name: "videoID", value: videoId),
            URLQueryItem(name: "time", value: String(time))
        ]
        if isRandom {
            // As the extension marks it, so the server may make it for later
            components?.queryItems?.append(URLQueryItem(name: "officialTime", value: "true"))
        }
        return components?.url
    }

    /// The extension's random point: the server's if any, else seeded by the video id, within the first 90%
    nonisolated static func randomFrameTime(videoId: String, branding: DeArrowBranding?, duration: Int?) -> Double? {
        let length = branding?.videoDuration.flatMap { $0 > 0 ? $0 : nil }
            ?? duration.flatMap { $0 > 0 ? Double($0) : nil }
        guard let length else { return nil }
        var fraction: Double
        if let randomTime = branding?.randomTime {
            fraction = randomTime
        } else {
            fraction = Alea.first(seed: videoId)
            if fraction > 0.9 { fraction -= 0.9 }
        }
        return fraction * length
    }

    // MARK: Network

    private struct Entry: Decodable {
        let titles: [Title]
        let thumbnails: [Thumbnail]
        let randomTime: Double?
        let videoDuration: Double?
    }

    private struct Title: Decodable {
        let title: String
        let original: Bool
        let votes: Int
        let locked: Bool
    }

    private struct Thumbnail: Decodable {
        let timestamp: Double?
        let original: Bool
        let votes: Int
        let locked: Bool
    }

    /// nil when the request failed
    nonisolated private static func fetch(prefix: String) async -> [String: DeArrowBranding]? {
        guard let url = URL(string: "https://sponsor.ajay.app/api/branding/\(prefix)") else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(for: AjayServer.request(url))
            let status = (response as? HTTPURLResponse)?.statusCode
            // 404: nothing submitted for any video under this prefix
            if status == 404 { return [:] }
            guard status == 200 else { return nil }
            let entries = try JSONDecoder().decode([String: Entry].self, from: data)
            return entries.mapValues(branding(from:))
        } catch {
            if !(error is CancellationError) {
                TopiLog.player.error("DeArrow failed: \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }

    /// The top submission that's locked or not voted down, as the extension picks; "original" keeps YouTube's
    nonisolated private static func branding(from entry: Entry) -> DeArrowBranding {
        let marked = entry.titles.first { $0.locked || $0.votes >= 0 }
            .flatMap { $0.original ? nil : $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        let thumbnail: DeArrowThumbnail
        if let winner = entry.thumbnails.first(where: { $0.locked || $0.votes >= 0 }) {
            thumbnail = winner.original ? .original : winner.timestamp.map { .frame($0) } ?? .none
        } else {
            thumbnail = .none
        }
        return DeArrowBranding(
            title: marked.map(DeArrowTitleCase.removeMarks),
            markedTitle: marked,
            thumbnail: thumbnail,
            randomTime: entry.randomTime,
            videoDuration: entry.videoDuration
        )
    }
}

/// Johannes Baagøe's Alea generator (MIT) as in the seedrandom package; DeArrow seeds it with the video id
private enum Alea {
    /// The first number a generator seeded with `seed` gives, in 0..<1
    nonisolated static func first(seed: String) -> Double {
        var n: Double = 0xefc8249d
        // JavaScript's `x >>> 0`
        func uint32(_ value: Double) -> Double {
            Double(UInt32(truncatingIfNeeded: Int64(value)))
        }
        func mash(_ data: String) -> Double {
            for unit in data.utf16 {
                n += Double(unit)
                var h = 0.02519603282416938 * n
                n = uint32(h)
                h -= n
                h *= n
                n = uint32(h)
                h -= n
                n += h * 4_294_967_296
            }
            return uint32(n) * 2.3283064365386963e-10
        }
        // Seeding runs mash in this order; only the first state feeds the first number
        var s0 = mash(" ")
        _ = mash(" ")
        _ = mash(" ")
        s0 -= mash(seed)
        if s0 < 0 { s0 += 1 }
        let t = 2_091_639 * s0 + 2.3283064365386963e-10
        return t - t.rounded(.towardZero)
    }
}

// MARK: - Views

/// A video's title, DeArrow's when on; font and line limits come from the caller
struct VideoTitleText: View {
    let video: YouTubeVideo

    var body: some View {
        Text(DeArrowStore.shared.title(for: video))
            .task(id: TaskKey(videoId: video.videoId, isOn: TopiSettings.shared.deArrowOn)) {
                await DeArrowStore.shared.load(video.videoId)
            }
    }
}

/// A video's thumbnail with DeArrow's frame faded in once loaded; YouTube's stays if none or it fails
struct VideoThumbnailImage: View {
    let video: YouTubeVideo

    var body: some View {
        YouTubeVideoThumbnail(url: video.thumbnailURL.flatMap(URL.init(string:)), placeholder: "play.rectangle")
            .overlay {
                if let url = DeArrowStore.shared.thumbnailURL(for: video) {
                    CachedImage(url: url) { Color.clear }
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
            .task(id: TaskKey(videoId: video.videoId, isOn: TopiSettings.shared.deArrowOn)) {
                await DeArrowStore.shared.load(video.videoId)
            }
    }
}

private struct TaskKey: Equatable {
    let videoId: String
    let isOn: Bool
}
