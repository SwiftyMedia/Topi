import SwiftUI
import SwiftyTube
import UIKit

/// Inline comments preview on the watch screen: total count, the first
/// comment, and a button that opens the full comments sheet.
struct CommentsView: View {
    let video: YouTubeVideo
    let commentsContinuation: String?

    @Environment(YouTubeAccountSession.self) private var session
    @State private var model = CommentsViewModel()
    @State private var showAllComments = false
    @State private var reportingComment: CommentItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let totalCountText = model.totalCountText {
                Text("Comments · \(totalCountText)")
                    .font(.headline)
            } else if model.status == .loading {
                Text("Comments")
                    .font(.headline)
            }

            switch model.status {
            case .idle, .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
            case .disabled:
                EmptyView()
            case .error(let message):
                Text(message)
                    .foregroundStyle(.secondary)
                    .font(.caption)
            case .ready, .loadingMore:
                if let first = model.items.first {
                    CommentRowView(
                        comment: first,
                        replies: model.replies[first.id] ?? [],
                        repliesStatus: model.replyStatus[first.id] ?? .collapsed,
                        canLoadMoreReplies: model.canLoadMoreReplies(for: first.id),
                        onToggleReplies: {
                            Task { await model.toggleReplies(for: first) }
                        },
                        onLoadMoreReplies: {
                            Task { await model.loadMoreReplies(for: first) }
                        },
                        onAuthorTap: { openAuthor($0) },
                        onVote: { target, direction in
                            vote(target, direction)
                        },
                        onDelete: { model.delete($0) },
                        onEdit: { _ in showAllComments = true },
                        onReport: { reportingComment = $0 }
                    )
                }

                if !model.items.isEmpty {
                    Button {
                        showAllComments = true
                    } label: {
                        Text(model.totalCountText.map { "View all \($0) comments" } ?? "View all comments")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .task(id: "\(video.videoId)#\(commentsContinuation ?? "")") {
            model.client = session.client
            await model.load(videoId: video.videoId, initialContinuation: commentsContinuation)
        }
        .sheet(isPresented: $showAllComments) {
            CommentsSheetView(
                videoId: video.videoId,
                commentsContinuation: commentsContinuation
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $reportingComment) { comment in
            ReportCommentSheet(comment: comment, client: session.client)
                .presentationDetents([.medium, .large])
        }
    }

    private func vote(_ comment: CommentItem, _ direction: CommentsViewModel.VoteDirection) {
        guard CommentsViewModel.voteToken(for: comment, direction) != nil else {
            session.requestSignIn()
            return
        }
        Task { await model.vote(comment, direction) }
    }

    private func openAuthor(_ author: CommentAuthor) {
        guard let url = author.channelURL.flatMap(URL.init(string:)) else { return }
        UIApplication.shared.open(url)
    }
}
