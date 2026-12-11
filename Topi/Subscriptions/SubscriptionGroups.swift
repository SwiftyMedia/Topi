//
//  SubscriptionGroups.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// A named set of subscribed channels, kept on this device, that filters the Subscriptions feed
struct SubscriptionGroup: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var channelIds: [String]
}

/// Your subscription groups, saved on the device; YouTube has none, so nothing reaches your account
@MainActor
@Observable
final class SubscriptionGroups {
    static let shared = SubscriptionGroups()

    private(set) var groups: [SubscriptionGroup]

    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let key = "topi.subscriptionGroups.v1"

    private init() {
        groups = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([SubscriptionGroup].self, from: $0) } ?? []
    }

    func group(id: UUID?) -> SubscriptionGroup? {
        groups.first { $0.id == id }
    }

    @discardableResult
    func add(name: String, channelIds: [String]) -> SubscriptionGroup {
        let group = SubscriptionGroup(id: UUID(), name: name, channelIds: channelIds)
        groups.append(group)
        save()
        return group
    }

    func update(_ group: SubscriptionGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        groups[index] = group
        save()
    }

    func delete(id: UUID) {
        groups.removeAll { $0.id == id }
        save()
    }

    func toggle(channelId: String, in groupId: UUID) {
        guard var group = group(id: groupId) else { return }
        if let index = group.channelIds.firstIndex(of: channelId) {
            group.channelIds.remove(at: index)
        } else {
            group.channelIds.append(channelId)
        }
        update(group)
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(groups) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// Every channel you subscribe to, A–Z, loaded in full once and shared by the list and group editor
@MainActor
@Observable
final class SubscribedChannelsModel {
    static let shared = SubscribedChannelsModel()

    private(set) var channels: [YouTubeChannel] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var didLoad = false

    /// A list longer than this many pages stops there
    private static let pageLimit = 40

    func loadIfNeeded(using session: YouTubeAccountSession) async {
        guard !didLoad else { return }
        await reload(using: session)
    }

    func reload(using session: YouTubeAccountSession) async {
        guard session.isSignedIn else {
            clear()
            return
        }
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        // A list that arrives after a sign-out or switch of account is dropped
        let accountId = session.accountId
        do {
            var json = try await session.client.browse(browseId: YouTubeFeeds.subscribedChannels, client: .web)
            var found = YouTubeFeedParser.channels(in: json)
            var token = YouTubeFeedParser.continuation(in: json)
            var pages = 1
            while let current = token, pages < Self.pageLimit {
                try Task.checkCancellation()
                json = try await session.client.browse(continuation: current, client: .web)
                found += YouTubeFeedParser.channels(in: json)
                let next = YouTubeFeedParser.continuation(in: json)
                token = next != current ? next : nil
                pages += 1
            }
            guard session.accountId == accountId else { return }
            var seen = Set<String>()
            channels = found
                .filter { channel in
                    guard let id = channel.channelId, !id.isEmpty else { return false }
                    return seen.insert(id).inserted
                }
                .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            didLoad = true
            session.markSubscribedChannels(channels)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            guard session.accountId == accountId else { return }
            if channels.isEmpty {
                errorMessage = "Your subscriptions couldn’t be loaded right now."
            }
            TopiLog.subscriptions.error("Subscriptions list failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func clear() {
        channels = []
        didLoad = false
        errorMessage = nil
    }

    /// Channels whose name or handle contains `query`, or all of them when it's blank
    func channels(matching query: String) -> [YouTubeChannel] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return channels }
        return channels.filter {
            $0.title.localizedCaseInsensitiveContains(query) || ($0.handle?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }
}
