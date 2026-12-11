//
//  CommentRows.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI
import SwiftyTube

/// What a comment row can ask the panel to do.
struct CommentRowActions {
    var onAuthorTap: (CommentAuthor) -> Void
    var onVote: (CommentItem, CommentsViewModel.VoteDirection) -> Void
    var onEdit: (CommentItem) -> Void
    var onDelete: (CommentItem) -> Void
    var onReport: (CommentItem) -> Void
    /// Starts a reply; the bubble only replies when `canReply` says so
    var onReply: ((CommentItem) -> Void)?
    var canReply: (CommentItem) -> Bool = { _ in false }
}

/// One comment as YouTube lays it out: avatar, "@handle · 2d ago", the
/// text, like / dislike / replies, and an overflow menu. Top-level
/// comments end with a "N replies" link that opens the thread.
struct CommentRow: View {
    let comment: CommentItem
    var isReply = false
    /// Opens the thread; nil hides the replies link and icon.
    var onOpenReplies: (() -> Void)?
    /// The thread page shows its parent comment in full.
    var startsExpanded = false
    let actions: CommentRowActions

    @State private var expanded = false
    @State private var showDeleteConfirm = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                actions.onAuthorTap(comment.author)
            } label: {
                AvatarView(urlString: comment.author.avatarURL, size: isReply ? 24 : 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(comment.author.name)

            VStack(alignment: .leading, spacing: 4) {
                if comment.isPinned, let pinned = comment.pinnedText, !pinned.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                        Text(pinned)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(TopiTheme.textSecondary)
                }

                byline
                text
                actionRow

                if let onOpenReplies, hasReplies {
                    Button(action: onOpenReplies) {
                        HStack(spacing: 4) {
                            Text(repliesTitle)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TopiTheme.accent)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hasMenu {
                menu
            }
        }
    }

    // MARK: - Parts

    private var byline: some View {
        HStack(spacing: 4) {
            Button {
                actions.onAuthorTap(comment.author)
            } label: {
                Text(comment.author.name)
                    .font(.system(size: 12, weight: comment.author.isCreator ? .semibold : .medium))
                    .foregroundStyle(comment.author.isCreator ? Color.primary : TopiTheme.textSecondary)
                    .lineLimit(1)
                    // YouTube sets the creator's own name in a grey pill.
                    .padding(.horizontal, comment.author.isCreator ? 7 : 0)
                    .padding(.vertical, comment.author.isCreator ? 2 : 0)
                    .background {
                        if comment.author.isCreator {
                            Capsule().fill(TopiTheme.chip)
                        }
                    }
            }
            .buttonStyle(.plain)

            if comment.author.isVerified || comment.author.isArtist {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .accessibilityLabel("Verified")
            }

            if !comment.publishedTime.isEmpty {
                Text("· \(comment.publishedTime)")
                    .font(.system(size: 12))
                    .foregroundStyle(TopiTheme.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !comment.runs.isEmpty {
                // Links and timestamps go to the panel's openURL handler
                Text(DescriptionLinks.attributedString(for: comment.runs))
                    .font(.system(size: isReply ? 14 : 15))
                    .foregroundStyle(Color.primary)
                    .lineLimit(isExpanded ? nil : (isReply ? 4 : 5))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            if let image = comment.image {
                CommentImageView(image: image)
                    .padding(.vertical, 4)
            }

            if !isExpanded, isLong {
                Button("Read more") {
                    withAnimation(.easeOut(duration: 0.2)) { expanded = true }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(TopiTheme.textSecondary)
                .buttonStyle(.plain)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 0) {
            Button {
                TopiHaptics.selection()
                actions.onVote(comment, .like)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: comment.voteState == .liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    if !comment.likeCountText.isEmpty {
                        Text(comment.likeCountText)
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(comment.voteState == .liked ? Color.primary : TopiTheme.textSecondary)
                .frame(minWidth: 32, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(comment.voteState == .liked ? "Remove like" : "Like")
            .padding(.trailing, 14)

            Button {
                TopiHaptics.selection()
                actions.onVote(comment, .dislike)
            } label: {
                Image(systemName: comment.voteState == .disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .foregroundStyle(comment.voteState == .disliked ? Color.primary : TopiTheme.textSecondary)
                    .frame(minWidth: 32, minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(comment.voteState == .disliked ? "Remove dislike" : "Dislike")
            .padding(.trailing, 14)

            if let onReply = actions.onReply, actions.canReply(comment) {
                Button {
                    onReply(comment)
                } label: {
                    Image(systemName: "text.bubble")
                        .foregroundStyle(TopiTheme.textSecondary)
                        .frame(minWidth: 32, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Reply")
            } else if let onOpenReplies, hasReplies {
                Button(action: onOpenReplies) {
                    Image(systemName: "text.bubble")
                        .foregroundStyle(TopiTheme.textSecondary)
                        .frame(minWidth: 32, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Replies")
            }

            if comment.isHearted {
                Image(systemName: "heart.fill")
                    .foregroundStyle(TopiTheme.accent)
                    .padding(.leading, 4)
                    .accessibilityLabel("Hearted by the creator")
            }
        }
        .font(.system(size: 13))
        .buttonStyle(.plain)
    }

    private var menu: some View {
        Menu {
            if comment.editParams != nil {
                Button("Edit", systemImage: "pencil") { actions.onEdit(comment) }
            }
            if comment.deleteAction != nil {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
            if comment.reportParams != nil {
                Button("Report", systemImage: "flag") { actions.onReport(comment) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(TopiTheme.textSecondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Comment options")
        .confirmationDialog(
            isReply ? "Delete reply?" : "Delete comment?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { actions.onDelete(comment) }
        } message: {
            Text("This can't be undone.")
        }
    }

    // MARK: - Derived

    private var bodyText: String {
        CommentsParser.plainText(for: comment.runs)
    }

    private var isExpanded: Bool {
        expanded || startsExpanded
    }

    /// Roughly more than the collapsed line limit can show.
    private var isLong: Bool {
        let text = bodyText
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        return text.count > (isReply ? 160 : 200) || lines > (isReply ? 4 : 5)
    }

    private var hasReplies: Bool {
        comment.replyCount > 0 || comment.replyContinuation != nil
    }

    private var hasMenu: Bool {
        comment.deleteAction != nil || comment.editParams != nil || comment.reportParams != nil
    }

    private var repliesTitle: String {
        let count = comment.replyCountText.trimmingCharacters(in: .whitespaces)
        if count.isEmpty { return "Replies" }
        return count == "1" ? "1 reply" : "\(count) replies"
    }
}

/// A GIF (or picture) under a comment, sized like YouTube's
private struct CommentImageView: View {
    let image: CommentImage

    private static let maxSide: CGFloat = 160

    var body: some View {
        let ratio = max(min(image.aspectRatio ?? 1, 3), 0.33)
        let width = ratio >= 1 ? Self.maxSide : Self.maxSide * ratio
        AnimatedRemoteImage(url: image.url)
            .frame(width: width, height: width / ratio)
            .background(TopiTheme.chip)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel(image.isAnimated ? "GIF" : "Image")
    }
}
