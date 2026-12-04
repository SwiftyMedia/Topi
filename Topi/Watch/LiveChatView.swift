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

/// The chat teaser on the watch page: newest messages, tap to open.
struct LiveChatPreview: View {
    let model: LiveChatModel
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text(model.title)
                        .font(.headline)
                    if let view = model.selectedViewShortTitle, view != "Live chat" {
                        Text(view)
                            .font(.subheadline)
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.up")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(TopiTheme.textSecondary)
                }

                switch model.status {
                case .idle, .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity)
                case .failed(let message):
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(TopiTheme.textSecondary)
                case .ended where model.messages.isEmpty:
                    Text("Chat has ended.")
                        .font(.footnote)
                        .foregroundStyle(TopiTheme.textSecondary)
                case .live, .ended:
                    let recent = model.messages.filter { $0.kind != .system }.suffix(2)
                    if recent.isEmpty {
                        Text("No messages yet.")
                            .font(.footnote)
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                    ForEach(recent) { message in
                        LiveChatCompactRow(message: message)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TopiTheme.chip, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens \(model.title.lowercased())")
    }
}

private struct LiveChatCompactRow: View {
    let message: LiveChatMessage

    var body: some View {
        HStack(spacing: 8) {
            ChatAvatar(url: message.authorPhotoURL, size: 20)
            Text(message.authorName)
                .font(.footnote.weight(.medium))
                .foregroundStyle(TopiTheme.textSecondary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(message.deletedText ?? message.plainText)
                .font(.footnote)
                .lineLimit(1)
        }
    }
}

// MARK: - Full chat

/// The chat in a sheet over the watch page.
struct LiveChatSheet: View {
    let model: LiveChatModel

    @Environment(\.dismiss) private var dismiss
    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        NavigationStack {
            LiveChatContent(model: model) {
                dismiss()
                session.requestSignIn()
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.viewOptions.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        LiveChatViewMenu(model: model)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// The chat beside the video in fullscreen, always dark.
struct LiveChatSidePanel: View {
    let model: LiveChatModel
    let onClose: () -> Void
    let onSignIn: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if model.viewOptions.isEmpty {
                    Text(model.title)
                        .font(.subheadline.weight(.semibold))
                } else {
                    LiveChatViewMenu(model: model)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Hide chat")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 6)

            Divider()

            LiveChatContent(model: model, onSignIn: onSignIn)
        }
        .foregroundStyle(.primary)
        .background(TopiTheme.background)
        .environment(\.colorScheme, .dark)
    }
}

/// "Top chat" / "Live chat" (or their replay versions) picker.
struct LiveChatViewMenu: View {
    let model: LiveChatModel

    var body: some View {
        Menu {
            ForEach(model.viewOptions, id: \.continuation) { option in
                Button {
                    model.switchView(to: option)
                } label: {
                    if option.isSelected {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(model.selectedViewTitle ?? "Chat")
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.medium))
        }
        .accessibilityLabel("Chat view: \(model.selectedViewTitle ?? "Chat")")
    }
}

/// Message list with auto-follow, plus the input bar for live chat.
struct LiveChatContent: View {
    let model: LiveChatModel
    let onSignIn: () -> Void

    @State private var draft = ""
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtBottom = true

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

    @ViewBuilder
    private var inputBar: some View {
        if let input = model.input {
            VStack(alignment: .leading, spacing: 4) {
                if let error = model.sendError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                HStack(spacing: 8) {
                    TextField(input.placeholder ?? "Chat…", text: $draft)
                        .submitLabel(.send)
                        .onSubmit(send)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(TopiTheme.chip, in: Capsule())
                        .onChange(of: draft) {
                            if draft.count > Self.maxLength {
                                draft = String(draft.prefix(Self.maxLength))
                            }
                        }

                    Button(action: send) {
                        if model.isSending {
                            ProgressView()
                                .frame(width: 30, height: 30)
                        } else {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 30))
                        }
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || model.isSending)
                    .accessibilityLabel("Send")
                }
                if draft.count > Self.maxLength - 30 {
                    Text("\(draft.count)/\(Self.maxLength)")
                        .font(.caption2)
                        .foregroundStyle(TopiTheme.textSecondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        } else if model.requiresSignIn {
            HStack {
                Text(model.restrictionMessage ?? "Sign in to chat")
                    .font(.footnote)
                    .foregroundStyle(TopiTheme.textSecondary)
                Spacer()
                Button("Sign In", action: onSignIn)
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        } else if let restriction = model.restrictionMessage {
            Text(restriction)
                .font(.footnote)
                .foregroundStyle(TopiTheme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.bar)
        }
    }

    private func send() {
        let text = draft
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
            .background(TopiTheme.chip, in: RoundedRectangle(cornerRadius: 8))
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
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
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
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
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
                AsyncImage(url: imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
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
            guard let (data, _) = try? await URLSession.shared.data(from: imageURL),
                  let image = UIImage(data: data) else { return }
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
