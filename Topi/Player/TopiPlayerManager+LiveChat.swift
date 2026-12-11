//
//  TopiPlayerManager+LiveChat.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import SwiftyTube

extension TopiPlayerManager {
    /// Starts or stops following the chat as the video or the expanded
    /// player changes.
    func followLiveChat() {
        let source = isExpanded ? liveChat : nil
        guard source != followedLiveChat else { return }
        followedLiveChat = source
        liveChatTask?.cancel()
        liveChatTask = nil
        guard let source else {
            liveChatModel.reset()
            return
        }
        let client = session?.client ?? InnerTubeClient(config: .youtube)
        liveChatTask = Task { [weak self] in
            guard let model = self?.liveChatModel else { return }
            await model.run(source: source, client: client) { [weak self] in
                self?.playbackPosition
            }
        }
    }
}
