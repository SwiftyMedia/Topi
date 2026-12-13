//
//  DownloadsView.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import SwiftUI
import SwiftyTube

/// The library's Downloads: what's still downloading (with why it waits, and Try Again), then the saved videos
struct DownloadsView: View {
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var downloads = TopiDownloads.shared
    @State private var isConfirmingDeleteAll = false

    var body: some View {
        Group {
            if downloads.items.isEmpty {
                ContentUnavailableView {
                    Label("No downloads", systemImage: "arrow.down.circle")
                } description: {
                    Text("Tap Download under a video, or on a playlist, to watch without a connection.")
                }
            } else {
                list
            }
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !downloads.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { actions }
            }
        }
        .confirmsDeletingAllDownloads($isConfirmingDeleteAll)
    }

    private var list: some View {
        let pending = downloads.pendingItems.sorted(by: DownloadItem.queuedBefore)
        let finished = downloads.finishedItems
        return List {
            if !pending.isEmpty {
                Section {
                    ForEach(pending) { item in
                        DownloadRow(item: item, video: downloads.displayVideo(for: item))
                            .contextMenu {
                                if case .failed = downloads.status(for: item.id) {
                                    Button("Try Again", systemImage: "arrow.clockwise") { downloads.retry(item.id) }
                                }
                                Button("Cancel Download", systemImage: "xmark", role: .destructive) { downloads.remove([item.id]) }
                            }
                    }
                    .onDelete { offsets in downloads.remove(offsets.map { pending[$0].id }) }
                } header: {
                    Text(pending.count == 1 ? "1 to download" : "\(pending.count) to download")
                }
            }

            if !finished.isEmpty {
                Section {
                    ForEach(finished) { item in
                        Button {
                            playerManager.playNow(item.video)
                        } label: {
                            DownloadRow(item: item, video: downloads.displayVideo(for: item))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete Download", systemImage: "trash", role: .destructive) { downloads.remove([item.id]) }
                        }
                    }
                    .onDelete { offsets in downloads.remove(offsets.map { finished[$0].id }) }
                } header: {
                    Text(downloads.summary)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var actions: some View {
        Menu {
            if downloads.pendingItems.contains(where: { $0.failure != nil }) {
                Button("Try Failed Again", systemImage: "arrow.clockwise") { downloads.retry() }
            }
            Button("Delete Watched", systemImage: "eye") { downloads.deleteWatched() }
                .disabled(downloads.watchedItems.isEmpty)
            Divider()
            Button("Delete All", systemImage: "trash", role: .destructive) { isConfirmingDeleteAll = true }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }
}

extension View {
    /// Asks before deleting every download, including any still downloading
    func confirmsDeletingAllDownloads(_ isPresented: Binding<Bool>) -> some View {
        confirmationDialog("Delete all downloads?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Delete All Downloads", role: .destructive) {
                TopiDownloads.shared.remove(TopiDownloads.shared.items.map(\.id))
            }
        } message: {
            Text("This removes \(TopiDownloads.shared.items.count) downloads from this device, including any still downloading.")
        }
    }
}

/// A download: thumbnail, title, then its quality and size, or its progress
private struct DownloadRow: View {
    let item: DownloadItem
    let video: YouTubeVideo

    @State private var downloads = TopiDownloads.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VideoThumbnailImage(video: video)
                .frame(width: 128, height: 72)
                .overlay(alignment: .bottom) {
                    if item.isFinished {
                        WatchProgressBar(videoId: item.id, durationSeconds: item.video.durationSeconds, youTubePercent: nil)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: TopiTheme.smallThumbRadius, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if let badge = video.badgeText {
                        DurationBadge(text: badge, isLive: false)
                            .padding(4)
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                VideoTitleText(video: video)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                detail
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var detail: some View {
        switch downloads.status(for: item.id) {
        case .downloading(let fraction):
            ProgressView(value: fraction)
                .tint(TopiTheme.accent)
            Text(fraction, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(TopiTheme.textSecondary)
        case .waiting(let reason):
            meta(reason)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
        case .finished, .none:
            if let channel = item.video.channelTitle, !channel.isEmpty {
                meta(channel)
            }
            // On its own line, so a long channel name doesn't push it out of sight
            meta([item.qualityLabel, dubName, item.captions == nil ? nil : "CC", item.bytes.map { $0.formatted(.byteCount(style: .file)) }]
                .compactMap { $0 }
                .joined(separator: " · "))
        }
    }

    /// "Spanish" for a dub; nothing for the original audio
    private var dubName: String? {
        item.audioLanguage.flatMap { Locale.current.localizedString(forIdentifier: $0) }
    }

    private func meta(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(TopiTheme.textSecondary)
            .lineLimit(1)
    }
}
