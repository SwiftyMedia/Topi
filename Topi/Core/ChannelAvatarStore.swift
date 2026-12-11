//
//  ChannelAvatarStore.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// Channel pictures for rows that come without one. Watch later and liked
/// videos use YouTube's older playlist rows, which name the channel but
/// leave out its picture. Rows ask for the channels they show; each channel
/// is looked up once (a few at a time) and remembered while the app runs.
@MainActor
@Observable
final class ChannelAvatarStore {
    static let shared = ChannelAvatarStore()

    private(set) var avatars: [String: String] = [:]

    @ObservationIgnored private var requested: Set<String> = []
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var workers = 0
    private let maxWorkers = 4

    func avatarURL(for channelId: String?) -> String? {
        guard let channelId else { return nil }
        return avatars[channelId]
    }

    /// Finds the channel's picture if it isn't known yet. Subscribed
    /// channels already have one saved; others are looked up.
    func request(_ channelId: String, using session: YouTubeAccountSession) {
        guard !channelId.isEmpty, avatars[channelId] == nil, !requested.contains(channelId) else { return }
        requested.insert(channelId)
        if let saved = session.channelSubscriptions[channelId]?.thumbnailURL, !saved.isEmpty {
            avatars[channelId] = saved
            return
        }
        queue.append(channelId)
        while workers < maxWorkers, !queue.isEmpty {
            workers += 1
            Task { await work(using: session) }
        }
    }

    private func work(using session: YouTubeAccountSession) async {
        defer { workers -= 1 }
        // Newest first: the rows on screen asked last.
        while let channelId = queue.popLast() {
            do {
                let json = try await session.client.browse(browseId: channelId, client: .web)
                if let url = YouTubeChannelParser.channelPage(in: json).channel?.thumbnailURL, !url.isEmpty {
                    avatars[channelId] = url
                }
            } catch {
                // Try again the next time a row asks.
                requested.remove(channelId)
                TopiLog.library.error("Channel picture lookup failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
