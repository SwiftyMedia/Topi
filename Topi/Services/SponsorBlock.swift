//
//  SponsorBlock.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import CryptoKit
import Foundation
import OSLog
import SwiftUI

/// A kind of segment SponsorBlock's community marks in videos.
enum SponsorBlockCategory: String, CaseIterable, Identifiable {
    case sponsor
    case selfPromo = "selfpromo"
    case interaction
    case intro
    case outro
    case preview
    case musicOffTopic = "music_offtopic"
    case filler

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sponsor: return "Sponsor"
        case .selfPromo: return "Self-promotion"
        case .interaction: return "Interaction reminder"
        case .intro: return "Intro"
        case .outro: return "Endcards and credits"
        case .preview: return "Preview and recap"
        case .musicOffTopic: return "Non-music section"
        case .filler: return "Filler tangent"
        }
    }

    var summary: String {
        switch self {
        case .sponsor: return "Paid promotions and referrals."
        case .selfPromo: return "The creator's own merch, donations or other channels."
        case .interaction: return "“Like and subscribe” reminders."
        case .intro: return "Intro animations and pauses with no content."
        case .outro: return "Credits and end screens."
        case .preview: return "Clips of what's coming up, or what happened before."
        case .musicOffTopic: return "Talking in music videos."
        case .filler: return "Tangents and jokes that aren't needed for the main content."
        }
    }

    /// SponsorBlock's own colors, so marks look the same as elsewhere.
    var color: Color {
        switch self {
        case .sponsor: return Color(red: 0, green: 0.83, blue: 0)
        case .selfPromo: return Color(red: 1, green: 1, blue: 0)
        case .interaction: return Color(red: 0.8, green: 0, blue: 1)
        case .intro: return Color(red: 0, green: 1, blue: 1)
        case .outro: return Color(red: 0.01, green: 0.01, blue: 0.93)
        case .preview: return Color(red: 0, green: 0.56, blue: 0.84)
        case .musicOffTopic: return Color(red: 1, green: 0.6, blue: 0)
        case .filler: return Color(red: 0.45, green: 0, blue: 1)
        }
    }

    var defaultAction: SponsorBlockAction {
        switch self {
        case .sponsor: return .skip
        case .selfPromo, .interaction, .intro, .outro, .preview: return .show
        case .musicOffTopic, .filler: return .off
        }
    }
}

/// What happens when playback reaches a segment.
enum SponsorBlockAction: String, CaseIterable, Identifiable {
    /// Jumps past it.
    case skip
    /// Marks it on the seek bar only.
    case show
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .skip: return "Skip"
        case .show: return "Show on seek bar"
        case .off: return "Off"
        }
    }
}

struct SponsorSegment: Identifiable, Equatable {
    let id: String
    let category: SponsorBlockCategory
    let start: Double
    let end: Double
}

/// sponsor.ajay.app, which serves SponsorBlock and DeArrow
enum AjayServer {
    /// The first four characters of the video id's SHA-256 hash, all the server learns about the video
    nonisolated static func hashPrefix(for videoId: String) -> String {
        SHA256.hash(data: Data(videoId.utf8)).prefix(2).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Topi", forHTTPHeaderField: "User-Agent")
        return request
    }
}

/// Looks up a video's segments on sponsor.ajay.app. Only the first four
/// characters of the video id's SHA-256 hash are sent; the server answers
/// for every video sharing them and the right one is picked here.
enum SponsorBlockClient {
    private struct VideoSegments: Decodable {
        let videoID: String
        let segments: [Segment]
    }

    private struct Segment: Decodable {
        let category: String
        let segment: [Double]
        let UUID: String
    }

    static func segments(for videoId: String) async throws -> [SponsorSegment] {
        let prefix = AjayServer.hashPrefix(for: videoId)
        let categories = SponsorBlockCategory.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(prefix)")
        components?.queryItems = [URLQueryItem(name: "categories", value: "[\(categories)]")]
        guard let url = components?.url else { return [] }

        let (data, response) = try await URLSession.shared.data(for: AjayServer.request(url))
        // 404: nothing marked in any video with this prefix.
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }

        let videos = try JSONDecoder().decode([VideoSegments].self, from: data)
        let segments = videos.first { $0.videoID == videoId }?.segments ?? []
        return segments.compactMap { segment in
            guard let category = SponsorBlockCategory(rawValue: segment.category),
                  segment.segment.count == 2,
                  segment.segment[1] > segment.segment[0] else { return nil }
            return SponsorSegment(id: segment.UUID, category: category, start: segment.segment[0], end: segment.segment[1])
        }
        .sorted { $0.start < $1.start }
    }
}
