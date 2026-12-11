//
//  WatchPanel.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

enum WatchPanelPlacement {
    /// Over the watch page under the video; dragging the header, or the list from its top, closes it
    case underVideo
    /// Beside the video in fullscreen
    case beside
    /// In a system sheet, which brings its own grabber
    case sheet
    /// Always open on a wide watch page, scrolling on from the video's details; nothing to close
    case inline
}

/// Panel header: grabber, title and count, close button, then extras like sort chips
struct WatchPanelHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    let placement: WatchPanelPlacement
    /// How far the panel follows a drag down; only under the video
    @Binding var dragOffset: CGFloat
    let onClose: () -> Void
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(spacing: 0) {
            if placement == .underVideo {
                Capsule()
                    .fill(TopiTheme.textSecondary.opacity(0.4))
                    .frame(width: 36, height: 5)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.system(size: 20, weight: .bold))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 15))
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                if placement != .inline {
                    PanelCloseButton(action: onClose)
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.top, topPadding)
            .padding(.bottom, 12)

            accessory

            Rectangle()
                .fill(TopiTheme.divider)
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .gesture(closeDrag, isEnabled: placement == .underVideo)
    }

    private var topPadding: CGFloat {
        switch placement {
        case .underVideo: 10
        case .beside: 14
        case .sheet: 22
        case .inline: 8
        }
    }

    /// Measured on the screen, since the panel moves under the finger
    private var closeDrag: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { dragOffset = max($0.translation.height, 0) }
            .onEnded { value in
                if panelDragCloses(offset: value.translation.height, predictedEnd: value.predictedEndTranslation.height) {
                    onClose()
                } else {
                    withAnimation(.snappy) { dragOffset = 0 }
                }
            }
    }
}

/// Whether letting go of a panel dragged down closes it: far enough, or flung
private func panelDragCloses(offset: CGFloat, predictedEnd: CGFloat) -> Bool {
    offset > 120 || predictedEnd > 300
}

extension WatchPanelHeader where Accessory == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        placement: WatchPanelPlacement,
        dragOffset: Binding<CGFloat>,
        onClose: @escaping () -> Void
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            placement: placement,
            dragOffset: dragOffset,
            onClose: onClose
        ) { EmptyView() }
    }
}

extension View {
    /// One opaque surface that moves as a whole while dragged down; a sheet keeps its own background
    func watchPanelSurface(_ placement: WatchPanelPlacement, dragOffset: CGFloat) -> some View {
        background {
            if placement != .sheet {
                TopiTheme.background.ignoresSafeArea(edges: .bottom)
            }
        }
        .offset(y: dragOffset)
    }

    /// Behind the composer, so the list doesn't show through under it
    func watchPanelBar(_ placement: WatchPanelPlacement) -> some View {
        background {
            if placement == .sheet {
                Color(uiColor: .systemBackground).ignoresSafeArea(edges: .bottom)
            } else {
                TopiTheme.background.ignoresSafeArea(edges: .bottom)
            }
        }
    }

    /// On a panel's scroll content: once the list is at its top, pulling down moves the panel
    @ViewBuilder
    func watchPanelPullToClose(
        _ placement: WatchPanelPlacement,
        dragOffset: Binding<CGFloat>,
        onClose: @escaping () -> Void
    ) -> some View {
        if placement == .underVideo {
            background {
                PanelPullHandoff(dragOffset: dragOffset, onClose: onClose)
                    .accessibilityHidden(true)
            }
        } else {
            self
        }
    }
}

/// Hooks the enclosing scroll view and, while the list is at its top, turns a pull down into the panel drag
private struct PanelPullHandoff: UIViewRepresentable {
    @Binding var dragOffset: CGFloat
    let onClose: () -> Void

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.onFindScrollView = { [coordinator = context.coordinator] in
            coordinator.attach(to: $0)
        }
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    /// Looks for the scroll view around it once it's on screen
    final class AnchorView: UIView {
        var onFindScrollView: ((UIScrollView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            if let scrollView = ancestor as? UIScrollView {
                onFindScrollView?(scrollView)
            }
        }
    }

    final class Coordinator: NSObject {
        var parent: PanelPullHandoff
        private weak var scrollView: UIScrollView?
        /// The list's offset after the last move, before the scroll view applies the next
        private var lastOffset: CGFloat = 0
        private var pull: Pull?

        /// Where the finger was when the pull took over, and where the list stays meanwhile
        private struct Pull {
            let finger: CGFloat
            let listOffset: CGFloat
        }

        init(parent: PanelPullHandoff) {
            self.parent = parent
        }

        func attach(to scrollView: UIScrollView) {
            guard scrollView !== self.scrollView else { return }
            self.scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            self.scrollView = scrollView
            scrollView.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
        }

        /// Runs after the scroll view handles the pan; measured on screen, as the panel moves
        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            let finger = pan.translation(in: nil).y
            switch pan.state {
            case .began:
                lastOffset = scrollView.contentOffset.y
            case .changed:
                if pull == nil {
                    // At rest at the top, or bottom-aligned when it's too short to scroll
                    let resting = min(lastOffset, -scrollView.adjustedContentInset.top)
                    if scrollView.contentOffset.y < resting, pan.velocity(in: nil).y > 0 {
                        pull = Pull(finger: finger, listOffset: resting)
                    }
                }
                if let pull {
                    let offset = finger - pull.finger
                    if offset > 0 {
                        scrollView.contentOffset.y = pull.listOffset
                        parent.dragOffset = offset
                    } else {
                        // Pushed back up past where it began: the list scrolls again
                        self.pull = nil
                        parent.dragOffset = 0
                    }
                }
                lastOffset = scrollView.contentOffset.y
            case .ended, .cancelled, .failed:
                guard let pull else { return }
                self.pull = nil
                // Stops the bounce the scroll view starts as the finger lifts
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: pull.listOffset), animated: false)
                let offset = finger - pull.finger
                // A fling carries on about half its speed in points, as a scroll view's would
                let predictedEnd = offset + pan.velocity(in: nil).y * 0.5
                if panelDragCloses(offset: offset, predictedEnd: predictedEnd) {
                    parent.onClose()
                } else {
                    withAnimation(.snappy) { parent.dragOffset = 0 }
                }
            default:
                break
            }
        }
    }
}

/// The round × at the end of a panel header
struct PanelCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
        }
        .buttonStyle(.topiGlassIcon(size: 32))
        .accessibilityLabel("Close")
    }
}

/// The field along the bottom of comments and live chat: your picture, then a glass field with send inside
struct PanelComposerField<Trailing: View>: View {
    let placeholder: String
    @Binding var text: String
    let isSending: Bool
    var multiline = true
    var sendLabel = "Send"
    var sendSymbol = "arrow.up.circle.fill"
    var focus: FocusState<Bool>.Binding
    var onAvatarTap: (() -> Void)?
    let onSend: () -> Void
    /// Before the send button, like cancelling an edit
    @ViewBuilder var trailing: Trailing

    @Environment(YouTubeAccountSession.self) private var session

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            avatar

            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $text, axis: multiline ? .vertical : .horizontal)
                    .font(.system(size: 15))
                    .lineLimit(1...5)
                    .focused(focus)
                    .submitLabel(.send)
                    .disabled(isSending)
                    .onSubmit(onSend)
                    .padding(.vertical, 7)

                trailing

                if isSending {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.bottom, 8)
                } else if canSend {
                    Button(action: onSend) {
                        Image(systemName: sendSymbol)
                            .font(.system(size: 26))
                            .foregroundStyle(TopiTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 2)
                    .accessibilityLabel(sendLabel)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 2)
            .topiGlassCard(cornerRadius: 19, interactive: true)
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var avatar: some View {
        let picture = AvatarView(urlString: session.account?.thumbnailUrl, size: 32)
        if let onAvatarTap {
            Button(action: onAvatarTap) { picture }
                .buttonStyle(.plain)
                .accessibilityLabel("Your channel")
        } else {
            picture
                .accessibilityHidden(true)
        }
    }
}

extension PanelComposerField where Trailing == EmptyView {
    init(
        placeholder: String,
        text: Binding<String>,
        isSending: Bool,
        multiline: Bool = true,
        focus: FocusState<Bool>.Binding,
        onSend: @escaping () -> Void
    ) {
        self.init(
            placeholder: placeholder,
            text: text,
            isSending: isSending,
            multiline: multiline,
            focus: focus,
            onSend: onSend
        ) { EmptyView() }
    }
}

/// Signed out: the composer's place, asking you to sign in
struct PanelSignInBar: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AvatarView(url: nil, size: 32)
                Text(title)
                    .font(.system(size: 15))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }
}
