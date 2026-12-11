//
//  CommentsService.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import Foundation
import OSLog
import SwiftyTube

enum CommentsError: LocalizedError {
    case disabled
    case empty
    case rejected(String)
    case underlying(Error)

    var errorDescription: String? {
        switch self {
        case .disabled:
            return "Comments are disabled for this video"
        case .empty:
            return "No comments yet"
        case .rejected(let message):
            return message
        case .underlying(let error):
            return error.localizedDescription
        }
    }
}

enum CommentsSource: Equatable {
    /// Under a video, paged with `/next`
    case video
    /// On a post's own page (its `FEpost_detail` params), paged with `/browse`
    case post(params: String)
}

/// Fetches comment threads with the WEB client, from a video's `/next` or a post's page
final class CommentsService {
    let client: InnerTubeClient
    let source: CommentsSource
    /// Gets the reply params of each page's comments, by comment id
    var onReplyParams: (([String: String]) -> Void)?

    init(client: InnerTubeClient, source: CommentsSource = .video) {
        self.client = client
        self.source = source
    }

    /// Loads the first comments page. When the watch response already carried
    /// a comments continuation, it is reused directly; otherwise the initial
    /// token is discovered via `next(videoId:)`.
    func loadInitial(videoId: String, initialContinuation: String? = nil) async throws -> CommentsPage {
        TopiLog.comments.debug("Loading comments videoId=\(videoId)")
        let page: CommentsPage
        if let initialContinuation {
            page = try await fetchPage(continuation: initialContinuation)
        } else {
            let token = try await initialCommentsToken(videoId: videoId)
            page = try await fetchPage(continuation: token)
        }
        // A section with no comments yet still sends its header ("0 Comments")
        // and comment box; only a page with neither means comments are off.
        if page.items.isEmpty, page.nextPageToken == nil,
           page.totalCountText == nil, page.createCommentParams == nil {
            throw CommentsError.disabled
        }
        return page
    }

    func loadPage(continuation: String) async throws -> CommentsPage {
        TopiLog.comments.debug("Loading comments page")
        return try await fetchPage(continuation: continuation)
    }

    func loadReplies(continuation: String) async throws -> CommentRepliesPage {
        TopiLog.comments.debug("Loading comment replies")
        let json = try await fetchContinuationJSON(continuation)
        reportReplyParams(in: json)
        return CommentsParser.parseRepliesPage(json)
    }

    /// `actionResults[0].status == "STATUS_SUCCEEDED"` means the vote/delete
    /// token was accepted; anything else means the UI should roll back.
    func performCommentAction(action: String) async throws -> Bool {
        TopiLog.comments.debug("Performing comment action")
        do {
            let json = try await client.performCommentAction(action: action, client: .web)
            return Self.voteSucceeded(json)
        } catch {
            throw CommentsError.underlying(error)
        }
    }

    /// Posts a top-level comment with the server-issued params from the
    /// comments header. A 200 carrying `showErrorAction` is a real
    /// rejection, surfaced verbatim.
    func postComment(params: String, text: String) async throws {
        let json: [String: Any]
        do {
            json = try await client.createComment(params: params, text: text, client: .web)
        } catch {
            throw CommentsError.underlying(error)
        }
        if let message = Self.postFailureMessage(json) {
            throw CommentsError.rejected(message)
        }
    }

    /// Replies with a comment's `createReplyParams`; returns the new reply if the response has it
    func postReply(params: String, text: String) async throws -> CommentItem? {
        let json: [String: Any]
        do {
            json = try await client.createCommentReply(params: params, text: text, client: .web)
        } catch {
            throw CommentsError.underlying(error)
        }
        if let message = Self.postFailureMessage(json) {
            throw CommentsError.rejected(message)
        }
        return CommentsParser.createdReply(in: json)
    }

    func updateComment(params: String, text: String) async throws {
        let json: [String: Any]
        do {
            json = try await client.updateComment(params: params, text: text, client: .web)
        } catch {
            throw CommentsError.underlying(error)
        }
        if let message = Self.postFailureMessage(json) {
            throw CommentsError.rejected(message)
        }
    }

    // MARK: - Report flow

    /// Opens the comment abuse-report panel: the reason list plus the
    /// flow-state entity every later `/flow` call must echo back. Works
    /// signed-out too — YouTube gates the actual submission server-side.
    func loadReportPanel(params: String) async throws -> CommentsParser.CommentReportPanel {
        let json = try await reportPOST { client in
            try await client.abuseReportPanel(params: params, client: .web)
        }
        guard let panel = CommentsParser.parseReportPanel(json) else {
            throw CommentsError.rejected("Couldn't load report options")
        }
        return panel
    }

    /// Sends one `/flow` advance (reason → details → confirmation) and
    /// classifies the response: new steps, the server's failure toast, or
    /// a no-op 200.
    func advanceReportFlow(
        flowState: [String: Any],
        flowStateEntityKey: String,
        flowId: String,
        targetId: String
    ) async throws -> CommentsParser.CommentReportFlowUpdate {
        let json = try await reportPOST { client in
            try await client.abuseReportFlow(
                flowState: flowState,
                flowStateEntityKey: flowStateEntityKey,
                flowId: flowId,
                targetId: targetId,
                client: .web
            )
        }
        return CommentsParser.parseReportFlowUpdate(json)
    }

    private static func postFailureMessage(_ json: [String: Any]) -> String? {
        if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        guard let actions = json["actions"] as? [[String: Any]],
              let first = actions.first,
              let showError = first["showErrorAction"] as? [String: Any],
              let errorMessage = showError["errorMessage"] as? [String: Any],
              let renderer = errorMessage["messageRenderer"] as? [String: Any],
              let text = renderer["text"] as? [String: Any] else { return nil }
        if let simple = text["simpleText"] as? String { return simple }
        if let runs = text["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    private static func voteSucceeded(_ json: [String: Any]) -> Bool {
        let results = json["actionResults"] as? [[String: Any]]
        return results?.first?["status"] as? String == "STATUS_SUCCEEDED"
    }

    // MARK: - Private

    /// Only a watch page with no comments section means they're turned off.
    /// A failed or cancelled request is passed on as is: reporting it as
    /// "turned off" made a superseded load flash that message.
    private func initialCommentsToken(videoId: String) async throws -> String {
        let json: [String: Any]
        do {
            switch source {
            case .video:
                json = try await client.next(videoId: videoId, client: .web)
            case .post(let params):
                json = try await client.browse(browseId: "FEpost_detail", params: params, client: .web)
            }
        } catch {
            TopiLog.comments.debug("Comments token lookup failed: \(error.localizedDescription)")
            throw error
        }
        guard let token = CommentsParser.findInitialCommentsToken(in: json) else {
            throw CommentsError.disabled
        }
        return token
    }

    private func fetchPage(continuation: String) async throws -> CommentsPage {
        let json = try await fetchContinuationJSON(continuation)
        reportReplyParams(in: json)
        return CommentsParser.parseCommentsPage(json)
    }

    private func reportReplyParams(in json: [String: Any]) {
        guard let onReplyParams else { return }
        let params = CommentsParser.replyParams(in: json)
        if !params.isEmpty { onReplyParams(params) }
    }

    /// A structured server rejection (400 `error.message`) is surfaced
    /// verbatim; everything else is wrapped as underlying.
    private func reportPOST(
        _ call: @escaping (InnerTubeClient) async throws -> [String: Any]
    ) async throws -> [String: Any] {
        do {
            return try await call(client)
        } catch {
            if let message = Self.serverMessage(from: error) {
                throw CommentsError.rejected(message)
            }
            throw CommentsError.underlying(error)
        }
    }

    /// Pulls `error.message` out of a non-2xx InnerTube body.
    private static func serverMessage(from error: Error) -> String? {
        guard case InnerTubeError.httpError(_, let data) = error,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errorObject = json["error"] as? [String: Any],
              let message = errorObject["message"] as? String else { return nil }
        return message
    }

    private func fetchContinuationJSON(_ continuation: String) async throws -> [String: Any] {
        switch source {
        case .video: try await client.next(continuation: continuation, client: .web)
        case .post: try await client.browse(continuation: continuation, client: .web)
        }
    }
}
