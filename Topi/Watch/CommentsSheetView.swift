//
//  CommentsSheetView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import os
import SwiftUI
import SwiftyTube

/// The full comments panel, laid out like YouTube's; under the video, beside it in fullscreen, a sheet in Shorts
struct CommentsSheetView: View {
    let videoId: String
    let commentsContinuation: String?
    let placement: WatchPanelPlacement
    /// Closes the panel; a sheet dismisses itself when nil
    var onClose: (() -> Void)?
    /// Under "Comments are turned off", e.g. why a live stream has no chat
    var disabledMessage: String?
    /// Inline only: what scrolls above the comments, like the video's details
    var pageTop: AnyView?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router

    @State private var model: CommentsViewModel
    @State private var path: [CommentThreadRoute] = []
    @State private var isPosting = false
    @State private var postError: String?
    @State private var commentText = ""
    @State private var editingComment: CommentItem?
    /// The reply being answered on the thread page; nil answers the thread's comment
    @State private var replyingTo: CommentItem?
    /// The "@handle " put in the field for a reply to a reply
    @State private var replyPrefill = ""
    @State private var reportingComment: CommentItem?
    @State private var handleLookup: Task<Void, Never>?
    @FocusState private var composerFocused: Bool
    /// How far the panel under the video is being dragged down to close
    @State private var closeDragOffset: CGFloat = 0

    /// Pass the watch page's model to reuse comments it already loaded.
    init(
        videoId: String,
        commentsContinuation: String?,
        model: CommentsViewModel? = nil,
        placement: WatchPanelPlacement = .sheet,
        onClose: (() -> Void)? = nil,
        disabledMessage: String? = nil,
        pageTop: AnyView? = nil
    ) {
        self.videoId = videoId
        self.commentsContinuation = commentsContinuation
        self.placement = placement
        self.onClose = onClose
        self.disabledMessage = disabledMessage
        self.pageTop = pageTop
        _model = State(initialValue: model ?? CommentsViewModel())
    }

    private var isInPlace: Bool { placement != .sheet }

    private func close() {
        if placement == .inline {
            // Inline stays open: back to the list instead
            path.removeAll()
        } else if let onClose {
            onClose()
        } else {
            dismiss()
        }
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
                        placement: placement,
                        dragOffset: $closeDragOffset,
                        onClose: close
                    )
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composerBar
        }
        .onChange(of: path) {
            // Leaving a thread drops its reply target
            guard threadId == nil else { return }
            clearReplyTarget()
        }
        .onChange(of: videoId) {
            // A thread of the last video means nothing on the next
            path.removeAll()
        }
        .watchPanelSurface(placement, dragOffset: closeDragOffset)
        .environment(\.openURL, OpenURLAction { url in
            handleLink(url)
        })
        .presentationDragIndicator(.visible)
        .onDisappear { handleLookup?.cancel() }
        .sheet(item: $reportingComment) { comment in
            ReportCommentSheet(comment: comment, client: session.client)
                .presentationDetents([.medium, .large])
        }
        .task(id: "\(videoId)#\(session.isSignedIn)") {
            model.client = session.client
            await model.loadIfNeeded(videoId: videoId, initialContinuation: commentsContinuation, signedIn: session.isSignedIn)
        }
    }

    @ViewBuilder
    private var commentsPage: some View {
        if placement == .inline {
            inlinePage
        } else {
            VStack(spacing: 0) {
                header
                content
            }
        }
    }

    /// One scroll from the page's top through every comment, paging in more at the end
    private var inlinePage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let pageTop {
                    pageTop
                }
                header
                if showsRows {
                    commentRows
                } else {
                    content
                        .frame(minHeight: 240)
                }
            }
            .padding(.bottom, 4)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Header

    private var header: some View {
        WatchPanelHeader(
            title: "Comments",
            subtitle: model.totalCountText,
            placement: placement,
            dragOffset: $closeDragOffset,
            onClose: close
        ) {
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
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.status {
        case .idle, .loading:
            TopiLoadingView()
        case .disabled:
            TopiMessageView(title: "Comments are turned off", systemImage: "text.bubble", message: disabledMessage)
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
                commentRows
            }
            .padding(.vertical, 4)
            .watchPanelPullToClose(placement, dragOffset: $closeDragOffset, onClose: close)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Rows show once a page is in, and stay while the next loads
    private var showsRows: Bool {
        (model.status == .ready || model.status == .loadingMore) && !model.items.isEmpty
    }

    /// Each comment, then the next page's spinner or a retry
    @ViewBuilder
    private var commentRows: some View {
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

    private var rowActions: CommentRowActions {
        CommentRowActions(
            onAuthorTap: { openAuthor($0) },
            onVote: { vote($0, $1) },
            onEdit: { beginEditing($0) },
            onDelete: { model.delete($0) },
            onReport: { reportingComment = $0 },
            onReply: { beginReply(to: $0) },
            canReply: { model.canReply(to: $0) }
        )
    }

    private var threadId: String? { path.last?.commentId }

    private var threadComment: CommentItem? {
        threadId.flatMap { id in model.items.first { $0.id == id } }
    }

    private var isReplying: Bool { threadId != nil && editingComment == nil }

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
                PanelSignInBar(title: threadId == nil ? "Sign in to comment" : "Sign in to reply") {
                    session.requestSignIn()
                }
            }
            if let postError {
                Text(postError)
                    .font(.system(size: 12))
                    .foregroundStyle(TopiTheme.accent)
                    .padding(.horizontal, TopiTheme.pagePadding)
                    .padding(.bottom, 8)
            }
        }
        .watchPanelBar(placement)
    }

    private var commentField: some View {
        PanelComposerField(
            placeholder: composerPlaceholder,
            text: $commentText,
            isSending: isPosting,
            sendLabel: editingComment != nil ? "Save comment" : (isReplying ? "Post reply" : "Post comment"),
            sendSymbol: editingComment == nil ? "arrow.up.circle.fill" : "checkmark.circle.fill",
            focus: $composerFocused,
            onAvatarTap: openOwnProfile,
            onSend: submitComment
        ) {
            if editingComment != nil {
                cancelButton("Cancel editing", action: cancelEditing)
            } else if isReplying, replyingTo != nil {
                cancelButton("Cancel reply", action: clearReplyTarget)
            }
        }
    }

    private func cancelButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(TopiTheme.textSecondary)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 5)
        .accessibilityLabel(label)
    }

    private var composerPlaceholder: String {
        if editingComment != nil { return "Edit your comment" }
        guard isReplying else { return "Add a comment…" }
        if let replyingTo { return "Reply to \(replyingTo.author.name)" }
        return "Add a reply…"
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
        let thread = isReplying ? threadComment : nil
        // On a thread page only ever reply; never let a reply go out as a top-level comment
        if isReplying, thread == nil {
            postError = "This comment is gone"
            return
        }
        let replyTarget = replyingTo ?? thread
        isPosting = true
        postError = nil
        Task {
            do {
                if let target {
                    try await model.edit(target, text: text)
                } else if let thread, let replyTarget {
                    try await model.postReply(to: replyTarget, in: thread, text: text)
                } else {
                    try await model.postComment(text)
                }
                isPosting = false
                commentText = ""
                editingComment = nil
                replyingTo = nil
                replyPrefill = ""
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

    /// In the list a reply opens the thread; inside it, replying to a reply starts with their @handle
    private func beginReply(to comment: CommentItem) {
        guard session.isSignedIn else {
            session.requestSignIn()
            return
        }
        if editingComment != nil { cancelEditing() }
        clearReplyTarget()
        postError = nil
        if threadId == nil {
            path.append(CommentThreadRoute(commentId: comment.id))
        } else if comment.id != threadId {
            replyingTo = comment
            let handle = comment.author.name
            if handle.hasPrefix("@"), !handle.contains(" "), !commentText.hasPrefix(handle) {
                replyPrefill = handle + " "
                commentText = replyPrefill + commentText
            }
        }
        composerFocused = true
    }

    private func clearReplyTarget() {
        if !replyPrefill.isEmpty, commentText.hasPrefix(replyPrefill) {
            commentText.removeFirst(replyPrefill.count)
        }
        replyingTo = nil
        replyPrefill = ""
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

    /// Timestamps seek the playing video; YouTube links open in Topi, anything else in the browser
    private func handleLink(_ url: URL) -> OpenURLAction.Result {
        let currentVideoId = playerManager.currentVideo?.videoId ?? videoId
        switch DescriptionLinks.action(for: url, currentVideoId: currentVideoId) {
        case .seek(let seconds):
            TopiHaptics.selection()
            playerManager.seek(to: Double(seconds))
        case .playVideo(let videoId, let startSeconds):
            if !isInPlace {
                close()
            }
            playerManager.playNow(YouTubeVideo(videoId: videoId, title: ""), startAt: startSeconds.map(Double.init))
        case .openChannel(let channelId):
            showChannel(channelId)
        case .openURL(let url) where DescriptionLinks.isChannelHandle(url):
            openChannel(at: url)
        case .openHashtag(let tag, let params):
            close()
            playerManager.isFullscreen = false
            router.openPage(HashtagRoute(tag: tag, params: params), player: playerManager)
        case .openPlaylist, .openURL, nil:
            return .systemAction
        }
        return .handled
    }

    private func openAuthor(_ author: CommentAuthor) {
        guard let url = author.channelURL.flatMap(URL.init(string:)) else { return }
        openChannel(at: url)
    }

    /// The composer's picture opens your own channel.
    private func openOwnProfile() {
        guard let channelId = session.account?.channelId else { return }
        showChannel(channelId)
    }

    /// Channel links open in Topi, an @handle is looked up first; anything else goes to the browser
    private func openChannel(at url: URL) {
        if case .openChannel(let channelId) = DescriptionLinks.action(for: url, currentVideoId: videoId) {
            showChannel(channelId)
        } else if DescriptionLinks.isChannelHandle(url) {
            // One lookup at a time, dropped if the panel closes first
            guard handleLookup == nil else { return }
            handleLookup = Task {
                defer { handleLookup = nil }
                do {
                    let channelId = try await session.client.resolveChannelId(url.absoluteString, client: .web)
                    guard !Task.isCancelled else { return }
                    if let channelId {
                        showChannel(channelId)
                    } else {
                        openURL(url)
                    }
                } catch {
                    TopiLog.comments.error("Couldn't look up \(url.absoluteString): \(error.localizedDescription)")
                }
            }
        } else {
            openURL(url)
        }
    }

    /// Closes the panel and shows the channel in the tab under the player
    private func showChannel(_ channelId: String) {
        close()
        playerManager.isFullscreen = false
        router.openChannel(ChannelRoute(channelId: channelId), player: playerManager)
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
    let placement: WatchPanelPlacement
    /// The panel's, so pulling down from the top closes the whole panel
    @Binding var dragOffset: CGFloat
    let onClose: () -> Void

    var body: some View {
        Group {
            if let comment = model.items.first(where: { $0.id == commentId }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        CommentRow(comment: comment, startsExpanded: true, actions: actions)
                            .padding(.horizontal, TopiTheme.pagePadding)
                            .padding(.vertical, 14)
                            .background(Color.primary.opacity(0.05))

                        replies(for: comment)
                    }
                    .padding(.bottom, 12)
                    .watchPanelPullToClose(placement, dragOffset: $dragOffset, onClose: onClose)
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
        .navigationTitle("Replies")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if placement != .inline {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark", action: onClose)
                }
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
