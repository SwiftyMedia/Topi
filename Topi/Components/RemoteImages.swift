//
//  RemoteImages.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import Nuke
import NukeUI
import SwiftUI
import SwiftyTube
import UIKit

/// Web pictures (thumbnails, channel pictures, chat stickers) load through
/// Nuke: decoded images in memory, the downloaded files on disk between
/// launches, and one download per picture however many views ask for it.
enum TopiImages {
    private static let diskCacheName = "com.topi.images"
    private static let legacyCacheClearedKey = "topi.images.legacyCacheCleared"

    /// Sets up the shared pipeline. Call once, before any picture loads.
    static func configure() {
        let configuration = ImagePipeline.Configuration.withDataCache(
            name: diskCacheName,
            sizeLimit: 300 * 1024 * 1024
        )
        ImagePipeline.shared = ImagePipeline(configuration: configuration)
        clearLegacyCacheOnce()
    }

    /// Fetches pictures into the disk cache ahead of time, a couple at a
    /// time and at low priority, so feeds show them as soon as they scroll in.
    static let prefetcher = ImagePrefetcher(destination: .diskCache)

    /// The thumbnails and channel pictures of a page of feed videos.
    static func prefetch(feedImages videos: [YouTubeVideo]) {
        let urls = videos.flatMap { [$0.thumbnailURL, $0.channelAvatarURL] }
            .compactMap { $0.flatMap(URL.init(string:)) }
        guard !urls.isEmpty else { return }
        prefetcher.startPrefetching(with: urls)
    }

    /// Pictures needed soon, like a video's seek preview sheets
    static func prefetch(_ urls: [URL]) {
        prefetcher.startPrefetching(with: urls)
    }

    static func image(for url: URL) async -> UIImage? {
        try? await ImagePipeline.shared.image(for: url)
    }

    /// Bytes the saved pictures take on disk. Reads the disk, so it runs
    /// off the main thread.
    static func diskUsage() async -> Int {
        let cache = ImagePipeline.shared.configuration.dataCache as? DataCache
        return await Task.detached(priority: .utility) {
            cache?.totalSize ?? 0
        }.value
    }

    /// Forgets every saved picture, in memory and on disk.
    static func clear() {
        ImagePipeline.shared.cache.removeAll()
    }

    /// Before Nuke, pictures went into the app's default `URLCache`. That
    /// space is reclaimed once.
    private static func clearLegacyCacheOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: legacyCacheClearedKey) else { return }
        URLCache.shared.removeAllCachedResponses()
        defaults.set(true, forKey: legacyCacheClearedKey)
    }
}

/// A web picture from Nuke, fading in over `placeholder`. A download keeps
/// going (at lower priority) when its view scrolls away, so the picture is
/// ready if it comes back.
struct CachedImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    var body: some View {
        LazyImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { state in
            if let image = state.image {
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .onDisappear(.lowerPriority)
    }
}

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
