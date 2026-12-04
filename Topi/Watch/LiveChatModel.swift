//
//  LiveChatModel.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Foundation
import Observation
import OSLog
import SwiftyTube

/// Polls a live stream's chat while `run` is active and keeps the visible
/// message list, the Top chat / Live chat switch and the send state.
@MainActor
@Observable
final class LiveChatModel {
    enum Status: Equatable {
        case idle
        case loading
        case live
        case ended
        case failed(String)
    }

    private(set) var status: Status = .idle
    private(set) var messages: [LiveChatMessage] = []
    private(set) var viewOptions: [LiveChatViewOption] = []
    private(set) var input: LiveChatInput?
    private(set) var restrictionMessage: String?
    private(set) var requiresSignIn = false
    private(set) var isSending = false
    var sendError: String?

    /// YouTube's own chat keeps the same number on screen.
    static let maxMessages = 250
    /// YouTube suggests up to 10s between polls; shorter keeps chat lively.
    private static let pollRange: ClosedRange<TimeInterval> = 1.5...5

    private var client: InnerTubeClient?
    private var continuation: String?
    /// Set by `switchView`; the loop picks it up at its next wake.
    private var requestedContinuation: String?

    var selectedViewTitle: String? {
        viewOptions.first(where: \.isSelected)?.title
    }

    /// Polls until cancelled or the chat ends. Run it from `.task(id:)` so
    /// leaving the watch page stops polling.
    func run(continuation start: String, client: InnerTubeClient) async {
        reset()
        self.client = client
        continuation = start
        status = .loading
        var failures = 0
        var isFirstPage = true

        while !Task.isCancelled {
            if let requested = requestedContinuation {
                requestedContinuation = nil
                continuation = requested
                messages = []
                isFirstPage = true
                status = .loading
            }
            guard let token = continuation else {
                status = .ended
                return
            }

            let page: LiveChatPage
            do {
                page = try await client.liveChat(continuation: token)
                failures = 0
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
                failures += 1
                TopiLog.player.error("Live chat poll failed: \(error.localizedDescription, privacy: .public)")
                if failures >= 4 {
                    status = .failed("Chat couldn’t be loaded.")
                    return
                }
                await sleep(seconds: 2 * Double(failures))
                continue
            }
            if Task.isCancelled { return }

            applyChrome(page)
            continuation = page.continuation
            status = page.continuation == nil ? .ended : .live

            let interval = min(max(page.pollInterval ?? 5, Self.pollRange.lowerBound), Self.pollRange.upperBound)
            let added = applyEdits(page.actions)
            if isFirstPage {
                // History: show it all at once.
                append(added)
                isFirstPage = false
                await sleep(seconds: interval)
            } else {
                await drip(added, over: interval)
            }
        }
    }

    /// Switches between "Top chat" and "Live chat".
    func switchView(to option: LiveChatViewOption) {
        guard !option.isSelected else { return }
        requestedContinuation = option.continuation
        viewOptions = viewOptions.map {
            LiveChatViewOption(title: $0.title, continuation: $0.continuation, isSelected: $0 == option)
        }
    }

    /// Posts a message as the signed-in account.
    func send(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let input, let client, !isSending else { return false }
        isSending = true
        sendError = nil
        defer { isSending = false }
        do {
            if let echoed = try await client.sendLiveChatMessage(text, params: input.sendParams) {
                append([echoed])
            }
            return true
        } catch {
            sendError = "Your message couldn’t be sent."
            TopiLog.player.error("Live chat send failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func reset() {
        status = .idle
        messages = []
        viewOptions = []
        input = nil
        restrictionMessage = nil
        requiresSignIn = false
        sendError = nil
        continuation = nil
        requestedContinuation = nil
    }

    // MARK: - Applying pages

    /// Later polls leave out the header and input panel; keep what we had.
    private func applyChrome(_ page: LiveChatPage) {
        if !page.viewOptions.isEmpty {
            viewOptions = page.viewOptions
        }
        if page.input != nil || page.restrictionMessage != nil {
            input = page.input
            restrictionMessage = page.restrictionMessage
            requiresSignIn = page.requiresSignIn
        }
    }

    /// Applies removals and edits right away; returns new messages.
    private func applyEdits(_ actions: [LiveChatAction]) -> [LiveChatMessage] {
        var added: [LiveChatMessage] = []
        for action in actions {
            switch action {
            case .add(let message):
                added.append(message)
            case .replace(let id, let message):
                if let index = messages.firstIndex(where: { $0.id == id }) {
                    messages[index] = message
                } else {
                    added.append(message)
                }
            case .remove(let id):
                messages.removeAll { $0.id == id }
                added.removeAll { $0.id == id }
            case .markDeleted(let id, let text):
                markDeleted(text) { $0.id == id }
                added.removeAll { $0.id == id }
            case .markAuthorDeleted(let channelId, let text):
                markDeleted(text) { $0.authorChannelId == channelId }
                added.removeAll { $0.authorChannelId == channelId }
            }
        }
        return added
    }

    private func markDeleted(_ text: String?, where matches: (LiveChatMessage) -> Bool) {
        for index in messages.indices where matches(messages[index]) {
            messages[index].deletedText = text ?? "Message deleted"
        }
    }

    /// Adds a poll's messages one by one across the wait, like YouTube does,
    /// instead of dumping a burst every few seconds.
    private func drip(_ batch: [LiveChatMessage], over interval: TimeInterval) async {
        guard !batch.isEmpty else {
            await sleep(seconds: interval)
            return
        }
        let step = interval / Double(batch.count)
        for message in batch {
            if Task.isCancelled || requestedContinuation != nil { return }
            append([message])
            await sleep(seconds: step)
        }
    }

    private func append(_ batch: [LiveChatMessage]) {
        for message in batch {
            if let index = messages.firstIndex(where: { $0.id == message.id }) {
                messages[index] = message
            } else {
                messages.append(message)
            }
        }
        if messages.count > Self.maxMessages {
            messages.removeFirst(messages.count - Self.maxMessages)
        }
    }

    /// Sleeps, waking early when the viewer switches chat views.
    private func sleep(seconds: TimeInterval) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !Task.isCancelled, requestedContinuation == nil {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}
