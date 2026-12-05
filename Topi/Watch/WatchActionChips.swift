//
//  WatchActionChips.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The row of actions under the watch page's channel: like / dislike,
/// share, a one-tap Watch later toggle and save to a playlist. It scrolls
/// sideways when it doesn't fit. (The title above opens the details.)
struct WatchActionChips: View {
    let video: YouTubeVideo
    let likeCountText: String?
    let onSaveToPlaylist: () -> Void

    @Environment(YouTubeAccountSession.self) private var session
    @State private var settings = TopiSettings.shared
    /// From Return YouTube Dislike, when it's on.
    @State private var dislikeCount: (videoId: String, count: Int)?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                likeDislike

                if let shareURL = URL(string: "https://www.youtube.com/watch?v=\(video.videoId)") {
                    ShareLink(item: shareURL) {
                        Label("Share", systemImage: "arrowshape.turn.up.right")
                    }
                    .buttonStyle(.topiChip)
                }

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
            .padding(.horizontal, TopiTheme.pagePadding)
        }
        .scrollIndicators(.hidden)
        .task(id: DislikeRequest(videoId: video.videoId, isOn: settings.returnDislikesOn)) {
            guard settings.returnDislikesOn,
                  let count = await ReturnYouTubeDislike.dislikes(for: video.videoId),
                  !Task.isCancelled else { return }
            dislikeCount = (video.videoId, count)
        }
    }

    private var dislikeText: String? {
        guard settings.returnDislikesOn, let dislikeCount, dislikeCount.videoId == video.videoId else { return nil }
        return ReturnYouTubeDislike.format(dislikeCount.count)
    }

    /// YouTube's split pill: like and its count, a hairline, dislike.
    private var likeDislike: some View {
        let isLiked = session.isLiked(video.videoId)
        let isDisliked = session.isDisliked(video.videoId)

        return HStack(spacing: 0) {
            Button {
                TopiHaptics.selection()
                Task { await session.toggleLike(for: video) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .symbolEffect(.bounce, value: isLiked)
                    if let likeCountText, !likeCountText.isEmpty {
                        Text(likeCountText)
                            .monospacedDigit()
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 12)
                .frame(height: TopiTheme.chipHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLiked ? "Remove like" : "Like")

            Rectangle()
                .fill(TopiTheme.divider)
                .frame(width: 1, height: 18)

            Button {
                TopiHaptics.selection()
                Task { await session.toggleDislike(for: video) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    if let dislikeText {
                        Text(dislikeText)
                            .monospacedDigit()
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 14)
                .frame(height: TopiTheme.chipHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDisliked ? "Remove dislike" : "Dislike")
        }
        .font(.topiChip)
        .foregroundStyle(Color.primary)
        .background(TopiTheme.chip, in: Capsule())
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
private struct WatchLaterChip: View {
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
