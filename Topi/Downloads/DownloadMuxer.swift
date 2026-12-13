//
//  DownloadMuxer.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import AVFoundation
import ffmpegkit
import Foundation
import os
import SwiftyTube

/// Joins the fetched video and audio into one file with FFmpegKit, then checks it plays
nonisolated enum DownloadMuxer {
    /// The fetched parts: `video` nil saves an .m4a of `audio` with `cover` as its artwork
    struct Parts: Sendable {
        let video: URL?
        let audio: URL?
        /// Opus is turned into AAC, so every player opens the file
        let audioIsAAC: Bool
        let cover: URL?
        /// Goes in as a subtitle track that the Photos app and other players show
        var captions: DownloadCaptions.Fetched?
        let duration: Double?
    }

    enum MuxError: LocalizedError {
        case failed
        case incomplete

        var errorDescription: String? {
            switch self {
            case .failed: return "The video couldn’t be saved."
            case .incomplete: return "The saved file was incomplete."
            }
        }
    }

    /// Writes `parts` to `output`, tagged with the video's title, channel and link
    static func mux(_ parts: Parts, of video: YouTubeVideo, to output: URL, onFraction: @escaping @Sendable (Double) -> Void) async throws {
        var inputs: [URL] = []
        var maps: [String] = []
        func add(_ file: URL?, _ streams: [String]) {
            guard let file else { return }
            maps += streams.flatMap { ["-map", "\(inputs.count):\($0)"] }
            inputs.append(file)
        }
        // A single file that already has both gives its sound too
        add(parts.video, parts.audio == nil ? ["v:0", "a:0?"] : ["v:0"])
        add(parts.audio, ["a:0"])
        if parts.video == nil, let cover = parts.cover {
            add(cover, ["v:0"])
            maps += ["-disposition:v:0", "attached_pic"]
        }
        add(parts.captions?.file, ["0"])

        var args = ["-y", "-hide_banner"] + inputs.flatMap { ["-i", $0.path] } + maps
        args += ["-c:v", "copy"] + (parts.audioIsAAC ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "160k"])
        if let captions = parts.captions {
            let title = captions.track.title
            args += ["-c:s", "mov_text", "-metadata:s:s:0", "handler_name=\(title)", "-metadata:s:s:0", "title=\(title)"]
            if let language = captions.isoLanguage {
                args += ["-metadata:s:s:0", "language=\(language)"]
            }
        }
        args += ["-metadata", "title=\(video.title)", "-metadata", "comment=https://www.youtube.com/watch?v=\(video.videoId)"]
        if let channel = video.channelTitle, !channel.isEmpty {
            args += ["-metadata", "artist=\(channel)"]
        }
        args += ["-movflags", "+faststart", output.path]

        onFraction(0)
        try await run(args, duration: parts.duration, onFraction: onFraction)
        try await validate(output, expectedDuration: parts.duration)
    }

    /// The saved video's height ("720p"), for the Downloads list
    static func videoHeight(of file: URL) async -> Int? {
        let asset = AVURLAsset(url: file)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize) else { return nil }
        let height = Int(min(abs(size.width), abs(size.height)).rounded())
        return height > 0 ? height : nil
    }

    /// Something opens it and it lasts about as long as the video: a cut-off fetch or merge is not marked done
    private static func validate(_ file: URL, expectedDuration: Double?) async throws {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0, let duration = try? await AVURLAsset(url: file).load(.duration).seconds, duration.isFinite, duration > 0 else {
            throw MuxError.incomplete
        }
        if let expectedDuration, expectedDuration > 10, duration < expectedDuration * 0.95 {
            TopiLog.downloads.error("Saved \(duration)s of \(expectedDuration)s")
            throw MuxError.incomplete
        }
    }

    private static func run(_ arguments: [String], duration: Double?, onFraction: @escaping @Sendable (Double) -> Void) async throws {
        // The running session, so cancelling the download stops it
        let sessionId = OSAllocatedUnfairLock<Int?>(initialState: nil)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let session = FFmpegKit.execute(
                    withArgumentsAsync: arguments,
                    withCompleteCallback: { session in
                        let code = session?.getReturnCode()
                        if ReturnCode.isSuccess(code) {
                            continuation.resume()
                        } else if ReturnCode.isCancel(code) {
                            continuation.resume(throwing: CancellationError())
                        } else {
                            TopiLog.downloads.error("FFmpeg failed: \(session?.getOutput() ?? "no output", privacy: .public)")
                            continuation.resume(throwing: MuxError.failed)
                        }
                    },
                    withLogCallback: nil,
                    withStatisticsCallback: { statistics in
                        guard let statistics, let duration, duration > 0 else { return }
                        onFraction(min(max(statistics.getTime() / 1000 / duration, 0), 1))
                    }
                )
                let id = session?.getId()
                sessionId.withLock { $0 = id }
            }
        } onCancel: {
            if let id = sessionId.withLock({ $0 }) {
                FFmpegKit.cancel(id)
            }
        }
    }
}
