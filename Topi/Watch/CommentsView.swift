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
    /// Shown instead of "Comments are turned off." when there are none.
    var disabledMessage: String?
    /// How tall the panel opens: the space under the video. Zero falls back
    /// to half the screen.
    var panelHeight: CGFloat = 0

    @Environment(YouTubeAccountSession.self) private var session
    @State private var model = CommentsViewModel()
    @State private var showAllComments = false

    var body: some View {
        Button {
            TopiHaptics.selection()
            showAllComments = true
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                header
                preview
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TopiTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(BubblePressStyle())
        .disabled(!canOpen)
        .accessibilityHint("Opens all comments")
        .task(id: "\(video.videoId)#\(commentsContinuation ?? "")") {
            model.client = session.client
            await model.loadIfNeeded(videoId: video.videoId, initialContinuation: commentsContinuation)
        }
        .sheet(isPresented: $showAllComments) {
            CommentsSheetView(
                videoId: video.videoId,
                commentsContinuation: commentsContinuation,
                model: model
            )
            .presentationDetents(panelDetents)
            .presentationDragIndicator(.visible)
            .presentationBackgroundInteraction(.enabled(upThrough: panelDetent))
            .presentationBackground(TopiTheme.raised)
            .presentationCornerRadius(20)
        }
    }

    private var panelDetent: PresentationDetent {
        // iOS floats a partial-height sheet a little above the bottom edge;
        // take that off so the panel's top meets the video's bottom edge.
        panelHeight > 200 ? .height(panelHeight - Self.sheetFloatInset) : .medium
    }

    private static var sheetFloatInset: CGFloat { 18 }

    private var panelDetents: Set<PresentationDetent> {
        [panelDetent, .large]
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
                HStack(alignment: .top, spacing: 10) {
                    AvatarView(urlString: first.author.avatarURL, size: 24)
                    Text(CommentsParser.plainText(for: first.runs))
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
                        .background(TopiTheme.chip, in: Capsule())
                }
            }
        }
    }
}

/// A gentle dim and shrink while the bubble is held.
private struct BubblePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
