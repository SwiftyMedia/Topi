//
//  SubscriptionGroupEditor.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

/// Names a group and picks its channels from your subscriptions; an existing group can be deleted here
struct SubscriptionGroupEditor: View {
    enum Target: Identifiable {
        /// A new group, starting with these channels
        case new(channelIds: [String])
        case existing(UUID)

        var id: String {
            switch self {
            case .new: return "new"
            case .existing(let id): return id.uuidString
            }
        }
    }

    let target: Target

    @Environment(\.dismiss) private var dismiss
    @Environment(YouTubeAccountSession.self) private var session
    @State private var name = ""
    @State private var selected: Set<String> = []
    @State private var search = ""
    @State private var isConfirmingDelete = false
    @State private var didSetUp = false
    @FocusState private var isNameFocused: Bool

    private var model: SubscribedChannelsModel { .shared }

    private var existingId: UUID? {
        if case .existing(let id) = target { return id }
        return nil
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty {
                    Section {
                        TextField("Group name", text: $name)
                            .focused($isNameFocused)
                            .submitLabel(.done)
                    }
                }

                Section {
                    if model.channels.isEmpty, model.isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else if model.channels.isEmpty, let error = model.errorMessage {
                        Text(error)
                            .foregroundStyle(TopiTheme.textSecondary)
                    }
                    ForEach(filteredChannels, id: \.channelId) { channel in
                        channelRow(channel)
                    }
                } header: {
                    Text(selected.isEmpty ? "Channels" : "Channels · \(selected.count) picked")
                }

                if existingId != nil, search.isEmpty {
                    Section {
                        Button("Delete Group", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search channels")
            .navigationTitle(existingId == nil ? "New Group" : "Edit Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(trimmedName.isEmpty)
                }
            }
            .confirmationDialog("Delete “\(trimmedName)”?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Group", role: .destructive) {
                    if let existingId {
                        SubscriptionGroups.shared.delete(id: existingId)
                    }
                    dismiss()
                }
            } message: {
                Text("Its channels stay subscribed.")
            }
            .task {
                setUp()
                await model.loadIfNeeded(using: session)
            }
        }
    }

    private var filteredChannels: [YouTubeChannel] {
        model.channels(matching: search)
    }

    private func channelRow(_ channel: YouTubeChannel) -> some View {
        let channelId = channel.channelId ?? ""
        let isPicked = selected.contains(channelId)
        return Button {
            if isPicked {
                selected.remove(channelId)
            } else {
                selected.insert(channelId)
            }
        } label: {
            HStack(spacing: 12) {
                AvatarView(urlString: channel.thumbnailURL, size: 32)
                Text(channel.title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isPicked ? TopiTheme.accent : TopiTheme.textTertiary)
                    .font(.system(size: 20))
            }
        }
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func setUp() {
        guard !didSetUp else { return }
        didSetUp = true
        switch target {
        case .new(let channelIds):
            selected = Set(channelIds)
            isNameFocused = true
        case .existing(let id):
            guard let group = SubscriptionGroups.shared.group(id: id) else { return }
            name = group.name
            selected = Set(group.channelIds)
        }
    }

    /// Channels picked before but missing from the list now stay in the group
    private func save() {
        let channelIds = selected.sorted()
        if let existingId, var group = SubscriptionGroups.shared.group(id: existingId) {
            group.name = trimmedName
            group.channelIds = channelIds
            SubscriptionGroups.shared.update(group)
        } else {
            SubscriptionGroups.shared.add(name: trimmedName, channelIds: channelIds)
        }
        dismiss()
    }
}
