//
//  CommentsSheetView.swift
//  Topi
//
//  Ported from Trop's CommentsSheet — full comments experience: sort bar,
//  threaded replies, optimistic voting, edit/delete/report menus, and a
//  bottom composer with quick emojis.
//

import SwiftUI
import SwiftyTube

struct CommentsSheetView: View {
    let videoId: String
    let commentsContinuation: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(YouTubeAccountSession.self) private var session

    @State private var model = CommentsViewModel()
    @State private var isPosting = false
    @State private var postError: String?
    @State private var commentText = ""
    @State private var editingComment: CommentItem?
    @State private var reportingComment: CommentItem?
    @FocusState private var composerFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                sortBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                content
            }
            .background(Color(.systemBackground))
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    if session.isSignedIn, composerFocused {
                        emojiRow
                    }
                    inputSection
                }
            }
        }
        .sheet(item: $reportingComment) { comment in
            ReportCommentSheet(comment: comment, client: session.client)
                .presentationDetents([.medium, .large])
        }
        .task(id: videoId) {
            model.client = session.client
            await model.load(videoId: videoId, initialContinuation: commentsContinuation)
        }
    }

    private var navigationTitle: String {
        if let count = model.totalCountText, !count.isEmpty {
            return "Comments · \(count)"
        }
        return "Comments"
    }

    // MARK: - Chrome

    private var sortBar: some View {
        HStack(spacing: 8) {
            ForEach(CommentSort.allCases) { sort in
                let selected = model.sort == sort
                Button {
                    Task { await model.setSort(sort) }
                } label: {
                    Text(sort.title)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(selected ? Color.accentColor : Color(.secondarySystemBackground))
                        )
                        .foregroundStyle(selected ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .disabled(model.status == .loading || !model.canSwitch(to: sort))
            }
            Spacer()
        }
    }

    /// Composer pinned to the bottom safe area: avatar + capsule text field
    /// (or a sign-in prompt when logged out), with the post error underneath.
    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.isSignedIn {
                commentInput
            } else {
                signInBar
            }
            if let postError {
                Text(postError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground))
    }

    /// Avatar + capsule text field, matching the inline comment bar —
    /// posting happens from the send button or the return key.
    private var commentInput: some View {
        HStack(spacing: 10) {
            Button {
                openOwnProfile()
            } label: {
                CommentAvatarView(
                    url: session.account?.thumbnailUrl.flatMap(URL.init(string:)),
                    size: 36
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Your profile")

            HStack(spacing: 8) {
                TextField(
                    editingComment == nil ? "Add a comment…" : "Edit comment",
                    text: $commentText,
                    axis: .vertical
                )
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .submitLabel(.send)
                    .disabled(isPosting)
                    .onSubmit { submitComment(commentText) }
                if editingComment != nil {
                    Button(action: cancelEditing) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel")
                }
                if isPosting {
                    ProgressView()
                } else if !trimmedComment.isEmpty {
                    Button {
                        submitComment(commentText)
                    } label: {
                        Image(systemName: editingComment == nil ? "arrow.up.circle.fill" : "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(editingComment == nil ? "Post comment" : "Save comment")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// Logged-out fallback: the same bar, but tapping opens the login sheet.
    private var signInBar: some View {
        Button {
            session.requestSignIn()
        } label: {
            HStack(spacing: 12) {
                CommentAvatarView(url: nil, size: 28)
                Text("Add a comment…")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a comment")
    }

    /// Quick-react row docked to the keyboard while composing; taps append
    /// straight into the comment text.
    private var emojiRow: some View {
        HStack(spacing: 0) {
            ForEach(Self.quickEmojis, id: \.self) { emoji in
                Button {
                    commentText += emoji
                } label: {
                    Text(emoji)
                        .font(.title)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var trimmedComment: String {
        commentText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let quickEmojis = ["❤️", "😂", "🎉", "😢", "😮", "😅", "😌"]

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.status {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .disabled:
            emptyState(
                title: "Comments are disabled for this video",
                systemImage: "bubble.left.and.bubble.right",
                showsRetry: false
            )
        case .error(let message):
            emptyState(
                title: message,
                systemImage: "exclamationmark.triangle",
                showsRetry: true
            )
        case .ready, .loadingMore:
            if model.items.isEmpty {
                emptyState(
                    title: "No comments yet",
                    systemImage: "bubble.left",
                    showsRetry: false
                )
            } else {
                commentsList
            }
        }
    }

    private var commentsList: some View {
        List {
            ForEach(model.items) { comment in
                CommentRowView(
                    comment: comment,
                    replies: model.replies[comment.id] ?? [],
                    repliesStatus: model.replyStatus[comment.id] ?? .collapsed,
                    canLoadMoreReplies: model.canLoadMoreReplies(for: comment.id),
                    onToggleReplies: {
                        Task { await model.toggleReplies(for: comment) }
                    },
                    onLoadMoreReplies: {
                        Task { await model.loadMoreReplies(for: comment) }
                    },
                    onAuthorTap: { openAuthor($0) },
                    onVote: { target, direction in
                        vote(target, direction)
                    },
                    onDelete: { model.delete($0) },
                    onEdit: { beginEditing($0) },
                    onReport: { reportingComment = $0 }
                )
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                .listRowSeparator(.hidden)
                .onAppear {
                    if comment.id == model.items.last?.id {
                        Task { await model.loadMore() }
                    }
                }
            }

            if model.status == .loadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowSeparator(.hidden)
            } else if model.moreFailed {
                Button("Couldn't load more. Tap to retry.") {
                    Task { await model.loadMore() }
                }
                .font(.footnote)
                .foregroundStyle(Color.accentColor)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private func emptyState(title: String, systemImage: String, showsRetry: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if showsRetry {
                Button("Retry") {
                    Task {
                        model.client = session.client
                        await model.load(videoId: videoId, initialContinuation: commentsContinuation)
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func submitComment(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isPosting else { return }
        let target = editingComment
        isPosting = true
        postError = nil
        Task {
            do {
                if let target {
                    try await model.edit(target, text: trimmed)
                } else {
                    try await model.postComment(trimmed)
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

    /// Tapping the composer photo opens the viewer's own channel.
    private func openOwnProfile() {
        guard let channelId = session.account?.channelId else { return }
        openURL(URL(string: "https://www.youtube.com/channel/\(channelId)")!)
    }
}

// MARK: - Shared row

/// AsyncImage-backed circular avatar shared by comment rows and the composer.
struct CommentAvatarView: View {
    let url: URL?
    var size: CGFloat = 36

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
    }
}

/// Apple's horizontal ellipsis, rotated for a vertical overflow affordance.
struct VerticalEllipsis: View {
    var font: Font = .body.weight(.bold)

    var body: some View {
        Image(systemName: "ellipsis")
            .font(font)
            .rotationEffect(.degrees(90))
    }
}

struct CommentRowView: View {
    let comment: CommentItem
    let replies: [CommentItem]
    let repliesStatus: CommentsViewModel.RepliesStatus
    let canLoadMoreReplies: Bool
    let onToggleReplies: () -> Void
    let onLoadMoreReplies: () -> Void
    let onAuthorTap: (CommentAuthor) -> Void
    let onVote: (CommentItem, CommentsViewModel.VoteDirection) -> Void
    let onDelete: (CommentItem) -> Void
    let onEdit: (CommentItem) -> Void
    let onReport: (CommentItem) -> Void

    @State private var expanded = false
    @State private var showDeleteConfirm = false

    private var bodyText: String {
        CommentsParser.plainText(for: comment.runs)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                onAuthorTap(comment.author)
            } label: {
                CommentAvatarView(
                    url: comment.author.avatarURL.flatMap(URL.init(string:)),
                    size: 36
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        onAuthorTap(comment.author)
                    } label: {
                        Text(comment.author.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    if comment.author.isCreator {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if comment.author.isVerified || comment.author.isArtist {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if !comment.publishedTime.isEmpty {
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text(comment.publishedTime)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if comment.isPinned, let pinned = comment.pinnedText, !pinned.isEmpty {
                    Label(pinned, systemImage: "pin.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(bodyText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(expanded ? nil : 4)
                    .fixedSize(horizontal: false, vertical: true)

                if !expanded, bodyText.count > 180 {
                    Button("Read more") { expanded = true }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                }

                HStack(spacing: 16) {
                    Button {
                        onVote(comment, .like)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: comment.voteState == .liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            if !comment.likeCountText.isEmpty {
                                Text(comment.likeCountText)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(comment.voteState == .liked ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(comment.voteState == .liked ? "Unlike" : "Like")

                    Button {
                        onVote(comment, .dislike)
                    } label: {
                        Image(systemName: comment.voteState == .disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .font(.caption)
                            .foregroundStyle(comment.voteState == .disliked ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(comment.voteState == .disliked ? "Remove dislike" : "Dislike")

                    if comment.replyCount > 0 || comment.replyContinuation != nil {
                        Button(action: onToggleReplies) {
                            HStack(spacing: 4) {
                                Image(systemName: "bubble.left")
                                if !comment.replyCountText.isEmpty {
                                    Text(comment.replyCountText)
                                } else {
                                    Text("Replies")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    if comment.isHearted {
                        Image(systemName: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.red.opacity(0.85))
                    }
                }
                .padding(.top, 2)

                repliesSection
            }

            if comment.deleteAction != nil || comment.editParams != nil || comment.reportParams != nil {
                Spacer(minLength: 0)
                commentMenu
            }
        }
    }

    /// Vertical three-dots menu: edit/delete for own comments, Report for
    /// anyone's (only present on signed-in payloads).
    private var commentMenu: some View {
        Menu {
            if comment.editParams != nil {
                Button("Edit comment", systemImage: "pencil") { onEdit(comment) }
            }
            if comment.deleteAction != nil {
                Button("Delete comment", systemImage: "trash", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
            if comment.reportParams != nil {
                Button("Report comment", systemImage: "flag") { onReport(comment) }
            }
        } label: {
            VerticalEllipsis(font: .subheadline.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Comment options")
        .confirmationDialog(
            "Delete comment?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete comment", role: .destructive) { onDelete(comment) }
        } message: {
            Text("This can't be undone.")
        }
    }

    @ViewBuilder
    private var repliesSection: some View {
        switch repliesStatus {
        case .collapsed:
            EmptyView()
        case .loading:
            ProgressView()
                .padding(.top, 8)
        case .expanded, .loadingMore:
            VStack(alignment: .leading, spacing: 14) {
                ForEach(replies) { reply in
                    CommentReplyRow(
                        comment: reply,
                        onAuthorTap: onAuthorTap,
                        onVote: onVote,
                        onDelete: onDelete,
                        onEdit: onEdit,
                        onReport: onReport
                    )
                }
                if repliesStatus == .loadingMore {
                    ProgressView()
                } else if canLoadMoreReplies {
                    Button("Show more replies", action: onLoadMoreReplies)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                }
            }
            .padding(.top, 10)
            .padding(.leading, 4)
        case .failed:
            Button("Couldn't load replies. Tap to retry.", action: onToggleReplies)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .padding(.top, 8)
        }
    }
}

private struct CommentReplyRow: View {
    let comment: CommentItem
    let onAuthorTap: (CommentAuthor) -> Void
    let onVote: (CommentItem, CommentsViewModel.VoteDirection) -> Void
    let onDelete: (CommentItem) -> Void
    let onEdit: (CommentItem) -> Void
    let onReport: (CommentItem) -> Void
    @State private var expanded = false
    @State private var showDeleteConfirm = false

    private var bodyText: String {
        CommentsParser.plainText(for: comment.runs)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                onAuthorTap(comment.author)
            } label: {
                CommentAvatarView(
                    url: comment.author.avatarURL.flatMap(URL.init(string:)),
                    size: 28
                )
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Button {
                        onAuthorTap(comment.author)
                    } label: {
                        Text(comment.author.name)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    if !comment.publishedTime.isEmpty {
                        Text(comment.publishedTime)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(bodyText)
                    .font(.subheadline)
                    .lineLimit(expanded ? nil : 3)
                if !expanded, bodyText.count > 140 {
                    Button("Read more") { expanded = true }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                }
                HStack(spacing: 14) {
                    Button {
                        onVote(comment, .like)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: comment.voteState == .liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            if !comment.likeCountText.isEmpty {
                                Text(comment.likeCountText)
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(comment.voteState == .liked ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(comment.voteState == .liked ? "Unlike" : "Like")

                    Button {
                        onVote(comment, .dislike)
                    } label: {
                        Image(systemName: comment.voteState == .disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .font(.caption2)
                            .foregroundStyle(comment.voteState == .disliked ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(comment.voteState == .disliked ? "Remove dislike" : "Dislike")
                }
            }

            if comment.deleteAction != nil || comment.editParams != nil || comment.reportParams != nil {
                Spacer(minLength: 0)
                replyMenu
            }
        }
    }

    private var replyMenu: some View {
        Menu {
            if comment.editParams != nil {
                Button("Edit comment", systemImage: "pencil") { onEdit(comment) }
            }
            if comment.deleteAction != nil {
                Button("Delete reply", systemImage: "trash", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
            if comment.reportParams != nil {
                Button("Report comment", systemImage: "flag") { onReport(comment) }
            }
        } label: {
            VerticalEllipsis(font: .caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Reply options")
        .confirmationDialog(
            "Delete reply?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete reply", role: .destructive) { onDelete(comment) }
        } message: {
            Text("This can't be undone.")
        }
    }
}
