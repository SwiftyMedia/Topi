//
//  TopiDesign.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

// MARK: - Images

/// A web image that fades in over a quiet placeholder.
struct RemoteImage: View {
    let url: URL?
    var placeholderSymbol: String?

    var body: some View {
        CachedImage(url: url) {
            Rectangle()
                .fill(TopiTheme.surface)
                .overlay {
                    if let placeholderSymbol {
                        Image(systemName: placeholderSymbol)
                            .font(.title3)
                            .foregroundStyle(TopiTheme.textTertiary)
                    }
                }
        }
    }
}

/// A round channel or account picture with a hairline edge.
struct AvatarView: View {
    let url: URL?
    var size: CGFloat = TopiTheme.feedAvatar

    init(url: URL?, size: CGFloat = TopiTheme.feedAvatar) {
        self.url = url
        self.size = size
    }

    init(urlString: String?, size: CGFloat = TopiTheme.feedAvatar) {
        self.url = urlString.flatMap(URL.init(string:))
        self.size = size
    }

    var body: some View {
        CachedImage(url: url) {
            Circle()
                .fill(TopiTheme.chip)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(TopiTheme.textTertiary)
                }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(TopiTheme.outline, lineWidth: 0.5))
    }
}

// MARK: - Badges

/// Duration, LIVE or "Short" in the corner of a thumbnail.
struct DurationBadge: View {
    let text: String
    var isLive = false

    var body: some View {
        HStack(spacing: 4) {
            if isLive {
                Circle()
                    .fill(.white)
                    .frame(width: 5, height: 5)
            }
            Text(text)
                .monospacedDigit()
        }
        .font(.topiBadge)
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            isLive ? TopiTheme.liveRed : TopiTheme.badge,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }
}

// MARK: - Rows

/// A small thumbnail beside the title, channel and views: suggestions,
/// history and other dense lists.
struct CompactVideoRow: View {
    let video: YouTubeVideo
    var thumbnailWidth: CGFloat = TopiTheme.rowThumbWidth
    var showsChannel = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VideoThumbnailImage(video: video)
            .frame(width: thumbnailWidth, height: thumbnailWidth * 9 / 16)
            .overlay(alignment: .bottom) {
                if !video.isLive {
                    WatchProgressBar(videoId: video.videoId, durationSeconds: video.durationSeconds, youTubePercent: video.watchedPercent)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: TopiTheme.smallThumbRadius, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let badge = video.badgeText {
                    DurationBadge(text: badge, isLive: video.isLive)
                        .padding(5)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                VideoTitleText(video: video)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let meta = video.metaLine(includingChannel: showsChannel) {
                    Text(meta)
                        .font(.system(size: 12))
                        .foregroundStyle(TopiTheme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}

extension YouTubeVideo {
    /// LIVE, or the length as "12:34"; nil when neither is known.
    var badgeText: String? {
        if isLive { return "LIVE" }
        guard let seconds = durationSeconds, seconds > 0 else { return nil }
        return DurationFormat.playbackTime(TimeInterval(seconds))
    }

    /// "Channel · 1.2M views · 3 days ago", skipping what's missing.
    func metaLine(includingChannel: Bool = true) -> String? {
        let parts = [
            includingChannel ? channelTitle : nil,
            shortViewCountText ?? viewCountText,
            publishedTimeText
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Headers

/// A section title with an optional trailing action, like "History · See all".
struct SectionHeader: View {
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.topiSection)
                if let subtitle {
                    Text(subtitle)
                        .font(.topiMeta)
                        .foregroundStyle(TopiTheme.textSecondary)
                }
            }
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
    }
}

/// A tab's name in large bold type at the top left, right under the status
/// bar, with any buttons (the account picture) on the same row. Tab roots
/// hide the navigation bar and put this above their content.
struct TabHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.largeTitle.bold())
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 8)
    }
}

extension TabHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title) { EmptyView() }
    }
}

/// The signed-in account's picture; opens account settings, and a long press pauses or resumes history
struct AccountButton: View {
    /// The bare picture, a little larger than the navigation bar's buttons
    private let size: CGFloat = 36

    @Environment(YouTubeAccountSession.self) private var session
    @State private var settings = TopiSettings.shared

    var body: some View {
        Button {
            session.isShowingAccountSheet = true
        } label: {
            Group {
                if case .signedIn(let account) = session.state {
                    AvatarView(urlString: account.thumbnailUrl, size: size)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TopiTheme.toolbarRed)
                        .frame(width: size, height: size)
                }
            }
            .contentShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                if settings.isHistoryPaused {
                    Image(systemName: "eye.slash.circle.fill")
                        .font(.system(size: 13))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color(.systemGray))
                        .background(Circle().fill(Color(.systemBackground)).padding(-1.5))
                        .offset(x: 2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(
                settings.isHistoryPaused ? "Resume History" : "Pause History",
                systemImage: settings.isHistoryPaused ? "eye" : "eye.slash"
            ) {
                settings.isHistoryPaused.toggle()
                ToastCenter.shared.show(
                    settings.isHistoryPaused ? "History paused" : "History resumed",
                    systemImage: settings.isHistoryPaused ? "eye.slash" : "eye"
                )
            }
        }
        .accessibilityLabel("Account")
        .accessibilityValue(settings.isHistoryPaused ? "History paused" : "")
    }
}

// MARK: - Buttons

/// A Liquid Glass capsule for chips and secondary actions; the current one is red; group in `TopiChipRow`
struct TopiChipStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.topiChip)
            .lineLimit(1)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: TopiTheme.chipHeight)
            .contentShape(Capsule())
            .contentShape(.hoverEffect, Capsule())
            .hoverEffect(.highlight)
            .glassEffect(.regular.tint(isSelected ? TopiTheme.accent : nil).interactive(), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TopiChipStyle {
    static var topiChip: TopiChipStyle { TopiChipStyle() }
    static func topiChip(selected: Bool) -> TopiChipStyle { TopiChipStyle(isSelected: selected) }
}

/// A side-scrolling row of glass chips in one container so neighbours blend; glass can spill past the edges
struct TopiChipRow<Content: View>: View {
    var verticalPadding: CGFloat = 0
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    content
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, verticalPadding)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
    }
}

/// The high-contrast glass pill for a page's main action (Subscribe, Sign In): white in dark mode, else black
struct TopiProminentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(TopiTheme.onChipSelected)
            .padding(.horizontal, 18)
            .frame(height: TopiTheme.pillHeight)
            .contentShape(Capsule())
            .glassEffect(.regular.tint(TopiTheme.chipSelected).interactive(), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A round glass button for a lone icon
struct TopiGlassIconStyle: ButtonStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(Color.primary)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TopiGlassIconStyle {
    static func topiGlassIcon(size: CGFloat) -> TopiGlassIconStyle { TopiGlassIconStyle(size: size) }
}

extension Glass {
    /// Glass over video: tinted dark so light glass doesn't hide the white icons on a bright frame
    static var topiPlayer: Glass { .regular.tint(.black.opacity(0.45)) }
}

extension View {
    /// A glass card for grouped content: shelves, the comments teaser
    func topiGlassCard(cornerRadius: CGFloat = 16, interactive: Bool = false) -> some View {
        glassEffect(.regular.interactive(interactive), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension ButtonStyle where Self == TopiProminentStyle {
    static var topiProminent: TopiProminentStyle { TopiProminentStyle() }
}

// MARK: - States

/// A centered message with an optional action, for empty and error states.
struct TopiMessageView: View {
    let title: String
    let systemImage: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message {
                Text(message)
            }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.topiProminent)
            }
        }
    }
}

/// A quiet spinner that fills the space it's given.
struct TopiLoadingView: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
