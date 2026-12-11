//
//  ReturnYouTubeDislike.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import Foundation
import OSLog

/// Dislike counts from returnyoutubedislikeapi.com, which estimates them
/// since YouTube stopped showing them. Asking sends the video's id there.
@MainActor
enum ReturnYouTubeDislike {
    private struct Votes: Decodable {
        let dislikes: Int
    }

    private static var cache: [String: Int] = [:]

    static func cachedDislikes(for videoId: String) -> Int? {
        cache[videoId]
    }

    static func dislikes(for videoId: String) async -> Int? {
        if let cached = cache[videoId] { return cached }
        var components = URLComponents(string: "https://returnyoutubedislikeapi.com/votes")
        components?.queryItems = [URLQueryItem(name: "videoId", value: videoId)]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Topi", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let dislikes = try JSONDecoder().decode(Votes.self, from: data).dislikes
            cache[videoId] = dislikes
            return dislikes
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("Dislike count failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return nil
        }
    }

    /// "1.2K", the way YouTube shortens like counts.
    static func format(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}
