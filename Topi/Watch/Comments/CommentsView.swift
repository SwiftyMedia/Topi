//
//  CommentsView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// YouTube's comments bubble on the watch page: the count and the top
/// comment in a rounded card. Tapping it opens the full comments panel
/// under the video, which keeps playing above it.
struct CommentsView: View {
    let video: YouTubeVideo
    let commentsContinuation: String?
    /// Shared with the full panel, so it opens with what's loaded
    let model: CommentsViewModel
    /// Shown instead of "Comments are turned off." when there are none.
    var disabledMessage: String?
    let onOpen: () -> Void

    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        Button {
            TopiHaptics.selection()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                header
                preview
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .topiGlassCard(interactive: true)
        }
        .buttonStyle(BubblePressStyle())
        .disabled(!canOpen)
        .accessibilityHint("Opens all comments")
        .task(id: "\(video.videoId)#\(commentsContinuation ?? "")#\(session.isSignedIn)") {
            model.client = session.client
            await model.loadIfNeeded(
                videoId: video.videoId,
                initialContinuation: commentsContinuation,
                signedIn: session.isSignedIn
            )
        }
    }

    /// Nothing to open while comments are off or failed to load.
    private var canOpen: Bool {
        switch model.status {
        case .disabled, .error: false
        default: true
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("Comments")
                .font(.system(size: 15, weight: .bold))
            if let total = model.totalCountText, !total.isEmpty {
                Text(total)
                    .font(.system(size: 14))
                    .foregroundStyle(TopiTheme.textSecondary)
            }
            Spacer(minLength: 8)
            if canOpen {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
            }
        }
        .foregroundStyle(Color.primary)
    }

    @ViewBuilder
    private var preview: some View {
        switch model.status {
        case .idle, .loading:
            HStack(spacing: 10) {
                Circle()
                    .fill(TopiTheme.chip)
                    .frame(width: 24, height: 24)
                Capsule()
                    .fill(TopiTheme.chip)
                    .frame(height: 10)
                    .frame(maxWidth: 220)
            }
            .accessibilityLabel("Loading comments")
        case .disabled:
            Text(disabledMessage ?? "Comments are turned off.")
                .font(.system(size: 13))
                .foregroundStyle(TopiTheme.textSecondary)
        case .error(let message):
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(TopiTheme.textSecondary)
                .lineLimit(2)
        case .ready, .loadingMore:
            if let first = model.items.first {
                let text = CommentsParser.plainText(for: first.runs)
                HStack(alignment: .top, spacing: 10) {
                    AvatarView(urlString: first.author.avatarURL, size: 24)
                    Text(text.isEmpty && first.image != nil ? "GIF" : text)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                // No comments yet: invite the first one, as YouTube does.
                HStack(spacing: 10) {
                    AvatarView(urlString: session.account?.thumbnailUrl, size: 24)
                    Text("Add a comment…")
                        .font(.system(size: 13))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .glassEffect(.regular, in: .capsule)
                }
            }
        }
    }
}

/// A gentle dim and shrink while the bubble is held.
struct BubblePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
