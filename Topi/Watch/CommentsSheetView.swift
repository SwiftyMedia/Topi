//
//  CommentsSheetView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// The full comments panel, laid out like YouTube's: "Comments" and the
/// count, Top / Newest chips, the list, and the composer pinned to the
/// bottom. "N replies" opens that thread on its own page in the panel.
struct CommentsSheetView: View {
    let videoId: String
    let commentsContinuation: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(YouTubeAccountSession.self) private var session

    @State private var model: CommentsViewModel
    @State private var path: [CommentThreadRoute] = []
    @State private var isPosting = false
    @State private var postError: String?
    @State private var commentText = ""
    @State private var editingComment: CommentItem?
    @State private var reportingComment: CommentItem?
    @FocusState private var composerFocused: Bool

    /// Pass the watch page's model to reuse comments it already loaded.
    init(videoId: String, commentsContinuation: String?, model: CommentsViewModel? = nil) {
        self.videoId = videoId
        self.commentsContinuation = commentsContinuation
        _model = State(initialValue: model ?? CommentsViewModel())
    }

    var body: some View {
        NavigationStack(path: $path) {
            commentsPage
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: CommentThreadRoute.self) { route in
                    CommentThreadPage(
                        model: model,
                        commentId: route.commentId,
                        actions: rowActions,
                        onClose: { dismiss() }
                    )
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Replies can't be posted from here, but an edit started on the
            // thread page still needs the field.
            if path.isEmpty || editingComment != nil {
                composerBar
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(item: $reportingComment) { comment in
            ReportCommentSheet(comment: comment, client: session.client)
                .presentationDetents([.medium, .large])
        }
        .task(id: videoId) {
            model.client = session.client
            await model.loadIfNeeded(videoId: videoId, initialContinuation: commentsContinuation)
        }
    }

    private var commentsPage: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .background(TopiTheme.raised.ignoresSafeArea())
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Comments")
                        .font(.system(size: 20, weight: .bold))
                    if let count = model.totalCountText, !count.isEmpty {
                        Text(count)
                            .font(.system(size: 15))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                PanelCloseButton { dismiss() }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.top, 22)
            .padding(.bottom, 12)

            HStack(spacing: 8) {
                ForEach(CommentSort.allCases) { sort in
                    Button(sort.title) {
                        TopiHaptics.selection()
                        Task { await model.setSort(sort) }
                    }
                    .buttonStyle(.topiChip(selected: model.sort == sort))
                    .disabled(model.status == .loading || !model.canSwitch(to: sort))
                }
                Spacer()
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.bottom, 12)

            Rectangle()
                .fill(TopiTheme.divider)
                .frame(height: 1)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.status {
        case .idle, .loading:
            TopiLoadingView()
        case .disabled:
            TopiMessageView(title: "Comments are turned off", systemImage: "text.bubble")
        case .error(let message):
            TopiMessageView(
                title: "Couldn’t load comments",
                systemImage: "exclamationmark.bubble",
                message: message,
                actionTitle: "Try Again"
            ) {
                Task {
                    model.client = session.client
                    await model.load(videoId: videoId, initialContinuation: commentsContinuation)
                }
            }
        case .ready, .loadingMore:
            if model.items.isEmpty {
                TopiMessageView(
                    title: "No comments yet",
                    systemImage: "bubble.left",
                    message: session.isSignedIn ? "Start the conversation." : nil
                )
            } else {
                commentsList
            }
        }
    }

    private var commentsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.items) { comment in
                    CommentRow(
                        comment: comment,
                        onOpenReplies: { path.append(CommentThreadRoute(commentId: comment.id)) },
                        actions: rowActions
                    )
                    .padding(.horizontal, TopiTheme.pagePadding)
                    .padding(.vertical, 12)
                    .onAppear {
                        if comment.id == model.items.last?.id {
                            Task { await model.loadMore() }
                        }
                    }
                }

                if model.status == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                } else if model.moreFailed {
                    Button("Couldn’t load more. Tap to retry.") {
                        Task { await model.loadMore() }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var rowActions: CommentRowActions {
        CommentRowActions(
            onAuthorTap: { openAuthor($0) },
            onVote: { vote($0, $1) },
            onEdit: { beginEditing($0) },
            onDelete: { model.delete($0) },
            onReport: { reportingComment = $0 }
        )
    }

    // MARK: - Composer

    private var composerBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(TopiTheme.divider)
                .frame(height: 1)
            if session.isSignedIn, composerFocused {
                emojiRow
            }
            if session.isSignedIn {
                commentField
            } else {
                signInField
            }
            if let postError {
                Text(postError)
                    .font(.system(size: 12))
                    .foregroundStyle(TopiTheme.accent)
                    .padding(.horizontal, TopiTheme.pagePadding)
                    .padding(.bottom, 8)
            }
        }
        .background(TopiTheme.raised.ignoresSafeArea(edges: .bottom))
    }

    private var commentField: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button(action: openOwnProfile) {
                AvatarView(urlString: session.account?.thumbnailUrl, size: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your channel")

            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    editingComment == nil ? "Add a comment…" : "Edit your comment",
                    text: $commentText,
                    axis: .vertical
                )
                .font(.system(size: 15))
                .lineLimit(1...5)
                .focused($composerFocused)
                .submitLabel(.send)
                .disabled(isPosting)
                .onSubmit { submitComment() }
                .padding(.vertical, 7)

                if editingComment != nil {
                    Button(action: cancelEditing) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 5)
                    .accessibilityLabel("Cancel editing")
                }

                if isPosting {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.bottom, 8)
                } else if !trimmedComment.isEmpty {
                    Button(action: submitComment) {
                        Image(systemName: editingComment == nil ? "arrow.up.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(TopiTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 2)
                    .accessibilityLabel(editingComment == nil ? "Post comment" : "Save comment")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 2)
            .background(TopiTheme.chip, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 10)
    }

    /// Signed out: the same bar, which asks you to sign in.
    private var signInField: some View {
        Button {
            session.requestSignIn()
        } label: {
            HStack(spacing: 10) {
                AvatarView(url: nil, size: 32)
                Text("Sign in to comment")
                    .font(.system(size: 15))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .background(TopiTheme.chip, in: Capsule())
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }

    /// Quick reactions above the field while you type, as on YouTube.
    private var emojiRow: some View {
        HStack(spacing: 0) {
            ForEach(Self.quickEmojis, id: \.self) { emoji in
                Button {
                    commentText += emoji
                } label: {
                    Text(emoji)
                        .font(.system(size: 26))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
    }

    private static let quickEmojis = ["❤️", "🙌", "🔥", "👏", "😢", "😍", "😮", "😂"]

    private var trimmedComment: String {
        commentText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Actions

    private func submitComment() {
        let text = trimmedComment
        guard !text.isEmpty, !isPosting else { return }
        let target = editingComment
        isPosting = true
        postError = nil
        Task {
            do {
                if let target {
                    try await model.edit(target, text: text)
                } else {
                    try await model.postComment(text)
                }
                isPosting = false
                commentText = ""
                editingComment = nil
                composerFocused = false
            } catch {
                isPosting = false
                postError = error.localizedDescription
            }
        }
    }

    private func beginEditing(_ comment: CommentItem) {
        guard comment.editParams != nil else { return }
        editingComment = comment
        commentText = CommentsParser.plainText(for: comment.runs)
        postError = nil
        composerFocused = true
    }

    private func cancelEditing() {
        editingComment = nil
        commentText = ""
        postError = nil
        composerFocused = false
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
        openURL(url)
    }

    /// The composer's picture opens your own channel.
    private func openOwnProfile() {
        guard let channelId = session.account?.channelId,
              let url = URL(string: "https://www.youtube.com/channel/\(channelId)") else { return }
        openURL(url)
    }
}

// MARK: - Thread page

struct CommentThreadRoute: Hashable {
    let commentId: String
}

/// One comment and its replies, pushed inside the panel when you tap
/// "N replies"; back returns to the list where you were.
private struct CommentThreadPage: View {
    let model: CommentsViewModel
    let commentId: String
    let actions: CommentRowActions
    let onClose: () -> Void

    var body: some View {
        Group {
            if let comment = model.items.first(where: { $0.id == commentId }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        CommentRow(comment: comment, startsExpanded: true, actions: actions)
                            .padding(.horizontal, TopiTheme.pagePadding)
                            .padding(.vertical, 14)
                            .background(TopiTheme.surface)

                        replies(for: comment)
                    }
                    .padding(.bottom, 12)
                }
                .task(id: commentId) {
                    switch model.replyStatus[comment.id] ?? .collapsed {
                    case .collapsed, .failed:
                        await model.toggleReplies(for: comment)
                    case .loading, .expanded, .loadingMore:
                        break
                    }
                }
            } else {
                TopiMessageView(title: "This comment is gone", systemImage: "bubble.left")
            }
        }
        .background(TopiTheme.raised.ignoresSafeArea())
        .navigationTitle("Replies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Close", systemImage: "xmark", action: onClose)
            }
        }
    }

    @ViewBuilder
    private func replies(for comment: CommentItem) -> some View {
        let status = model.replyStatus[comment.id] ?? .collapsed
        switch status {
        case .collapsed, .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        case .failed:
            Button("Couldn’t load replies. Tap to retry.") {
                Task { await model.toggleReplies(for: comment) }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(TopiTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        case .expanded, .loadingMore:
            let replies = model.replies[comment.id] ?? []
            ForEach(replies) { reply in
                CommentRow(comment: reply, isReply: true, actions: actions)
                    // Indented under the parent's avatar, as on YouTube.
                    .padding(.leading, TopiTheme.pagePadding + 44)
                    .padding(.trailing, TopiTheme.pagePadding)
                    .padding(.vertical, 10)
                    .onAppear {
                        if reply.id == replies.last?.id, model.canLoadMoreReplies(for: comment.id) {
                            Task { await model.loadMoreReplies(for: comment) }
                        }
                    }
            }
            if status == .loadingMore {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
        }
    }
}

/// The round × at the end of a panel header.
private struct PanelCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.primary)
                .frame(width: 30, height: 30)
                .background(TopiTheme.chip, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}
