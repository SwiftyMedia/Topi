//
//  PlayerStatsPanel.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

/// Stats for nerds: what's playing and how well, over the video, refreshed every second until closed
struct PlayerStatsPanel: View {
    let videoId: String

    @Environment(TopiPlayerManager.self) private var playerManager

    private struct Row: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.label)
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 92, alignment: .trailing)
                        Text(row.value)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                    }
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .padding(.vertical, 8)
            .padding(.leading, 6)
            .padding(.trailing, 30)
            .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            // Taps go through to the video, all but the close button's
            .allowsHitTesting(false)
            .overlay(alignment: .topTrailing) {
                Button {
                    playerManager.isShowingStats = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Close Stats")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var rows: [Row] {
        var rows = [Row(label: "Video ID", value: videoId)]
        if playerManager.handoff.isActive {
            rows.append(Row(label: "Player", value: "AirPlay"))
        } else if let stats = playerManager.player.stats() {
            rows += mpvRows(stats)
        }
        rows.append(Row(label: "Volume", value: volume))
        return rows
    }

    private func mpvRows(_ stats: MpvStats) -> [Row] {
        var rows: [Row] = []
        if let width = stats.width, let height = stats.height {
            let fps = stats.fps.map { "@\(Int($0.rounded()))" } ?? ""
            rows.append(Row(label: "Resolution", value: "\(width)×\(height)\(fps)"))
            rows.append(Row(label: "Decoder", value: stats.hardwareDecoder.map { "Hardware (\($0))" } ?? "Software"))
        }
        let codecs = [stats.videoCodec, stats.audioCodec].compactMap { $0 }
        if !codecs.isEmpty {
            rows.append(Row(label: "Codecs", value: codecs.joined(separator: " / ")))
        }
        let bitrates = [
            stats.videoBitrate.map { "video \(Self.bits($0))" },
            stats.audioBitrate.map { "audio \(Self.bits($0))" }
        ].compactMap { $0 }
        if !bitrates.isEmpty {
            rows.append(Row(label: "Bitrate", value: bitrates.joined(separator: " · ")))
        }
        if let speed = stats.downloadSpeed {
            rows.append(Row(label: "Connection", value: Self.bits(speed * 8)))
        }
        if let buffer = stats.bufferSeconds {
            rows.append(Row(label: "Buffer", value: String(format: "%.1f s", buffer)))
        }
        if let frames = stats.frameCount, stats.width != nil {
            rows.append(Row(label: "Dropped frames", value: "\(stats.droppedFrames) of \(frames)"))
        }
        return rows
    }

    /// Steady volume's turn-down, as YouTube's own stats put it
    private var volume: String {
        guard let loudness = playerManager.streamLoudnessDb else { return "Not normalized (no loudness)" }
        let content = String(format: "loudness %+.1f dB", loudness)
        guard TopiSettings.shared.steadyVolume else { return "Not normalized · \(content)" }
        let percent = Int((VolumeNormalization.volume(forLoudnessDb: loudness) * 100).rounded())
        return "Normalized \(percent)% · \(content)"
    }

    private static func bits(_ perSecond: Double) -> String {
        perSecond >= 1_000_000
            ? String(format: "%.1f Mbps", perSecond / 1_000_000)
            : String(format: "%.0f kbps", perSecond / 1000)
    }
}
