//
//  TopiPlayerManager+Shorts.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import SwiftyTube

extension TopiPlayerManager {
    /// While a Shorts pager is on screen the floating player steps aside;
    /// it comes back, paused, once you leave. Asked per tab so a tab switch
    /// settles it in the same frame: SwiftUI tells the old tab it's gone
    /// only after the new one is up.
    func isShowingShorts(in tab: AppTab) -> Bool {
        visibleShortsScreens[tab, default: 0] > 0
    }

    /// Counted rather than flagged: pushing one Shorts pager over another
    /// shows the new one before the old one goes.
    func shortsScreenAppeared(in tab: AppTab) {
        visibleShortsScreens[tab, default: 0] += 1
        pauseForExternalPlayback()
    }

    func shortsScreenDisappeared(in tab: AppTab) {
        visibleShortsScreens[tab] = max(0, visibleShortsScreens[tab, default: 0] - 1)
    }

    /// Pauses the main video (saving where it got to) so another player
    /// can have the sound.
    func pauseForExternalPlayback() {
        if player.state.isPlaying {
            player.pause()
            saveCurrentProgress()
            updateNowPlaying()
        }
    }
}
