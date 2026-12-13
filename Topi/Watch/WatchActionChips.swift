//
//  WatchActionChips.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The row of actions under the watch page's channel: like / dislike,
/// download, share, a one-tap Watch later toggle and save to a playlist. It scrolls
/// sideways when it doesn't fit. (The title above opens the details.)
struct WatchActionChips: View {
    let video: YouTubeVideo
    let likeCountText: String?
    let onSaveToPlaylist: () -> Void

    var body: some View {
        TopiChipRow(verticalPadding: 4) {
            LikeDislikePill(video: video, likeCountText: likeCountText)

            if !video.isLive {
                DownloadChip(video: video)
            }

            ShareChip(video: video)

            WatchLaterChip(video: video)

            Button {
                TopiHaptics.selection()
                onSaveToPlaylist()
            } label: {
                Label("Save", systemImage: "bookmark")
            }
            .buttonStyle(.topiChip)
        }
        .labelStyle(ChipLabelStyle())
    }
}

/// YouTube's split pill: like and count, hairline, dislike and its Return YouTube Dislike count when on
struct LikeDislikePill: View {
    let video: YouTubeVideo
    let likeCountText: String?
    /// In the player's dark glass, on the fullscreen video
    var onVideo = false
    /// Off for the icons alone (fullscreen)
    var showsCounts = true
    /// Called on every tap, so the player's controls stay up
    var onInteraction: () -> Void = {}
    /// Signed out: asks to sign in (fullscreen has to step aside first)
    var onSignIn: (() -> Void)?

    @Environment(YouTubeAccountSession.self) private var session
    @State private var settings = TopiSettings.shared
    @State private var dislikeCount: (videoId: String, count: Int)?

    var body: some View {
        let isLiked = session.isLiked(video.videoId)
        let isDisliked = session.isDisliked(video.videoId)

        HStack(spacing: 0) {
            half(count: likeCountText, leading: 14, trailing: 12) {
                await session.toggleLike(for: video)
            } icon: {
                Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .symbolEffect(.bounce, value: isLiked)
            }
            .accessibilityLabel(isLiked ? "Remove like" : "Like")

            Rectangle()
                .fill(onVideo ? Color.white.opacity(0.3) : TopiTheme.divider)
                .frame(width: 1, height: 18)

            half(count: dislikeText, leading: 12, trailing: 14) {
                await session.toggleDislike(for: video)
            } icon: {
                Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
            }
            .accessibilityLabel(isDisliked ? "Remove dislike" : "Dislike")
        }
        .font(onVideo ? .system(size: 14, weight: .semibold) : .topiChip)
        .foregroundStyle(onVideo ? Color.white : Color.primary)
        .glassEffect(onVideo ? .topiPlayer.interactive() : .regular.interactive(), in: .capsule)
        .task(id: DislikeRequest(videoId: video.videoId, isOn: settings.returnDislikesOn)) {
            guard showsCounts, settings.returnDislikesOn,
                  let count = await ReturnYouTubeDislike.dislikes(for: video.videoId),
                  !Task.isCancelled else { return }
            dislikeCount = (video.videoId, count)
        }
    }

    private var dislikeText: String? {
        guard settings.returnDislikesOn, let dislikeCount, dislikeCount.videoId == video.videoId else { return nil }
        return ReturnYouTubeDislike.format(dislikeCount.count)
    }

    private func half(
        count: String?,
        leading: CGFloat,
        trailing: CGFloat,
        rate: @escaping () async -> Void,
        @ViewBuilder icon: () -> some View
    ) -> some View {
        Button {
            onInteraction()
            if !session.isSignedIn, let onSignIn {
                onSignIn()
                return
            }
            TopiHaptics.selection()
            Task { await rate() }
        } label: {
            HStack(spacing: 6) {
                icon()
                if showsCounts, let count, !count.isEmpty {
                    Text(count)
                        .monospacedDigit()
                }
            }
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .frame(height: onVideo ? 38 : TopiTheme.chipHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct DislikeRequest: Equatable {
    let videoId: String
    let isOn: Bool
}

/// Icon and title in a chip, a little tighter than the system default.
private struct ChipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

/// Adds the video to Watch later, or takes it out, in one tap; no playlist
/// sheet in between.
struct WatchLaterChip: View {
    let video: YouTubeVideo

    @Environment(YouTubeAccountSession.self) private var session
    @State private var isInWatchLater = false
    @State private var isWorking = false
    /// The video and sign-in state last checked, so the page coming back
    /// (after fullscreen, say) doesn't check again.
    @State private var checkedKey: String?

    var body: some View {
        Button {
            toggle()
        } label: {
            Label(
                isInWatchLater ? "Saved" : "Watch later",
                systemImage: isInWatchLater ? "clock.badge.checkmark.fill" : "clock"
            )
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.topiChip(selected: isInWatchLater))
        .disabled(isWorking)
        .accessibilityLabel(isInWatchLater ? "Remove from Watch later" : "Save to Watch later")
        .task(id: "\(video.videoId)|\(session.isSignedIn)") {
            let key = "\(video.videoId)|\(session.isSignedIn)"
            guard key != checkedKey else { return }
            isInWatchLater = false
            if session.isSignedIn {
                let saved = await session.playlistContainsVideo(
                    video.videoId,
                    playlistId: YouTubeFeeds.watchLaterPlaylistId
                )
                guard !Task.isCancelled else { return }
                isInWatchLater = saved
            }
            checkedKey = key
        }
    }

    private func toggle() {
        guard session.isSignedIn else {
            session.requestSignIn()
            return
        }
        TopiHaptics.selection()
        let adding = !isInWatchLater
        isInWatchLater = adding
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                if adding {
                    try await session.addVideoToPlaylist(video, playlistId: YouTubeFeeds.watchLaterPlaylistId)
                    ToastCenter.shared.show("Saved to Watch later", systemImage: "clock")
                } else {
                    try await session.removeVideoFromPlaylist(video, playlistId: YouTubeFeeds.watchLaterPlaylistId)
                    ToastCenter.shared.show("Removed from Watch later", systemImage: "clock")
                }
            } catch is CancellationError {
                isInWatchLater = !adding
            } catch {
                isInWatchLater = !adding
                ToastCenter.shared.show("Couldn’t update Watch later", systemImage: "exclamationmark.circle")
            }
        }
    }
}

/// Share, or copy the link, plain or at the current time
struct ShareChip: View {
    let video: YouTubeVideo

    /// A link at the current time, for the share sheet
    @State private var timedLink: SharedLink?

    var body: some View {
        Menu {
            ShareMenuItems(video: video) { timedLink = SharedLink(url: $0) }
        } label: {
            Label("Share", systemImage: "arrowshape.turn.up.right")
        }
        .buttonStyle(.topiChip)
        .shareSheet(for: $timedLink)
    }
}

/// Share menu items with clean links; menus can't show a sheet, so the timed link goes to `onShareTimedLink`
struct ShareMenuItems: View {
    let video: YouTubeVideo
    let onShareTimedLink: (URL) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager

    var body: some View {
        if let url = Self.link(for: video.videoId) {
            ShareLink(item: url) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            if let file = downloadedFile {
                // The saved video itself, to AirDrop, save to Photos or open in another app
                ShareLink(item: file, preview: SharePreview(video.title)) {
                    Label("Share with Other Apps", systemImage: "square.and.arrow.up.on.square")
                }
            }
            Button {
                copy(url, message: "Link copied")
            } label: {
                Label("Copy Link", systemImage: "link")
            }
        }
        if !video.isLive {
            // Read the time on tap; reading it here would redraw the menu every tick
            Button {
                if let link = linkAtCurrentTime() {
                    onShareTimedLink(link.url)
                }
            } label: {
                Label("Share at Current Time…", systemImage: "clock.arrow.circlepath")
            }
            Button {
                if let link = linkAtCurrentTime() {
                    copy(link.url, message: "Link at \(DurationFormat.playbackTime(TimeInterval(link.seconds))) copied")
                }
            } label: {
                Label("Copy Link at Current Time", systemImage: "clock")
            }
        }
    }

    private var downloadedFile: URL? {
        TopiDownloads.shared.playableFile(for: video.videoId)?.fileName.map(TopiDownloadStore.fileURL(named:))
    }

    /// A link at the whole seconds played, or a nudge to start the video first
    private func linkAtCurrentTime() -> (url: URL, seconds: Int)? {
        let seconds = playerManager.currentVideo?.videoId == video.videoId ? Int(playerManager.player.positionSeconds) : 0
        guard seconds > 0, let url = Self.link(for: video.videoId, at: seconds) else {
            ToastCenter.shared.show("Start the video first")
            return nil
        }
        return (url, seconds)
    }

    private func copy(_ url: URL, message: String) {
        UIPasteboard.general.url = url
        TopiHaptics.selection()
        ToastCenter.shared.show(message, systemImage: "link")
    }

    private static func link(for videoId: String, at seconds: Int? = nil) -> URL? {
        var components = URLComponents(string: "https://youtu.be/\(videoId)")
        if let seconds {
            components?.queryItems = [URLQueryItem(name: "t", value: String(seconds))]
        }
        return components?.url
    }
}

/// A link worked out on tap, for the share sheet
struct SharedLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

extension View {
    /// The system share sheet for `link`, while it's set
    func shareSheet(for link: Binding<SharedLink?>) -> some View {
        sheet(item: link) { link in
            ActivitySheet(items: [link.url])
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }
}

/// The system share sheet, for a link worked out on tap
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
