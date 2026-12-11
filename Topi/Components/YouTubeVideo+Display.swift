//
//  YouTubeVideo+Display.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import SwiftyTube

extension YouTubeVideo {
    /// LIVE, or the length as "12:34"; nil when neither is known.
    var badgeText: String? {
        if isLive { return "LIVE" }
        guard let seconds = durationSeconds, seconds > 0 else { return nil }
        return DurationFormat.playbackTime(TimeInterval(seconds))
    }

    /// "Channel · 1.2M views · 3 days ago", skipping what's missing.
    func metaLine(includingChannel: Bool = true) -> String? {
        let parts = [
            includingChannel ? channelTitle : nil,
            shortViewCountText ?? viewCountText,
            publishedTimeText
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
