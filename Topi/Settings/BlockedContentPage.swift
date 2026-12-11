//
//  BlockedContentPage.swift
//  Topi
//
//  Created by 686udjie on 09/12/2026.
//

import SwiftUI

/// Blocked channels and words; add words here, block channels elsewhere, swipe to unblock
struct BlockedContentPage: View {
    @State private var filter = ContentFilter.shared
    @State private var newKeyword = ""
    @FocusState private var isAddingKeyword: Bool

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a word or phrase", text: $newKeyword)
                        .focused($isAddingKeyword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(addKeyword)
                    if !newKeyword.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button("Add", action: addKeyword)
                            .fontWeight(.semibold)
                    }
                }
                ForEach(filter.keywords, id: \.self) { keyword in
                    Text(keyword)
                }
                .onDelete { offsets in
                    for keyword in offsets.map({ filter.keywords[$0] }) {
                        filter.removeKeyword(keyword)
                    }
                }
            } header: {
                Text("Words")
            } footer: {
                Text("Videos with these words in their title are hidden. Matches whole words, ignoring case and accents.")
            }

            Section {
                if filter.channels.isEmpty {
                    Text("No blocked channels")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filter.channels) { channel in
                        Text(channel.name)
                    }
                    .onDelete { offsets in
                        for id in offsets.map({ filter.channels[$0].id }) {
                            filter.unblock(channelId: id)
                        }
                    }
                }
            } header: {
                Text("Channels")
            } footer: {
                Text(
                    "Block a channel from a video's ⋯ menu, a Short's menu or the channel's page. "
                        + "Swipe left to unblock."
                )
            }
        }
        .navigationTitle("Blocked")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !filter.isEmpty {
                EditButton()
            }
        }
    }

    private func addKeyword() {
        if filter.addKeyword(newKeyword) {
            TopiHaptics.selection()
        }
        newKeyword = ""
        isAddingKeyword = true
    }
}
