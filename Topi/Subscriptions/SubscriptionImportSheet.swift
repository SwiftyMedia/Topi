//
//  SubscriptionImportSheet.swift
//  Topi
//
//  Created by 686udjie on 11/12/2026.
//

import SwiftUI
import SwiftyTube

/// Reviews channels read from a file, then subscribes to the chosen ones one at a time
struct SubscriptionImportSheet: View {
    let channels: [TransferredChannel]

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var confirming = false
    @State private var progress: Progress?
    @State private var importTask: Task<Void, Never>?

    /// Spacing between subscribes, so a long list doesn't trip YouTube's rate limit
    private static let pause: Duration = .milliseconds(800)

    private struct Progress {
        var done = 0
        var total: Int
        var failed: [TransferredChannel] = []
        var finished = false
    }

    private var newChannels: [TransferredChannel] {
        channels.filter { !session.isSubscribed($0.id) }
    }

    private var alreadySubscribed: Int {
        channels.count - newChannels.count
    }

    var body: some View {
        NavigationStack {
            Group {
                if let progress {
                    progressView(progress)
                } else if newChannels.isEmpty {
                    TopiMessageView(
                        title: channels.isEmpty ? "No channels found" : "Already subscribed",
                        systemImage: channels.isEmpty ? "doc.questionmark" : "checkmark.circle",
                        message: channels.isEmpty
                            ? "This file has no YouTube channel links. Try a Google Takeout subscriptions.csv, or a NewPipe or FreeTube export."
                            : "You already subscribe to all \(channels.count) channels in this file."
                    )
                } else {
                    review
                }
            }
            .background(TopiTheme.background.ignoresSafeArea())
            .navigationTitle("Import Subscriptions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(isImporting)
        .onAppear { selected = Set(newChannels.map(\.id)) }
        .onDisappear { importTask?.cancel() }
        .alert("Subscribe to \(selected.count) channels?", isPresented: $confirming) {
            Button("Subscribe") { startImport() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This subscribes your YouTube account, \(session.account?.name ?? "signed in here"), to each channel.")
        }
    }

    private var isImporting: Bool {
        progress.map { !$0.finished } ?? false
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if isImporting {
                Button("Stop") { importTask?.cancel() }
            } else {
                Button(progress == nil ? "Cancel" : "Done") { dismiss() }
            }
        }
        if progress == nil, !newChannels.isEmpty {
            ToolbarItem(placement: .confirmationAction) {
                Button("Subscribe") { confirming = true }
                    .disabled(selected.isEmpty)
            }
        }
    }

    private var review: some View {
        List {
            Section {
                ForEach(newChannels) { channel in
                    Button {
                        if selected.contains(channel.id) {
                            selected.remove(channel.id)
                        } else {
                            selected.insert(channel.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selected.contains(channel.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected.contains(channel.id) ? TopiTheme.accent : TopiTheme.textSecondary)
                            channelLabel(channel)
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                HStack {
                    Text("\(newChannels.count) new")
                    Spacer()
                    Button(selected.count == newChannels.count ? "Select None" : "Select All") {
                        selected = selected.count == newChannels.count ? [] : Set(newChannels.map(\.id))
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                }
            } footer: {
                if alreadySubscribed > 0 {
                    Text("\(alreadySubscribed) channels in the file are already in your subscriptions.")
                }
            }
            .listRowBackground(TopiTheme.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func channelLabel(_ channel: TransferredChannel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(channel.title ?? "Unnamed channel")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(channel.id)
                .font(.caption.monospaced())
                .foregroundStyle(TopiTheme.textSecondary)
                .lineLimit(1)
        }
    }

    private func progressView(_ progress: Progress) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(progress.finished
                        ? "Subscribed to \(progress.done - progress.failed.count) of \(progress.total)"
                        : "Subscribing… \(progress.done) of \(progress.total)")
                        .font(.headline)
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(TopiTheme.surface)

            if !progress.failed.isEmpty {
                Section {
                    ForEach(progress.failed) { channelLabel($0) }
                } header: {
                    Text("Couldn’t subscribe")
                } footer: {
                    if progress.finished {
                        Button("Try These Again") { startImport(only: progress.failed) }
                    }
                }
                .listRowBackground(TopiTheme.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func startImport(only retry: [TransferredChannel]? = nil) {
        let queue = retry ?? newChannels.filter { selected.contains($0.id) }
        guard !queue.isEmpty else { return }
        progress = Progress(total: queue.count)
        importTask = Task {
            for (index, channel) in queue.enumerated() {
                if Task.isCancelled { break }
                if index > 0 {
                    try? await Task.sleep(for: Self.pause)
                    if Task.isCancelled { break }
                }
                let ok = await session.subscribe(to: channel.id, details: ChannelSubscriptionInfo(title: channel.title))
                progress?.done += 1
                if !ok { progress?.failed.append(channel) }
            }
            // A stop counts the rest as not done
            if let current = progress, current.done < current.total {
                progress?.total = current.done
            }
            progress?.finished = true
            await SubscribedChannelsModel.shared.reload(using: session)
        }
    }
}
