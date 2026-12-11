//
//  TopiPlayerManager+SponsorBlock.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import OSLog
import SwiftyTube

extension TopiPlayerManager {
    /// Loads the video's segments, then skips the ones set to skip as
    /// playback reaches them, once each.
    func followSponsorSegments(in videoId: String) async {
        do {
            let segments = try await SponsorBlockClient.segments(for: videoId)
            guard !Task.isCancelled, currentVideo?.videoId == videoId else { return }
            sponsorSegments = segments
        } catch {
            if !Task.isCancelled {
                TopiLog.player.debug("SponsorBlock failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            return
        }
        guard !sponsorSegments.isEmpty else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, currentVideo?.videoId == videoId else { return }
            skipSponsorSegmentIfNeeded()
        }
    }

    private func skipSponsorSegmentIfNeeded() {
        guard isPlayingNow, let position = playbackPosition else { return }
        // Loop goes back to the start without an event, so a jump from the end to the start skips them all again
        if isLooping, position < 2,
           furthestPlayedPosition > max(player.durationSeconds - 2, position + 1) {
            skippedSegmentIDs = []
            furthestPlayedPosition = position
        }
        furthestPlayedPosition = max(furthestPlayedPosition, position)
        let settings = TopiSettings.shared
        guard let segment = sponsorSegments.first(where: { segment in
            !skippedSegmentIDs.contains(segment.id)
                && position >= segment.start
                && position < segment.end - 0.5
                && settings.sponsorBlockAction(for: segment.category) == .skip
        }) else { return }
        skippedSegmentIDs.insert(segment.id)
        // A skip to the end wraps straight to the start while looping
        furthestPlayedPosition = max(furthestPlayedPosition, segment.end)
        seek(to: segment.end)
        updateNowPlaying()
        ToastCenter.shared.show("Skipped \(segment.category.title.lowercased())", systemImage: "forward.fill")
    }
}
