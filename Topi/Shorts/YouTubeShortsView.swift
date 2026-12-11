//
//  YouTubeShortsView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// Shorts tab: a vertical pager over the reel feed, mirroring YouPipe's
/// `ShortsScreen` — only the visible page plays, neighbours preload, and each
/// page carries the action rail, channel meta and a scrubbable progress bar.
struct YouTubeShortsView: View {
    @State private var model = YouTubeShortsModel()
    @State private var selectedIndex: Int?

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(AppRouter.self) private var router

    var body: some View {
        NavigationStack(path: router.path(for: .shorts)) {
            Group {
                if model.videoIds.isEmpty && model.isLoading {
                    ProgressView()
                        .tint(.white)
                } else if model.videoIds.isEmpty, let errorMessage = model.errorMessage {
                    TopiMessageView(
                        title: "Couldn’t load Shorts",
                        systemImage: "wifi.exclamationmark",
                        message: errorMessage,
                        actionTitle: "Try Again"
                    ) {
                        Task { await model.load(using: session.client) }
                    }
                } else {
                    ShortsPager(model: model, selectedIndex: $selectedIndex)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The tab's name where every tab has it, over the video. Taps
            // pass through to the short.
            .overlay(alignment: .top) {
                TabHeader("Shorts")
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                    .allowsHitTesting(false)
            }
            .background(Color.black.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            // Over the black page the bar turns dark; its selected tab has to follow
            .toolbarColorScheme(.dark, for: .tabBar)
            // On the root page only: a channel pushed on top brings the
            // floating player back.
            .shortsScreen()
            .appDestinations()
        }
        .task {
            await model.load(using: session.client)
            if selectedIndex == nil, !model.videoIds.isEmpty {
                selectedIndex = 0
            }
        }
    }
}

/// Marks a screen that plays Shorts: the main video pauses and the
/// floating player hides until the screen goes away.
private struct ShortsScreenModifier: ViewModifier {
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @Environment(\.appTab) private var appTab
    /// The tab this screen was counted in, so it's uncounted from the same one.
    @State private var countedTab: AppTab?

    func body(content: Content) -> some View {
        content
            .onAppear {
                let tab = appTab ?? router.selectedTab
                countedTab = tab
                playerManager.shortsScreenAppeared(in: tab)
            }
            .onDisappear {
                guard let tab = countedTab else { return }
                countedTab = nil
                playerManager.shortsScreenDisappeared(in: tab)
            }
    }
}

extension View {
    func shortsScreen() -> some View {
        modifier(ShortsScreenModifier())
    }
}

// MARK: - Pager

/// The vertical pager, shared by the Shorts tab and a channel's Shorts.
struct ShortsPager: View {
    let model: YouTubeShortsModel
    @Binding var selectedIndex: Int?

    /// Width to height past which a Short stops filling the page; phones are under 0.5, an upright iPad over 0.65
    private static let widestFullPage: CGFloat = 0.6

    @Environment(YouTubeAccountSession.self) private var session
    @State private var isOnScreen = false

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(model.visibleVideoIds.enumerated()), id: \.element) { index, videoId in
                    shortPage(index: index, videoId: videoId)
                        .containerRelativeFrame(.vertical)
                        .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $selectedIndex)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            // Top shade keeps the status icons, the tab's title and a pushed
            // page's back button readable over bright video.
            LinearGradient(
                colors: [Color.black.opacity(0.5), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 100)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
        // A page pushed on top, a tab switch or going back pauses the short.
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onChange(of: selectedIndex) { _, index in
            if let index, index > model.visibleVideoIds.count - 4 {
                Task { await model.loadMore(using: session.client) }
            }
        }
        .onChange(of: model.visibleVideoIds) { old, new in
            // Blocking a channel shifts the pages; stay on the same Short, or the next one still shown
            guard let index = selectedIndex, old.indices.contains(index) else { return }
            let kept = Set(new)
            if let videoId = old[index...].first(where: kept.contains),
               let newIndex = new.firstIndex(of: videoId), newIndex != index {
                selectedIndex = newIndex
            }
        }
    }

    @ViewBuilder
    private func shortPage(index: Int, videoId: String) -> some View {
        let current = selectedIndex ?? -1
        let wantsInfo = index == current || index == current + 1
        let page = ShortsPageView(
            videoId: videoId,
            model: model,
            playing: isOnScreen && selectedIndex == index,
            preload: abs((selectedIndex ?? 0) - index) <= 1,
            wantsInfo: wantsInfo
        )
        GeometryReader { pageGeo in
            if pageGeo.size.width > pageGeo.size.height * Self.widestFullPage {
                // Wider than a phone (an iPad, landscape): a centred 9:16 column, like YouTube
                page
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                page
            }
        }
    }
}

// MARK: - Short page

private struct ShortsPageView: View {
    let videoId: String
    let model: YouTubeShortsModel
    let playing: Bool
    let preload: Bool
    let wantsInfo: Bool

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager

    /// Made when the stream is ready: a default value would build a throwaway player on every re-init
    @State private var player: MpvPlayerController?
    @State private var streamModel: YouTubePlayerModel
    @State private var info: ShortInfo?
    @State private var loadedTarget: String?
    @State private var showComments = false
    @State private var settings = TopiSettings.shared
    /// From Return YouTube Dislike, when it's on.
    @State private var dislikeCount: Int?

    init(videoId: String, model: YouTubeShortsModel, playing: Bool, preload: Bool, wantsInfo: Bool) {
        self.videoId = videoId
        self.model = model
        self.playing = playing
        self.preload = preload
        self.wantsInfo = wantsInfo
        _streamModel = State(initialValue: YouTubePlayerModel(
            video: YouTubeVideo(videoId: videoId, title: "", isShort: true),
            chain: YouTubePlayerModel.shortsChain
        ))
    }

    private var stubVideo: YouTubeVideo {
        info?.video ?? YouTubeVideo(videoId: videoId, title: "", isShort: true)
    }

    var body: some View {
        ZStack {
            Color.black

            // Only the visible page shows its video; preloaded neighbours stay loaded and paused
            if playing, streamModel.streamTarget != nil, let player {
                MpvPlayerView(controller: player)
                    .allowsHitTesting(false)
            } else if streamModel.streamTarget == nil {
                placeholder
            } else {
                Color.black
            }

            // Tap toggles play/pause, like YouTube.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { togglePlayPause() }

            if playing, case .paused = player?.state {
                Image(systemName: "play.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.white.opacity(0.7))
                    .allowsHitTesting(false)
            }

            // Bottom shade keeps the meta readable.
            VStack {
                Spacer()
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.6)],
                    startPoint: UnitPoint(x: 0.5, y: 0.3),
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }

            if info != nil {
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        meta
                            .padding(.leading, 12)
                            .padding(.trailing, 72)
                            .padding(.bottom, 24)
                        Spacer()
                        rail
                            .padding(.trailing, 8)
                            .padding(.bottom, 72)
                    }
                }
            }

            if let player {
                VStack {
                    Spacer()
                    ShortsProgressBar(player: player)
                        .padding(.bottom, 4)
                }
            }
        }
        // Stream resolution is cheap now (one /player call); metadata is a
        // ~2MB /next response, so it only loads for the visible page and the
        // one ahead of it.
        .task(id: preload) {
            guard preload else { return }
            await streamModel.load(using: session.client)
        }
        .task(id: settings.returnDislikesOn && (wantsInfo || playing)) {
            guard settings.returnDislikesOn, wantsInfo || playing, dislikeCount == nil else { return }
            dislikeCount = await ReturnYouTubeDislike.dislikes(for: videoId)
        }
        .task(id: [wantsInfo, playing]) {
            guard wantsInfo else { return }
            // The reel feed usually embeds title/channel/counts, so show
            // those right away with no request.
            if info == nil {
                info = model.cachedInfo(for: videoId)
            }
            // `/next` (avatar + comments token) only for the visible page,
            // or for the next one when the feed embedded nothing for it.
            guard info?.isComplete != true, playing || info == nil else { return }
            if let full = await model.info(for: videoId, using: session.client) {
                info = full
            }
        }
        .onChange(of: playing) { _, _ in syncPlayback() }
        .onChange(of: streamModel.streamTarget) { _, _ in syncPlayback() }
        .onChange(of: player?.state) { _, state in
            if case .failed = state {
                Task { await streamModel.retry(using: session.client) }
            }
        }
        .sheet(isPresented: $showComments) {
            CommentsSheetView(videoId: videoId, commentsContinuation: info?.commentsContinuation)
                .presentationDetents([.medium, .large])
        }
    }

    private var placeholder: some View {
        ZStack {
            CachedImage(url: URL(string: "https://i.ytimg.com/vi/\(videoId)/oar2.jpg")) {
                Color(white: 0.08)
            }
            .clipped()

            if streamModel.isLoading || streamModel.streamTarget == nil {
                if let errorMessage = streamModel.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 32)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView()
                        .tint(.white)
                }
            }
        }
    }

    private func syncPlayback() {
        guard let target = streamModel.streamTarget else { return }
        let player: MpvPlayerController
        if let existing = self.player {
            player = existing
        } else {
            player = MpvPlayerController()
            self.player = player
        }
        player.setLooping(true)
        if loadedTarget != target {
            loadedTarget = target
            player.setVolumeGain(TopiSettings.shared.volumeGain(forLoudnessDb: streamModel.loudnessDb))
            if !playing {
                // Preload neighbours paused: mpv's pause flag persists across loadfile.
                player.pause()
            }
            player.play(target: target)
            if !playing {
                player.pause()
            }
        } else if playing {
            player.resume()
        } else {
            player.pause()
        }
    }

    private func togglePlayPause() {
        guard let player else { return }
        if player.state.isPlaying {
            player.pause()
        } else {
            player.resume()
        }
    }

    // MARK: - Meta (bottom-left)

    private var meta: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let channelId = info?.video.channelId, !channelId.isEmpty {
                NavigationLink(value: ChannelRoute(
                    channelId: channelId,
                    title: info?.video.channelTitle,
                    avatarURL: info?.video.channelAvatarURL
                )) {
                    channelLabel
                }
                .buttonStyle(.plain)
            } else {
                channelLabel
            }

            if let title = info?.video.title, !title.isEmpty {
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
    }

    private var channelLabel: some View {
        HStack(spacing: 8) {
            channelAvatar
                .frame(width: 32, height: 32)
                .clipShape(Circle())

            if let channel = info?.video.channelTitle, !channel.isEmpty {
                Text(channel)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var channelAvatar: some View {
        if let avatarURL = info?.video.channelAvatarURL, let url = URL(string: avatarURL) {
            CachedImage(url: url) {
                avatarFallback
            }
        } else {
            avatarFallback
        }
    }

    private var avatarFallback: some View {
        Circle()
            .fill(Color.white.opacity(0.25))
            .overlay {
                Text(String(info?.video.channelTitle?.prefix(1) ?? "?"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }

    // MARK: - Action rail (right)

    private var rail: some View {
        VStack(spacing: 0) {
            railAction(
                icon: session.isLiked(videoId) ? "hand.thumbsup.fill" : "hand.thumbsup",
                label: likeLabel,
                accessibilityLabel: session.isLiked(videoId) ? "Remove like" : "Like"
            ) {
                Task { await session.toggleLike(for: stubVideo) }
            }

            railAction(
                icon: session.isDisliked(videoId) ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                label: dislikeLabel,
                accessibilityLabel: session.isDisliked(videoId) ? "Remove dislike" : "Dislike"
            ) {
                Task { await session.toggleDislike(for: stubVideo) }
            }

            // The same icon as the fullscreen player's comments button
            railAction(
                icon: "text.bubble",
                label: info?.commentCountText ?? "Comments",
                accessibilityLabel: "Comments"
            ) {
                showComments = true
            }

            ShareLink(item: URL(string: "https://www.youtube.com/watch?v=\(videoId)")!) {
                railLabel(icon: "square.and.arrow.up", label: "Share")
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    player?.resume()
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                // The full player: a seek bar, speed, captions and the queue
                Button {
                    player?.pause()
                    playerManager.playNow(stubVideo)
                } label: {
                    Label("Open as Video", systemImage: "play.rectangle")
                }
                Button {
                    Task { await session.toggleLike(for: stubVideo) }
                } label: {
                    let liked = session.isLiked(videoId)
                    Label(liked ? "Remove Like" : "Like", systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                Section {
                    BlockChannelButton(channelId: stubVideo.channelId, name: stubVideo.channelTitle) {
                        player?.pause()
                    }
                }
            } label: {
                railLabel(icon: "ellipsis", label: "")
            }
        }
    }

    /// The like count, as on the watch page; "Like" when the creator
    /// hides it.
    private var likeLabel: String {
        guard let likes = info?.video.likeCountText, !likes.isEmpty else { return "Like" }
        return likes
    }

    /// Return YouTube Dislike's estimate, when it's on.
    private var dislikeLabel: String {
        guard settings.returnDislikesOn, let dislikeCount else { return "Dislike" }
        return ReturnYouTubeDislike.format(dislikeCount)
    }

    private func railAction(
        icon: String,
        label: String,
        accessibilityLabel: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            railLabel(icon: icon, label: label)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel ?? label)
        // A count reads as the value: "Like, 2.3K".
        .accessibilityValue(accessibilityLabel != nil && label.contains(where: \.isNumber) ? label : "")
    }

    private func railLabel(icon: String, label: String) -> some View {
        VStack(spacing: 4) {
            // The fullscreen player's glass circles, a size up for the
            // rail. Tinted and pinned to dark so they don't turn light
            // over a bright frame, which would hide the white icons.
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
                .glassEffect(.regular.tint(.black.opacity(0.65)), in: .circle)
                .environment(\.colorScheme, .dark)
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .shadow(radius: 4)
            }
        }
        .foregroundStyle(.white)
        .padding(.bottom, 16)
    }
}

// MARK: - Progress bar

private struct ShortsProgressBar: View {
    let player: MpvPlayerController

    var body: some View {
        GeometryReader { geo in
            let duration = player.durationSeconds
            let fraction = duration > 0
                ? min(max(player.positionSeconds / duration, 0), 1)
                : 0
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.white.opacity(0.24))
                Rectangle()
                    .fill(TopiTheme.accent)
                    .frame(width: geo.size.width * fraction)
            }
            .frame(height: 3)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0, geo.size.width > 0 else { return }
                        let fraction = min(max(value.location.x / geo.size.width, 0), 1)
                        player.seek(to: fraction * duration)
                    }
            )
        }
        .frame(height: 16)
        .padding(.horizontal, 0)
    }
}
