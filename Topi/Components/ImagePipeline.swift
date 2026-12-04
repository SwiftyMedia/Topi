//
//  ImagePipeline.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import OSLog
import SwiftUI
import UIKit

/// Loads web pictures (thumbnails, channel pictures) and keeps them in
/// memory. Unlike `AsyncImage`, a download isn't dropped when its view goes
/// away mid-load (rows recycled while scrolling, a list re-rendering), so
/// the picture is there the next time instead of a blank placeholder. A
/// failed download is tried once more.
@MainActor
final class ImagePipeline {
    static let shared = ImagePipeline()

    private let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 150 * 1024 * 1024
        return cache
    }()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    /// Pictures also stay on disk between launches.
    nonisolated private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: configuration)
    }()

    func cachedImage(for url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = cachedImage(for: url) { return cached }
        if let task = inFlight[url] { return await task.value }

        let task = Task.detached(priority: .userInitiated) { await Self.download(url) }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            let pixels = image.size.width * image.size.height * image.scale * image.scale
            memory.setObject(image, forKey: url as NSURL, cost: Int(pixels * 4))
        }
        return image
    }

    nonisolated private static func download(_ url: URL) async -> UIImage? {
        for attempt in 0..<2 {
            do {
                let (data, response) = try await session.data(from: url)
                if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                    return nil
                }
                // Decode here, off the main thread, so scrolling stays smooth.
                return await UIImage(data: data)?.byPreparingForDisplay()
            } catch {
                if attempt == 0 {
                    try? await Task.sleep(for: .milliseconds(600))
                } else {
                    TopiLog.player.debug("Image load failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        return nil
    }
}

/// A web picture from `ImagePipeline`, fading in over `placeholder`.
struct CachedImage<Placeholder: View>: View {
    let url: URL?
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        ZStack {
            if let image = currentImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url, ImagePipeline.shared.cachedImage(for: url) == nil else { return }
            guard let image = await ImagePipeline.shared.image(for: url) else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                loaded = (url, image)
            }
        }
    }

    private var currentImage: UIImage? {
        guard let url else { return nil }
        if let loaded, loaded.url == url { return loaded.image }
        return ImagePipeline.shared.cachedImage(for: url)
    }
}
