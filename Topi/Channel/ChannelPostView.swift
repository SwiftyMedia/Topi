//
//  ChannelPostView.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import Nuke
import NukeUI
import OSLog
import SwiftUI
import SwiftyTube

/// A post on a channel's Posts tab; signed in you can like it, vote in its poll and open its comments
struct ChannelPostView: View {
    let post: YouTubePost
    /// The comments token when the caller already has it, saving a lookup
    var commentsContinuation: String?
    /// Inside a share: a card without its own buttons
    var isEmbedded = false
    /// Gets each vote YouTube accepted, so the owner's copy keeps it when this row is rebuilt
    var onChange: ((YouTubePost) -> Void)?

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    /// The post with your votes since it loaded
    @State private var edited: YouTubePost?
    @State private var isVoting = false
    @State private var showComments = false
    @State private var commentsModel: CommentsViewModel?

    private var shown: YouTubePost { edited ?? post }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .padding(.horizontal, TopiTheme.pagePadding)

            if !post.text.isEmpty {
                ExpandableText(text: post.text, lineLimit: 6)
                    .font(.topiBody)
                    .padding(.horizontal, TopiTheme.pagePadding)
            }

            if let attachment = shown.attachment {
                attachmentView(attachment)
            }

            if !isEmbedded {
                actions
                    .padding(.horizontal, TopiTheme.pagePadding)
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            if !isEmbedded {
                Rectangle()
                    .fill(TopiTheme.divider)
                    .frame(height: 0.5)
            }
        }
        .sheet(isPresented: $showComments) {
            if let commentsModel {
                CommentsSheetView(
                    videoId: post.postId,
                    commentsContinuation: commentsContinuation,
                    model: commentsModel
                )
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            AvatarView(urlString: post.authorAvatarURL, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                if let name = post.authorName {
                    Text(name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                }
                if let time = post.publishedTimeText {
                    Text(time)
                        .font(.topiMeta)
                        .foregroundStyle(TopiTheme.textSecondary)
                }
            }
        }
    }

    @ViewBuilder
    private func attachmentView(_ attachment: YouTubePost.Attachment) -> some View {
        switch attachment {
        case .images(let urls):
            PostImages(urls: urls)
                .padding(.horizontal, TopiTheme.pagePadding)
        case .video(let video):
            VideoRowView(video: video, style: .compact) {
                playerManager.playNow(video)
            }
            .padding(.horizontal, TopiTheme.pagePadding)
        case .playlist(let playlist):
            PlaylistRowView(playlist: playlist, showsChannel: true)
        case .poll(let poll):
            let canVote = poll.choices.contains(where: { $0.selectAction != nil })
            PostPoll(poll: poll, onPick: canVote ? { pick($0) } : nil)
                .padding(.horizontal, TopiTheme.pagePadding)
        case .sharedPost(let original):
            ChannelPostView(post: original, isEmbedded: true)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(TopiTheme.divider))
                .padding(.horizontal, TopiTheme.pagePadding)
        }
    }

    // MARK: - Actions

    private var actions: some View {
        HStack(spacing: 8) {
            voteHalves
            if let link = URL(string: "https://www.youtube.com/post/\(post.postId)") {
                ShareLink(item: link) {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: TopiTheme.chipHeight, height: TopiTheme.chipHeight)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Share")
            }
            if let params = post.commentsParams {
                Button {
                    TopiHaptics.selection()
                    // Made once, so reopening keeps the loaded comments
                    commentsModel = commentsModel ?? CommentsViewModel(source: .post(params: params))
                    showComments = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.bubble")
                        Text(post.commentCountText ?? "Comment")
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: TopiTheme.chipHeight)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .accessibilityLabel("Comments")
                .accessibilityValue(post.commentCountText ?? "")
            }
            Spacer(minLength: 0)
        }
        .font(.topiChip)
    }

    /// The watch page's split pill: like and its count, then dislike
    private var voteHalves: some View {
        let status = shown.voteStatus
        return HStack(spacing: 0) {
            voteHalf(.like, leading: 14, trailing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: status == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .symbolEffect(.bounce, value: status == .like)
                    if let likes = shown.likeCountText {
                        Text(likes)
                            .monospacedDigit()
                    }
                }
            }
            .accessibilityLabel(status == .like ? "Remove like" : "Like")
            .accessibilityValue(shown.likeCountText ?? "")

            Rectangle()
                .fill(TopiTheme.divider)
                .frame(width: 1, height: 18)

            voteHalf(.dislike, leading: 12, trailing: 14) {
                Image(systemName: status == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            .accessibilityLabel(status == .dislike ? "Remove dislike" : "Dislike")
        }
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func voteHalf(
        _ target: YouTubePost.VoteStatus,
        leading: CGFloat,
        trailing: CGFloat,
        @ViewBuilder label: () -> some View
    ) -> some View {
        let next: YouTubePost.VoteStatus = shown.voteStatus == target ? .none : target
        let token = shown.actions.token(from: shown.voteStatus, to: next)
        return Button {
            vote(to: next)
        } label: {
            label()
                .padding(.leading, leading)
                .padding(.trailing, trailing)
                .frame(height: TopiTheme.chipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Signed out YouTube sends no tokens
        .disabled(token == nil)
    }

    private func vote(to next: YouTubePost.VoteStatus) {
        let before = shown
        guard let token = before.actions.token(from: before.voteStatus, to: next) else { return }
        var after = before
        after.voteStatus = next
        let delta = (next == .like ? 1 : 0) - (before.voteStatus == .like ? 1 : 0)
        if delta != 0 {
            let count = CommentsViewModel.adjustedLikeCount(before.likeCountText ?? "0", delta: delta)
            after.likeCountText = count == "0" ? nil : count
        }
        send(token, showing: after, before: before)
    }

    /// Picks a poll choice, or takes your vote back when it's already yours
    private func pick(_ index: Int) {
        let before = shown
        guard case .poll(var poll) = before.attachment, poll.choices.indices.contains(index) else { return }
        let choice = poll.choices[index]
        let takingBack = choice.isSelected
        guard let token = takingBack ? choice.deselectAction : choice.selectAction else { return }
        for item in poll.choices.indices {
            poll.choices[item].isSelected = !takingBack && item == index
        }
        var after = before
        after.attachment = .poll(poll)
        send(token, showing: after, before: before)
    }

    /// Shows the change at once and puts it back if YouTube says no
    private func send(_ token: String, showing after: YouTubePost, before: YouTubePost) {
        guard !isVoting else { return }
        isVoting = true
        TopiHaptics.selection()
        withAnimation(.easeInOut(duration: 0.2)) { edited = after }
        Task {
            let succeeded = (try? await CommentsService(client: session.client).performCommentAction(action: token)) ?? false
            if succeeded {
                onChange?(after)
            } else {
                TopiLog.comments.error("Post vote was rejected")
                withAnimation(.easeInOut(duration: 0.2)) { edited = before }
            }
            isVoting = false
        }
    }
}

/// A post's pictures, whole: one at its own shape (very tall ones boxed at 4:5), several swipe in a square
private struct PostImages: View {
    let urls: [String]

    var body: some View {
        Group {
            if urls.count == 1, let url = urls.first {
                PostPicture(url: url)
            } else {
                TabView {
                    ForEach(urls, id: \.self) { url in
                        CachedImage(url: URL(string: url), contentMode: .fit) {
                            Rectangle().fill(TopiTheme.surface)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .aspectRatio(1, contentMode: .fit)
            }
        }
        .background(TopiTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(urls.count == 1 ? "Picture" : "\(urls.count) pictures")
    }
}

/// One picture, sized to its own shape once loaded
private struct PostPicture: View {
    let url: String

    var body: some View {
        LazyImage(url: URL(string: url), transaction: Transaction(animation: .easeOut(duration: 0.25))) { state in
            if let image = state.image, let size = state.imageContainer?.image.size, size.width > 0, size.height > 0 {
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .aspectRatio(max(size.width / size.height, 0.8), contentMode: .fit)
            } else {
                Rectangle()
                    .fill(TopiTheme.surface)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .onDisappear(.lowerPriority)
    }
}

/// A poll's choices and vote count; a tap votes (or takes your vote back), bars show once you've voted
private struct PostPoll: View {
    let poll: YouTubePost.Poll
    /// Nil signed out, when YouTube sends no vote tokens
    let onPick: ((Int) -> Void)?

    private var hasVoted: Bool { poll.choices.contains(where: \.isSelected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(poll.choices.enumerated()), id: \.offset) { index, choice in
                if let onPick {
                    Button {
                        onPick(index)
                    } label: {
                        row(choice)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice.isSelected ? .isSelected : [])
                } else {
                    row(choice)
                }
            }
            if let total = poll.totalVotesText {
                Text(total)
                    .font(.topiMeta)
                    .foregroundStyle(TopiTheme.textSecondary)
            }
        }
    }

    private func row(_ choice: YouTubePost.Poll.Choice) -> some View {
        HStack(spacing: 10) {
            if let imageURL = choice.imageURL {
                CachedImage(url: URL(string: imageURL)) {
                    Rectangle().fill(TopiTheme.chip)
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Text(choice.text)
                .font(.system(size: 14, weight: choice.isSelected ? .semibold : .regular))
                .lineLimit(2)
            Spacer(minLength: 8)
            if choice.isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(TopiTheme.accent)
            }
            if let percentage = percentage(choice) {
                Text(percentage)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
            }
        }
        .contentShape(Rectangle())
        .padding(.horizontal, 12)
        .padding(.vertical, choice.imageURL == nil ? 11 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) {
            GeometryReader { proxy in
                Rectangle()
                    .fill(TopiTheme.accent.opacity(choice.isSelected ? 0.28 : 0.16))
                    .frame(width: proxy.size.width * ratio(choice))
            }
        }
        .background(TopiTheme.chip)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The choice's share once you've voted, counting your vote
    private func percentage(_ choice: YouTubePost.Poll.Choice) -> String? {
        guard hasVoted else { return choice.percentageText }
        return (choice.isSelected ? choice.percentageIfSelected : choice.percentageIfNotSelected) ?? choice.percentageText
    }

    private func ratio(_ choice: YouTubePost.Poll.Choice) -> CGFloat {
        let known = hasVoted ? (choice.isSelected ? choice.ratioIfSelected : choice.ratioIfNotSelected) : nil
        if let known { return min(max(known, 0), 1) }
        return fraction(percentage(choice))
    }

    /// "42%" as 0.42; zero when unknown
    private func fraction(_ text: String?) -> CGFloat {
        guard let text, let value = Double(text.filter { $0.isNumber || $0 == "." }) else { return 0 }
        return min(max(value / 100, 0), 1)
    }
}
