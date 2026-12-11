//
//  CommentsViewModel.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import Observation
import SwiftyTube

@MainActor
@Observable
final class CommentsViewModel {
    enum Status: Equatable {
        case idle
        case loading
        case ready
        case loadingMore
        case disabled
        case error(String)
    }

    enum RepliesStatus: Equatable {
        case collapsed
        case loading
        case expanded
        case loadingMore
        case failed
    }

    /// Injected by the owning view once the account session is available.
    var client: InnerTubeClient?
    let source: CommentsSource

    init(source: CommentsSource = .video) {
        self.source = source
    }

    private(set) var status: Status = .idle
    private(set) var items: [CommentItem] = []
    private(set) var sort: CommentSort = .top
    private(set) var totalCountText: String?
    private(set) var moreFailed = false
    private(set) var replies: [String: [CommentItem]] = [:]
    private(set) var replyStatus: [String: RepliesStatus] = [:]
    private(set) var createCommentParams: String?
    /// Each comment's `createReplyParams`, by id; signed out there are none
    private(set) var replyParams: [String: String] = [:]

    private var topToken: String?
    private var newestToken: String?
    private var nextPageToken: String?
    private var replyContinuations: [String: String] = [:]
    private var loadedVideoId: String?
    private var loadedInitialContinuation: String?
    private var loadedSignedIn: Bool?
    private var loadTask: Task<Void, Never>?

    private var service: CommentsService? {
        client.map { client in
            let service = CommentsService(client: client, source: source)
            service.onReplyParams = { [weak self] params in
                self?.replyParams.merge(params) { _, new in new }
            }
            return service
        }
    }

    func canSwitch(to sort: CommentSort) -> Bool {
        switch sort {
        case .top: return topToken != nil || self.sort == .top
        case .newest: return newestToken != nil
        }
    }

    func canLoadMoreReplies(for commentId: String) -> Bool {
        replyContinuations[commentId] != nil
    }

    func load(videoId: String, initialContinuation: String? = nil) async {
        loadTask?.cancel()
        let task = Task { await self.performLoad(videoId: videoId, initialContinuation: initialContinuation) }
        loadTask = task
        await task.value
    }

    /// Loads unless already loaded or loading, so the bubble can hand its model to the panel
    func loadIfNeeded(videoId: String, initialContinuation: String? = nil, signedIn: Bool) async {
        // Signed-out comments carry no tokens to comment or reply with, so signing in reloads
        if loadedVideoId == videoId, loadedInitialContinuation == initialContinuation, loadedSignedIn == signedIn {
            switch status {
            case .loading, .ready, .loadingMore, .disabled:
                return
            case .idle, .error:
                break
            }
        }
        loadedSignedIn = signedIn
        await load(videoId: videoId, initialContinuation: initialContinuation)
    }

    func setSort(_ sort: CommentSort) async {
        guard sort != self.sort, let service else { return }
        let token = sort == .top ? topToken : newestToken
        guard let token else { return }

        self.sort = sort
        items = []
        nextPageToken = nil
        moreFailed = false
        replies = [:]
        replyStatus = [:]
        replyContinuations = [:]
        status = .loading

        do {
            let page = try await service.loadPage(continuation: token)
            guard !Task.isCancelled else { return }
            apply(page: page, replacing: true)
            status = .ready
        } catch {
            guard !Task.isCancelled else { return }
            status = .error(error.localizedDescription)
        }
    }

    func loadMore() async {
        guard status == .ready, let token = nextPageToken, let service else { return }
        status = .loadingMore
        moreFailed = false
        do {
            let page = try await service.loadPage(continuation: token)
            guard !Task.isCancelled else { return }
            apply(page: page, replacing: false)
            status = .ready
        } catch {
            guard !Task.isCancelled else { return }
            status = .ready
            moreFailed = true
        }
    }

    func toggleReplies(for comment: CommentItem) async {
        let current = replyStatus[comment.id] ?? .collapsed
        switch current {
        case .expanded, .loadingMore:
            replyStatus[comment.id] = .collapsed
            return
        case .loading:
            return
        case .collapsed, .failed:
            break
        }

        if let existing = replies[comment.id], !existing.isEmpty {
            replyStatus[comment.id] = .expanded
            return
        }

        guard let service else { return }
        guard let token = comment.replyContinuation ?? replyContinuations[comment.id] else {
            // No replies yet: show an empty thread rather than a spinner that never ends
            replies[comment.id] = replies[comment.id] ?? []
            replyStatus[comment.id] = .expanded
            return
        }

        replyStatus[comment.id] = .loading
        do {
            let page = try await service.loadReplies(continuation: token)
            guard !Task.isCancelled else { return }
            replies[comment.id] = page.items
            replyContinuations[comment.id] = page.nextPageToken
            replyStatus[comment.id] = .expanded
        } catch {
            guard !Task.isCancelled else { return }
            replyStatus[comment.id] = .failed
        }
    }

    func loadMoreReplies(for comment: CommentItem) async {
        guard let token = replyContinuations[comment.id], let service else { return }
        replyStatus[comment.id] = .loadingMore
        do {
            let page = try await service.loadReplies(continuation: token)
            guard !Task.isCancelled else { return }
            var merged = replies[comment.id] ?? []
            let known = Set(merged.map(\.id))
            merged.append(contentsOf: page.items.filter { !known.contains($0.id) })
            replies[comment.id] = merged
            replyContinuations[comment.id] = page.nextPageToken
            replyStatus[comment.id] = .expanded
        } catch {
            guard !Task.isCancelled else { return }
            replyStatus[comment.id] = .expanded
        }
    }

    // MARK: - Voting

    enum VoteDirection {
        case like
        case dislike
    }

    static func voteToken(for comment: CommentItem, _ direction: VoteDirection) -> String? {
        switch direction {
        case .like:
            return comment.voteState == .liked ? comment.unlikeAction : comment.likeAction
        case .dislike:
            return comment.voteState == .disliked ? comment.undislikeAction : comment.dislikeAction
        }
    }

    func vote(_ comment: CommentItem, _ direction: VoteDirection) async {
        guard let token = Self.voteToken(for: comment, direction), let service else { return }
        let nextState: CommentVoteState
        switch direction {
        case .like: nextState = comment.voteState == .liked ? .indifferent : .liked
        case .dislike: nextState = comment.voteState == .disliked ? .indifferent : .disliked
        }
        let previousState = comment.voteState
        let delta = (nextState == .liked ? 1 : 0) - (previousState == .liked ? 1 : 0)

        // Optimistic: the action response carries no framework updates.
        applyVote(id: comment.id, to: nextState, delta: delta)
        do {
            let succeeded = try await service.performCommentAction(action: token)
            guard !succeeded else { return }
            applyVote(id: comment.id, to: previousState, delta: -delta)
        } catch {
            applyVote(id: comment.id, to: previousState, delta: -delta)
        }
    }

    private func applyVote(id: String, to state: CommentVoteState, delta: Int) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index] = Self.voted(items[index], to: state, delta: delta)
        }
        for (key, list) in replies {
            guard let index = list.firstIndex(where: { $0.id == id }) else { continue }
            var updated = list
            updated[index] = Self.voted(updated[index], to: state, delta: delta)
            replies[key] = updated
        }
    }

    private static func voted(_ comment: CommentItem, to state: CommentVoteState, delta: Int) -> CommentItem {
        var updated = comment
        updated.voteState = state
        if delta != 0 {
            updated.likeCountText = adjustedLikeCount(comment.likeCountText, delta: delta)
        }
        return updated
    }

    static func adjustedLikeCount(_ text: String, delta: Int) -> String {
        guard let value = compactCountValue(text) else { return text }
        return compactCountText(max(0, value + delta))
    }

    private static func compactCountValue(_ text: String) -> Int? {
        let cleaned = text
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
        guard let last = cleaned.last, "KMB".contains(last) else {
            return Int(cleaned.replacingOccurrences(of: ",", with: ""))
        }
        let number = String(cleaned.dropLast()).replacingOccurrences(of: ",", with: "")
        guard let parsed = Double(number) else { return nil }
        switch last {
        case "K": return Int((parsed * 1_000).rounded())
        case "M": return Int((parsed * 1_000_000).rounded())
        default: return Int((parsed * 1_000_000_000).rounded())
        }
    }

    private static func compactCountText(_ value: Int) -> String {
        switch value {
        case ..<1_000: return String(value)
        case ..<1_000_000: return compactDecimal(Double(value) / 1_000) + "K"
        case ..<1_000_000_000: return compactDecimal(Double(value) / 1_000_000) + "M"
        default: return compactDecimal(Double(value) / 1_000_000_000) + "B"
        }
    }

    private static func compactDecimal(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    // MARK: - Deleting

    /// Removes the comment optimistically and replays its server-issued
    /// delete token; restores the row (and the total count) if YouTube
    /// rejects the action.
    func delete(_ comment: CommentItem) {
        guard let token = comment.deleteAction, let service else { return }
        guard let removal = removeForDelete(id: comment.id) else { return }
        Task {
            do {
                let succeeded = try await service.performCommentAction(action: token)
                guard !succeeded else { return }
                restore(removal)
            } catch {
                restore(removal)
            }
        }
    }

    func edit(_ comment: CommentItem, text: String) async throws {
        guard let params = comment.editParams, let service else {
            throw CommentsError.rejected("This comment can't be edited.")
        }
        try await service.updateComment(params: params, text: text)
        updateEditedComment(id: comment.id, text: text)
    }

    private func updateEditedComment(id: String, text: String) {
        func edited(_ comment: CommentItem) -> CommentItem {
            var updated = comment
            updated.runs = [.text(text)]
            return updated
        }

        if let index = items.firstIndex(where: { $0.id == id }) {
            items[index] = edited(items[index])
        }
        for (key, list) in replies {
            guard let index = list.firstIndex(where: { $0.id == id }) else { continue }
            var updated = list
            updated[index] = edited(updated[index])
            replies[key] = updated
        }
    }

    private struct PendingRemoval {
        let comment: CommentItem
        let index: Int
        let parentKey: String?
        let totalCountText: String?
    }

    private func removeForDelete(id: String) -> PendingRemoval? {
        if let index = items.firstIndex(where: { $0.id == id }) {
            let removed = items.remove(at: index)
            let previousTotal = totalCountText
            if let previousTotal, let value = Self.compactCountValue(previousTotal) {
                totalCountText = Self.formattedTotal(value - 1)
            }
            return PendingRemoval(comment: removed, index: index, parentKey: nil, totalCountText: previousTotal)
        }
        for (key, list) in replies {
            guard let index = list.firstIndex(where: { $0.id == id }) else { continue }
            var updated = list
            let removed = updated.remove(at: index)
            replies[key] = updated
            return PendingRemoval(comment: removed, index: index, parentKey: key, totalCountText: nil)
        }
        return nil
    }

    private func restore(_ removal: PendingRemoval) {
        if let key = removal.parentKey {
            var list = replies[key] ?? []
            guard removal.index <= list.count else { return }
            list.insert(removal.comment, at: removal.index)
            replies[key] = list
        } else {
            guard removal.index <= items.count else { return }
            items.insert(removal.comment, at: removal.index)
        }
        if let count = removal.totalCountText { totalCountText = count }
    }

    /// Comment totals render as grouped digits ("2,661"), not the compact
    /// K-notation used for like counts.
    private static func formattedTotal(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: max(0, value))) ?? String(max(0, value))
    }

    // MARK: - Composer

    /// Posts a top-level comment, then refreshes the list so the new
    /// comment arrives with its real author, tokens, and counts.
    func postComment(_ text: String) async throws {
        guard let params = createCommentParams, let service else {
            throw CommentsError.rejected("Comments haven't loaded yet — try again in a moment")
        }
        try await service.postComment(params: params, text: text)
        await refreshAfterPost()
    }

    func canReply(to comment: CommentItem) -> Bool {
        replyParams[comment.id] != nil
    }

    /// Replies to `target` in `thread`; a reply to a reply stays in it, and the new reply shows first
    func postReply(to target: CommentItem, in thread: CommentItem, text: String) async throws {
        guard let params = replyParams[target.id] ?? replyParams[thread.id], let service else {
            throw CommentsError.rejected("Replies haven't loaded yet — try again in a moment")
        }
        let reply = try await service.postReply(params: params, text: text)
        countReply(in: thread.id)
        if let reply {
            replies[thread.id, default: []].insert(reply, at: 0)
            replyStatus[thread.id] = .expanded
            return
        }
        // Posted, but the response had no reply to show: reload just this thread, keeping the list and sort
        replies[thread.id] = nil
        replyStatus[thread.id] = .collapsed
        await toggleReplies(for: items.first { $0.id == thread.id } ?? thread)
    }

    private func countReply(in threadId: String) {
        guard let index = items.firstIndex(where: { $0.id == threadId }) else { return }
        items[index].replyCount += 1
        let shown = items[index].replyCountText.trimmingCharacters(in: .whitespaces)
        // "1.2K" stays as it is; only exact counts can be bumped
        if let count = Int(shown.isEmpty ? "0" : shown) {
            items[index].replyCountText = String(count + 1)
        }
    }

    private func refreshAfterPost() async {
        guard let videoId = loadedVideoId, let service else { return }
        do {
            let page = try await service.loadInitial(
                videoId: videoId,
                initialContinuation: loadedInitialContinuation
            )
            guard !Task.isCancelled else { return }
            apply(page: page, replacing: true)
        } catch {
            // The comment is posted; a stale list beats an error flash.
        }
    }

    private func performLoad(videoId: String, initialContinuation: String?) async {
        guard let service else { return }
        status = .loading
        items = []
        totalCountText = nil
        topToken = nil
        newestToken = nil
        nextPageToken = nil
        moreFailed = false
        replies = [:]
        replyStatus = [:]
        replyContinuations = [:]
        createCommentParams = nil
        replyParams = [:]
        sort = .top
        loadedVideoId = videoId
        loadedInitialContinuation = initialContinuation

        do {
            let page = try await service.loadInitial(
                videoId: videoId,
                initialContinuation: initialContinuation
            )
            guard !Task.isCancelled, loadedVideoId == videoId else { return }
            apply(page: page, replacing: true)
            status = .ready
        } catch is CancellationError {
            return
        } catch CommentsError.disabled {
            // A newer load (say, once the watch page's token arrives) took
            // over; this one's outcome must not replace its spinner.
            guard !Task.isCancelled, loadedVideoId == videoId else { return }
            status = .disabled
        } catch {
            guard !Task.isCancelled, loadedVideoId == videoId else { return }
            status = .error(error.localizedDescription)
        }
    }

    private func apply(page: CommentsPage, replacing: Bool) {
        if replacing {
            items = page.items
        } else {
            let known = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
        }
        nextPageToken = page.nextPageToken
        if let top = page.sortTokens[.top] { topToken = top }
        if let newest = page.sortTokens[.newest] { newestToken = newest }
        if let count = page.totalCountText { totalCountText = count }
        if let params = page.createCommentParams { createCommentParams = params }

        for item in page.items {
            if let token = item.replyContinuation {
                replyContinuations[item.id] = token
            }
        }
    }
}
