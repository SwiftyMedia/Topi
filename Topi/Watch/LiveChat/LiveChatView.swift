//
//  LiveChatView.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube
import UIKit

/// Red "LIVE" pill shown in the player controls.
struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(.white)
                .frame(width: 6, height: 6)
            Text("LIVE")
                .font(.caption2.weight(.bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(TopiTheme.liveRed, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live")
    }
}

// MARK: - Watch page card

/// The watch page's chat teaser, styled like the comments bubble: newest messages, tap to open the panel
struct LiveChatPreview: View {
    let model: LiveChatModel
    let onOpen: () -> Void

    var body: some View {
        Button {
            TopiHaptics.selection()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.title)
                        .font(.system(size: 15, weight: .bold))
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(TopiTheme.textSecondary)
                }
                .foregroundStyle(Color.primary)

                preview
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .topiGlassCard(interactive: true)
        }
        .buttonStyle(BubblePressStyle())
        .accessibilityHint("Opens \(model.title.lowercased())")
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
            .accessibilityLabel("Loading chat")
        case .failed(let message):
            note(message)
        case .ended where model.messages.isEmpty:
            note("Chat has ended.")
        case .live, .ended:
            let recent = model.messages.filter { $0.kind != .system }.suffix(2)
            if recent.isEmpty {
                note("No messages yet.")
            }
            ForEach(recent) { message in
                LiveChatCompactRow(message: message)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(TopiTheme.textSecondary)
            .lineLimit(2)
    }
}

private struct LiveChatCompactRow: View {
    let message: LiveChatMessage

    var body: some View {
        HStack(spacing: 10) {
            ChatAvatar(url: message.authorPhotoURL, size: 24)
            Text(message.authorName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(TopiTheme.textSecondary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(message.deletedText ?? message.plainText)
                .font(.system(size: 13))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
        }
    }
}

// MARK: - Full chat

/// Live chat in the comments panel: under the video on the watch page, beside it in fullscreen
struct LiveChatPanel: View {
    let model: LiveChatModel
    let placement: WatchPanelPlacement
    let onClose: () -> Void
    let onSignIn: () -> Void

    /// How far the panel under the video is being dragged down to close
    @State private var closeDragOffset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            WatchPanelHeader(
                title: model.title,
                placement: placement,
                dragOffset: $closeDragOffset,
                onClose: onClose
            )
            LiveChatContent(
                model: model,
                placement: placement,
                dragOffset: $closeDragOffset,
                onClose: onClose,
                onSignIn: onSignIn
            )
        }
        .watchPanelSurface(placement, dragOffset: closeDragOffset)
    }
}

/// Message list with auto-follow, plus the input bar for live chat.
struct LiveChatContent: View {
    let model: LiveChatModel
    let placement: WatchPanelPlacement
    /// The panel's, so pulling down from the top of the list closes it
    @Binding var dragOffset: CGFloat
    let onClose: () -> Void
    let onSignIn: () -> Void

    @State private var draft = ""
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtBottom = true
    @FocusState private var inputFocused: Bool

    /// YouTube's per-message limit.
    private static let maxLength = 200

    var body: some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                inputBar
            }
    }

    private var spinner: some View {
        ProgressView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        switch model.status {
        case .idle:
            spinner
        case .loading where model.messages.isEmpty:
            spinner
        case .failed(let message) where model.messages.isEmpty:
            ContentUnavailableView("\(model.title) unavailable", systemImage: "bubble.left.and.exclamationmark.bubble.right",
                                   description: Text(message))
        case .ended where model.messages.isEmpty:
            ContentUnavailableView("Chat has ended", systemImage: "bubble.left.and.bubble.right")
        case .live where model.messages.isEmpty && model.isReplay:
            // Replays show messages as playback reaches them.
            ContentUnavailableView("No messages yet", systemImage: "bubble.left.and.bubble.right",
                                   description: Text("Messages appear as the video plays."))
        default:
            messageList
        }
    }

    private var messageList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(model.messages) { message in
                    LiveChatRow(message: message)
                        .id(message.id)
                }
                if model.status == .ended {
                    Text("Chat has ended.")
                        .font(.footnote)
                        .foregroundStyle(TopiTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .watchPanelPullToClose(placement, dragOffset: $dragOffset, onClose: onClose)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 60
        } action: { _, atBottom in
            isAtBottom = atBottom
        }
        .onChange(of: model.messages.last?.id) {
            // Follow new messages unless the viewer scrolled up to read.
            guard isAtBottom else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                position.scrollTo(edge: .bottom)
            }
        }
        .overlay(alignment: .bottom) {
            if !isAtBottom {
                Button {
                    withAnimation { position.scrollTo(edge: .bottom) }
                } label: {
                    Label("Latest messages", systemImage: "arrow.down")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
                .padding(.bottom, 8)
            }
        }
    }

    /// The same composer as comments, or why you can't chat
    @ViewBuilder
    private var inputBar: some View {
        if model.input != nil || model.requiresSignIn || model.restrictionMessage != nil {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(TopiTheme.divider)
                    .frame(height: 1)
                inputContent
            }
            .watchPanelBar(placement)
        }
    }

    @ViewBuilder
    private var inputContent: some View {
        if let input = model.input {
            PanelComposerField(
                placeholder: input.placeholder ?? "Chat…",
                text: $draft,
                isSending: model.isSending,
                multiline: false,
                focus: $inputFocused,
                onSend: send
            )
            .onChange(of: draft) {
                if draft.count > Self.maxLength {
                    draft = String(draft.prefix(Self.maxLength))
                }
            }

            let nearLimit = draft.count > Self.maxLength - 30
            if model.sendError != nil || nearLimit {
                HStack {
                    if let error = model.sendError {
                        Text(error)
                            .foregroundStyle(TopiTheme.accent)
                    }
                    Spacer(minLength: 8)
                    if nearLimit {
                        Text("\(draft.count)/\(Self.maxLength)")
                            .monospacedDigit()
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                .font(.system(size: 12))
                .padding(.horizontal, TopiTheme.pagePadding)
                .padding(.bottom, 8)
            }
        } else if model.requiresSignIn {
            PanelSignInBar(title: model.restrictionMessage ?? "Sign in to chat", action: onSignIn)
        } else if let restriction = model.restrictionMessage {
            Text(restriction)
                .font(.system(size: 13))
                .foregroundStyle(TopiTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, TopiTheme.pagePadding)
                .padding(.vertical, 14)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !model.isSending else { return }
        Task {
            if await model.send(text) {
                draft = ""
            }
        }
    }
}

// MARK: - Rows

struct LiveChatRow: View {
    let message: LiveChatMessage

    var body: some View {
        switch message.kind {
        case .text:
            textRow
        case .superChat(let amount, let headerColor, let bodyColor):
            PaidCard(
                message: message,
                title: amount,
                headerColor: Color(argb: headerColor) ?? .orange,
                bodyColor: Color(argb: bodyColor)
            )
        case .superSticker(let amount, let stickerURL, let backgroundColor):
            stickerRow(amount: amount, stickerURL: stickerURL, color: Color(argb: backgroundColor) ?? .orange)
        case .membership(let header):
            PaidCard(
                message: message,
                title: header ?? "New member",
                headerColor: Self.memberGreen,
                bodyColor: Self.memberGreen.opacity(0.75)
            )
        case .membershipGift(let header):
            PaidCard(
                message: message,
                title: header ?? "Received a gift membership",
                headerColor: Self.memberGreen,
                bodyColor: nil
            )
        case .system:
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                Text(message.plainText)
            }
            .font(.footnote)
            .foregroundStyle(TopiTheme.textSecondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .topiGlassCard(cornerRadius: 10)
        }
    }

    static let memberGreen = Color(red: 0.06, green: 0.62, blue: 0.35)

    private var textRow: some View {
        HStack(alignment: .top, spacing: 10) {
            ChatAvatar(url: message.authorPhotoURL, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                ChatAuthorLine(message: message)
                ChatMessageText(message: message)
                    .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("Copy Message", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = message.plainText
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func stickerRow(amount: String, stickerURL: String?, color: Color) -> some View {
        let foreground = color.readableForeground
        return HStack(spacing: 10) {
            ChatAvatar(url: message.authorPhotoURL, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.authorName)
                    .font(.footnote.weight(.medium))
                    .opacity(0.85)
                Text(amount)
                    .font(.subheadline.weight(.bold))
            }
            Spacer()
            if let stickerURL, let url = URL(string: stickerURL) {
                CachedImage(url: url, contentMode: .fit) {
                    Color.clear
                }
                .frame(width: 56, height: 56)
            }
        }
        .foregroundStyle(foreground)
        .padding(10)
        .background(color, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

/// Super Chat and membership cards: colored header, optional message body.
private struct PaidCard: View {
    let message: LiveChatMessage
    let title: String
    let headerColor: Color
    let bodyColor: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ChatAvatar(url: message.authorPhotoURL, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.authorName)
                        .font(.footnote.weight(.medium))
                        .opacity(0.85)
                    Text(title)
                        .font(.subheadline.weight(.bold))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(headerColor.readableForeground)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(headerColor)

            if !message.runs.isEmpty || message.deletedText != nil {
                let body = bodyColor ?? headerColor
                ChatMessageText(message: message)
                    .font(.subheadline)
                    .foregroundStyle(body.readableForeground)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(body)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

/// Name with YouTube's role colors and badges.
private struct ChatAuthorLine: View {
    let message: LiveChatMessage

    private static let ownerYellow = Color(red: 1, green: 0.84, blue: 0)
    private static let moderatorBlue = Color(red: 0.37, green: 0.52, blue: 0.95)

    var body: some View {
        HStack(spacing: 4) {
            if message.isOwner {
                Text(message.authorName)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 4)
                    .background(Self.ownerYellow, in: RoundedRectangle(cornerRadius: 3))
            } else {
                Text(message.authorName)
                    .foregroundStyle(nameColor)
            }
            ForEach(Array(message.badges.enumerated()), id: \.offset) { _, badge in
                badgeView(badge)
            }
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
    }

    private var nameColor: Color {
        if message.isModerator { return Self.moderatorBlue }
        if message.isMember { return LiveChatRow.memberGreen }
        return TopiTheme.textSecondary
    }

    @ViewBuilder
    private func badgeView(_ badge: LiveChatBadge) -> some View {
        switch badge.kind {
        case .moderator:
            Image(systemName: "wrench.fill")
                .font(.caption2)
                .foregroundStyle(Self.moderatorBlue)
                .accessibilityLabel("Moderator")
        case .verified:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(TopiTheme.textSecondary)
                .accessibilityLabel("Verified")
        case .member:
            if let imageURL = badge.imageURL, let url = URL(string: imageURL) {
                CachedImage(url: url, contentMode: .fit) {
                    Color.clear
                }
                .frame(width: 14, height: 14)
                .accessibilityLabel(badge.tooltip ?? "Member")
            }
        case .owner, .other:
            EmptyView()
        }
    }
}

/// Message runs as one wrapping `Text`: links are tappable and custom
/// emoji render inline once their image has loaded.
private struct ChatMessageText: View {
    let message: LiveChatMessage
    @State private var emoji = ChatEmojiImages.shared

    var body: some View {
        if let deleted = message.deletedText {
            Text(deleted)
                .italic()
                .foregroundStyle(TopiTheme.textSecondary)
        } else {
            message.runs.reduce(Text(verbatim: "")) { text, run in
                Text("\(text)\(piece(for: run))")
            }
        }
    }

    private func piece(for run: LiveChatRun) -> Text {
        switch run {
        case .text(let string):
            return Text(verbatim: string)
        case .link(let string, let url):
            var link = AttributedString(string)
            link.link = URL(string: url)
            link.foregroundColor = TopiTheme.link
            return Text(link)
        case .emoji(_, let shortcut, let imageURL):
            if let imageURL, let image = emoji.image(for: imageURL) {
                return Text(Image(uiImage: image)).baselineOffset(-4)
            }
            return Text(verbatim: shortcut ?? "")
        }
    }
}

struct ChatAvatar: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        Group {
            if let url, let imageURL = URL(string: url) {
                CachedImage(url: imageURL) {
                    Circle().fill(TopiTheme.chip)
                }
            } else {
                Circle().fill(TopiTheme.chip)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - Custom emoji images

/// Channel emoji sized for inline use in `Text`, loaded once per URL.
@MainActor
@Observable
final class ChatEmojiImages {
    static let shared = ChatEmojiImages()
    static let pointSize: CGFloat = 18

    private(set) var images: [String: UIImage] = [:]
    @ObservationIgnored private var requested: Set<String> = []

    /// The image if loaded; otherwise starts loading it (once).
    func image(for url: String) -> UIImage? {
        if let image = images[url] { return image }
        load(url)
        return nil
    }

    private func load(_ url: String) {
        guard requested.insert(url).inserted, let imageURL = URL(string: url) else { return }
        Task {
            guard let image = await TopiImages.image(for: imageURL) else { return }
            let size = CGSize(width: Self.pointSize, height: Self.pointSize)
            images[url] = UIGraphicsImageRenderer(size: size).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
    }
}

// MARK: - Colors

private extension Color {
    /// YouTube sends Super Chat colors as ARGB integers.
    init?(argb: UInt32?) {
        guard let argb else { return nil }
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255,
            opacity: Double((argb >> 24) & 0xFF) / 255
        )
    }

    /// Black on light tiers (yellow, cyan), white on dark ones (red, blue).
    var readableForeground: Color {
        let components = UIColor(self).cgColor.components ?? [0, 0, 0]
        guard components.count >= 3 else { return .white }
        let luminance = 0.299 * components[0] + 0.587 * components[1] + 0.114 * components[2]
        return luminance > 0.6 ? .black : .white
    }
}
