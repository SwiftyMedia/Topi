//
//  ContentFilter.swift
//  Topi
//
//  Created by 686udjie on 09/12/2026.
//

import Foundation
import Observation
import SwiftUI
import SwiftyTube

/// Channels and words blocked everywhere; kept on device, never sent to YouTube
@MainActor
@Observable
final class ContentFilter {
    static let shared = ContentFilter()

    struct BlockedChannel: Codable, Hashable, Identifiable {
        let id: String
        var name: String
    }

    private enum Keys {
        static let channels = "topi.filter.blockedChannels"
        static let keywords = "topi.filter.blockedKeywords"
    }

    private(set) var channels: [BlockedChannel] {
        didSet {
            blockedIds = Set(channels.map(\.id))
            save(channels, forKey: Keys.channels)
        }
    }

    /// Matched as whole words in titles, ignoring case and accents
    private(set) var keywords: [String] {
        didSet { save(keywords, forKey: Keys.keywords) }
    }

    /// `channels`' ids, for quick lookups
    private var blockedIds: Set<String>

    private init() {
        let defaults = UserDefaults.standard
        let channels = Self.load([BlockedChannel].self, forKey: Keys.channels, from: defaults) ?? []
        self.channels = channels
        keywords = Self.load([String].self, forKey: Keys.keywords, from: defaults) ?? []
        blockedIds = Set(channels.map(\.id))
    }

    var isEmpty: Bool { channels.isEmpty && keywords.isEmpty }

    func isBlocked(channelId: String?) -> Bool {
        guard let channelId, !channelId.isEmpty else { return false }
        return blockedIds.contains(channelId)
    }

    /// Whether the video's channel is blocked or its title has a blocked word
    func hides(_ video: YouTubeVideo) -> Bool {
        isBlocked(channelId: video.channelId) || matchesKeyword(video.title)
    }

    func visible(_ videos: [YouTubeVideo]) -> [YouTubeVideo] {
        isEmpty ? videos : videos.filter { !hides($0) }
    }

    /// Whether a shelf is named after a blocked channel ("Latest Shorts from MrBeast"); Shorts lack channel ids
    func hides(shelfTitle: String?) -> Bool {
        guard let shelfTitle, !channels.isEmpty else { return false }
        return channels.contains { !$0.name.isEmpty && shelfTitle.hasSuffix(" from \($0.name)") }
    }

    // MARK: Editing

    func block(channelId: String, name: String?) {
        guard !channelId.isEmpty, !blockedIds.contains(channelId) else { return }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        channels.insert(BlockedChannel(id: channelId, name: trimmed.isEmpty ? "Unknown channel" : trimmed), at: 0)
    }

    func unblock(channelId: String) {
        channels.removeAll { $0.id == channelId }
    }

    /// Adds a word or phrase; false when it's empty or already there
    @discardableResult
    func addKeyword(_ keyword: String) -> Bool {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !keywords.contains(where: { $0.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame })
        else { return false }
        keywords.insert(trimmed, at: 0)
        return true
    }

    func removeKeyword(_ keyword: String) {
        keywords.removeAll { $0 == keyword }
    }

    // MARK: Matching

    private func matchesKeyword(_ title: String) -> Bool {
        guard !keywords.isEmpty, !title.isEmpty else { return false }
        return keywords.contains { Self.containsWord($0, in: title) }
    }

    /// `word` in `text` with no letter or digit adjacent, so "art" doesn't hide "start"
    private static func containsWord(_ word: String, in text: String) -> Bool {
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
            let startsClean = range.lowerBound == text.startIndex
                || !isWordCharacter(text[text.index(before: range.lowerBound)])
            let endsClean = range.upperBound == text.endIndex
                || !isWordCharacter(text[range.upperBound])
            if startsClean && endsClean { return true }
            guard range.lowerBound < text.endIndex else { break }
            searchRange = text.index(after: range.lowerBound)..<text.endIndex
        }
        return false
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    // MARK: Storage

    private func save(_ value: some Encodable, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, forKey key: String, from defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// A menu item that blocks or unblocks the channel and says so in a toast; nothing without a channel id
struct BlockChannelButton: View {
    let channelId: String?
    let name: String?
    /// Runs just before blocking
    var willBlock: () -> Void = {}

    var body: some View {
        if let channelId, !channelId.isEmpty {
            if ContentFilter.shared.isBlocked(channelId: channelId) {
                Button {
                    ContentFilter.shared.unblock(channelId: channelId)
                    ToastCenter.shared.show("Unblocked \(label)", systemImage: "checkmark.circle")
                } label: {
                    Label("Unblock Channel", systemImage: "checkmark.circle")
                }
            } else {
                Button(role: .destructive) {
                    willBlock()
                    ContentFilter.shared.block(channelId: channelId, name: name)
                    TopiHaptics.impact()
                    ToastCenter.shared.show("Blocked \(label). Unblock in Settings › Feed.", systemImage: "nosign")
                } label: {
                    Label("Block Channel", systemImage: "nosign")
                }
            }
        }
    }

    private var label: String {
        name.flatMap { $0.isEmpty ? nil : $0 } ?? "this channel"
    }
}
