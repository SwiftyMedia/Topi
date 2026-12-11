//
//  AllSubscriptionsView.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

/// Every channel you subscribe to, A–Z and searchable, under your groups; hold one to group it
struct AllSubscriptionsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @State private var search = ""
    @State private var editorTarget: SubscriptionGroupEditor.Target?

    private var model: SubscribedChannelsModel { .shared }
    private var groups: SubscriptionGroups { .shared }

    var body: some View {
        content
            .background(TopiTheme.background.ignoresSafeArea())
            .navigationTitle("All Subscriptions")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search subscriptions")
            .task { await model.loadIfNeeded(using: session) }
            .sheet(item: $editorTarget) { target in
                SubscriptionGroupEditor(target: target)
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.channels.isEmpty, model.isLoading {
            TopiLoadingView()
        } else if model.channels.isEmpty, let error = model.errorMessage {
            TopiMessageView(
                title: "Couldn’t load subscriptions",
                systemImage: "wifi.exclamationmark",
                message: error,
                actionTitle: "Try Again"
            ) {
                Task { await model.reload(using: session) }
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if search.isEmpty {
                Section {
                    ForEach(groups.groups) { group in
                        Button {
                            editorTarget = .existing(group.id)
                        } label: {
                            HStack {
                                Label(group.name, systemImage: "folder")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(group.channelIds.count)")
                                    .foregroundStyle(TopiTheme.textSecondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                    Button {
                        editorTarget = .new(channelIds: [])
                    } label: {
                        Label("New Group", systemImage: "plus")
                    }
                } header: {
                    Text("Groups")
                } footer: {
                    Text("Groups filter your Subscriptions feed. They’re kept on this device.")
                }
                .listRowBackground(TopiTheme.surface)
            }

            Section {
                ForEach(filteredChannels, id: \.channelId) { channel in
                    channelRow(channel)
                }
            } header: {
                if model.didLoad {
                    Text(search.isEmpty ? "\(model.channels.count) channels" : "Results")
                }
            }
            .listRowBackground(TopiTheme.background)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await model.reload(using: session) }
        .overlay {
            if !search.isEmpty, filteredChannels.isEmpty, model.didLoad {
                ContentUnavailableView.search(text: search)
            }
        }
    }

    private var filteredChannels: [YouTubeChannel] {
        model.channels(matching: search)
    }

    private func channelRow(_ channel: YouTubeChannel) -> some View {
        let channelId = channel.channelId ?? ""
        return NavigationLink(value: ChannelRoute(channelId: channelId, title: channel.title, avatarURL: channel.thumbnailURL)) {
            HStack(spacing: 12) {
                AvatarView(urlString: channel.thumbnailURL, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.title)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                    if let subtitle = subtitle(for: channel) {
                        Text(subtitle)
                            .font(.topiMeta)
                            .foregroundStyle(TopiTheme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .contextMenu {
            Menu {
                ForEach(groups.groups) { group in
                    Button {
                        groups.toggle(channelId: channelId, in: group.id)
                    } label: {
                        if group.channelIds.contains(channelId) {
                            Label(group.name, systemImage: "checkmark")
                        } else {
                            Text(group.name)
                        }
                    }
                }
                Button {
                    editorTarget = .new(channelIds: [channelId])
                } label: {
                    Label("New Group…", systemImage: "plus")
                }
            } label: {
                Label("Add to Group", systemImage: "folder.badge.plus")
            }
        }
    }

    /// "@handle · 1.2M subscribers"
    private func subtitle(for channel: YouTubeChannel) -> String? {
        let parts = [channel.handle.map { ChannelHandle.display($0) }, channel.subscriberCountText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
