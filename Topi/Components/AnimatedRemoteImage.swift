//
//  AnimatedRemoteImage.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import ImageIO
import Nuke
import SwiftUI
import UIKit

/// An image from the web that loops if animated (GIF, animated WebP, APNG); ImageIO decodes the frames
struct AnimatedRemoteImage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> AnimatedImageView {
        AnimatedImageView()
    }

    func updateUIView(_ view: AnimatedImageView, context: Context) {
        view.load(url)
    }
}

final class AnimatedImageView: UIImageView {
    private var url: URL?
    private var loadTask: Task<Void, Never>?
    /// Bumped to stop the frames of an earlier image
    private var generation = 0

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        // Let SwiftUI's frame decide the size, not the picture
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func load(_ url: URL) {
        guard url != self.url else { return }
        self.url = url
        generation += 1
        loadTask?.cancel()
        image = nil
        loadTask = Task { [weak self] in
            // Through Nuke's pipeline for its disk cache
            guard let (data, _) = try? await ImagePipeline.shared.data(for: ImageRequest(url: url)),
                  !Task.isCancelled else { return }
            self?.play(data)
        }
    }

    private func play(_ data: Data) {
        let current = generation
        let status = CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, frame, stop in
            // ImageIO calls back on the main queue
            MainActor.assumeIsolated {
                // Gone, or showing another image
                guard let self, self.generation == current else {
                    stop.pointee = true
                    return
                }
                self.image = UIImage(cgImage: frame)
            }
        }
        // Not an image ImageIO can animate: show it still
        if status != noErr {
            image = UIImage(data: data)
        }
    }
}
