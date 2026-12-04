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

/// Runs a video's chat while `run` is active: polls a live stream's chat,
/// or plays back a finished stream's chat replay in step with the video.
/// Keeps the visible messages, the view switch and the send state.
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
    /// Chat replay of a finished stream rather than live chat.
    private(set) var isReplay = false
    var sendError: String?

    /// YouTube's own chat keeps the same number on screen.
    static let maxMessages = 250
    /// YouTube suggests up to 10s between polls; shorter keeps chat lively.
    private static let pollRange: ClosedRange<TimeInterval> = 1.5...5

    private var client: InnerTubeClient?
    private var continuation: String?
    /// Set by `switchView`; the loop picks it up at its next wake.
    private var requestedContinuation: String?

    var title: String {
        isReplay ? "Chat replay" : "Live chat"
    }

    var selectedViewTitle: String? {
        viewOptions.first(where: \.isSelected)?.title
    }

    /// "Top chat replay" → "Top chat": the panel title already says replay.
    var selectedViewShortTitle: String? {
        selectedViewTitle.map { title in
            title.hasSuffix(" replay") ? String(title.dropLast(" replay".count)) : title
        }
    }

    /// Runs until cancelled. Run it from `.task(id:)` so leaving the watch
    /// page stops it. `position` is the playback position in seconds, or nil
    /// while no stream is playing; replays follow it.
    func run(
        source: LiveChatSource,
        client: InnerTubeClient,
        position: () -> TimeInterval?
    ) async {
        reset()
        self.client = client
        isReplay = source.isReplay
        status = .loading
        if source.isReplay {
            await runReplay(start: source.continuation, client: client, position: position)
        } else {
            await runLive(start: source.continuation, client: client)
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
        isReplay = false
        sendError = nil
        continuation = nil
        requestedContinuation = nil
    }

    // MARK: - Live chat

    private func runLive(start: String, client: InnerTubeClient) async {
        continuation = start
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
                if Self.isCancellation(error) { return }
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

    // MARK: - Chat replay

    /// Each replay batch covers a stretch of the video. Messages wait in
    /// `pending` until playback reaches them; when it runs dry the next batch
    /// is fetched. A jump in position the playback rate can't explain is a
    /// seek, which reloads the chat around the new position.
    private func runReplay(start: String, client: InnerTubeClient, position: () -> TimeInterval?) async {
        // Wait for playback so the first batch matches the resume point.
        var now: TimeInterval
        while true {
            if Task.isCancelled { return }
            if let current = position() {
                now = current
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }

        var reloadToken = start
        var request: String? = start
        var nextToken: String?
        var seekToken: String?
        var pending: [LiveChatReplayItem] = []
        var lastPosition = now
        var lastTick = Date()
        var lastFetch = Date.distantPast
        var failures = 0

        while !Task.isCancelled {
            if let requested = requestedContinuation {
                // New view: its own next and seek tokens come with its first batch.
                requestedContinuation = nil
                reloadToken = requested
                request = requested
                nextToken = nil
                seekToken = nil
                messages = []
                pending = []
                status = .loading
            }

            now = position() ?? lastPosition
            let elapsed = Date().timeIntervalSince(lastTick)
            lastTick = Date()
            if now < lastPosition - 1.5 || now - lastPosition > elapsed * 3 + 2 {
                request = seekToken ?? reloadToken
                nextToken = nil
                messages = []
                pending = []
            }
            lastPosition = now

            if request == nil, pending.isEmpty, let nextToken,
               Date().timeIntervalSince(lastFetch) > 1 {
                request = nextToken
            }

            if let token = request {
                lastFetch = Date()
                let page: LiveChatReplayPage
                do {
                    page = try await client.liveChatReplay(continuation: token, playerOffset: now)
                    failures = 0
                } catch {
                    if Self.isCancellation(error) { return }
                    failures += 1
                    TopiLog.player.error("Chat replay fetch failed: \(error.localizedDescription, privacy: .public)")
                    if failures >= 4 {
                        status = .failed("Chat replay couldn’t be loaded.")
                        return
                    }
                    await sleep(seconds: 2 * Double(failures))
                    continue
                }
                if Task.isCancelled { return }
                request = nil
                // The viewer switched views while this batch was loading.
                if requestedContinuation != nil { continue }

                if !page.viewOptions.isEmpty {
                    viewOptions = page.viewOptions
                }
                nextToken = page.continuation
                seekToken = page.seekContinuation ?? seekToken
                pending = (pending + page.items).sorted { $0.offset < $1.offset }
                status = .live
            }

            // Show everything playback has reached; a batch's earlier
            // messages arrive together as history.
            let reached = position() ?? now
            let dueCount = pending.prefix { $0.offset <= reached }.count
            if dueCount > 0 {
                append(applyEdits(pending.prefix(dueCount).map(\.action)))
                pending.removeFirst(dueCount)
            }

            await sleep(seconds: 0.25)
        }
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
            } else if message.kind == .system,
                      messages.contains(where: { $0.kind == .system && $0.plainText == message.plainText }) {
                // Replay batches repeat the welcome notice under new ids.
                continue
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

    private static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
