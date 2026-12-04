//
//  ChannelView.swift
//  Topi
//
//  Created by 686udjie on 29/11/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// A channel's videos, opened from the watch page avatar.
struct ChannelView: View {
    let channelId: String
    let title: String?
    let avatarURL: String?

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(\.dismiss) private var dismiss
    @State private var model = ChannelModel()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    channelHeader
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                }

                if model.isLoading && model.videos.isEmpty {
                    Section {
                        ProgressView("Loading videos…")
                            .frame(maxWidth: .infinity)
                    }
                } else if let error = model.errorMessage, model.videos.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("Couldn’t load channel", systemImage: "tv")
                        } description: {
                            Text(error)
                        }
                    }
                } else if model.videos.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No videos", systemImage: "play.slash")
                        }
                    }
                } else {
                    Section {
                        ForEach(model.videos, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                playerManager.playNow(video)
                                dismiss()
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .onAppear {
                                if video.videoId == model.videos.last?.videoId {
                                    Task { await model.loadMore(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMore {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle(model.channel?.title ?? title ?? "Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // This sheet covers the app's own toasts.
        .toastHost()
        .task { await model.load(channelId: channelId, using: session) }
    }

    private var channelHeader: some View {
        HStack(spacing: 12) {
            channelAvatar
                .frame(width: 48, height: 48)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(model.channel?.title ?? title ?? "Channel")
                    .font(.headline)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let subs = model.channel?.subscriberCountText {
                        Text(subs)
                    }
                    if let handle = model.channel?.handle {
                        Text("· @\(handle)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            subscribePill
        }
    }

    @ViewBuilder
    private var channelAvatar: some View {
        let resolvedURL = model.channel?.thumbnailURL ?? avatarURL
        if let resolvedURL, let url = URL(string: resolvedURL) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    avatarPlaceholder
                }
            }
        } else {
            avatarPlaceholder
        }
    }

    private var avatarPlaceholder: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
    }

    private var subscribePill: some View {
        let isSubscribed = session.isSubscribed(channelId)
        return Button {
            Task {
                await session.toggleSubscription(
                    for: channelId,
                    details: ChannelSubscriptionInfo(
                        title: model.channel?.title ?? title,
                        thumbnailURL: model.channel?.thumbnailURL ?? avatarURL
                    )
                )
            }
        } label: {
            HStack(spacing: 4) {
                if isSubscribed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                Text(isSubscribed ? "Subscribed" : "Subscribe")
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isSubscribed ? TopiTheme.textSecondary : TopiTheme.onChipSelected)
            .padding(.horizontal, 14)
            .frame(height: TopiTheme.pillHeight)
            .background(isSubscribed ? TopiTheme.chip : TopiTheme.chipSelected, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

@MainActor
@Observable
final class ChannelModel {
    private(set) var channel: YouTubeChannel?
    private(set) var videos: [YouTubeVideo] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var errorMessage: String?

    private var continuation: String?

    func load(channelId: String, using session: YouTubeAccountSession) async {
        guard videos.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let json = try await session.client.browse(browseId: channelId, client: .web)
            if Task.isCancelled { return }
            let page = YouTubeChannelParser.channelPage(in: json)
            channel = page.channel
            videos = page.videos.filter { !$0.isShort }
            continuation = page.continuation
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "The channel couldn’t be loaded."
            TopiLog.player.error("Channel load failed for \(channelId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func loadMore(using session: YouTubeAccountSession) async {
        guard let token = continuation, !isLoadingMore, !isLoading else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let json = try await session.client.browse(continuation: token, client: .web)
            if Task.isCancelled { return }
            let newVideos = YouTubeFeedParser.videos(in: json).filter { !$0.isShort }
            let existing = Set(videos.map(\.videoId))
            videos.append(contentsOf: newVideos.filter { !existing.contains($0.videoId) })
            let next = YouTubeFeedParser.continuation(in: json)
            continuation = (next != token) ? next : nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            TopiLog.player.debug("Channel load-more failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
