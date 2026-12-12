//
//  PlaylistEditing.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import SwiftUI
import SwiftyTube

/// The text a playlist's edit menu asks for
enum PlaylistTextEdit: Equatable {
    case name
    case description

    var title: String {
        switch self {
        case .name: "Rename Playlist"
        case .description: "Edit Description"
        }
    }

    var placeholder: String {
        switch self {
        case .name: "Title"
        case .description: "Description"
        }
    }
}

/// Your playlist's loaded videos in an editing list: drag to reorder, swipe or tap minus to remove
struct PlaylistVideosEditor: View {
    let model: PlaylistModel

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.videos, id: \.videoId) { video in
                    HStack(spacing: 12) {
                        CachedImage(url: video.thumbnailURL.flatMap(URL.init(string:))) {
                            TopiTheme.chip
                        }
                        .aspectRatio(16 / 9, contentMode: .fill)
                        .frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(video.title)
                                .font(.subheadline)
                                .lineLimit(2)
                            if let channel = video.channelTitle {
                                Text(channel)
                                    .font(.caption)
                                    .foregroundStyle(TopiTheme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .onMove(perform: moveAction)
                .onDelete(perform: remove)

                // A page holds 100 videos; fewer means the whole playlist is here
                if model.continuation != nil, model.videos.count >= 100 {
                    Text("Only videos loaded so far are listed. Scroll the playlist further to edit the rest.")
                        .font(.footnote)
                        .foregroundStyle(TopiTheme.textSecondary)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Videos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Dragging only where YouTube lets the playlist be reordered
    private var moveAction: ((IndexSet, Int) -> Void)? {
        guard model.access.canReorder else { return nil }
        return { move(from: $0, to: $1) }
    }

    private func move(from source: IndexSet, to destination: Int) {
        Task {
            if await !model.move(fromOffsets: source, toOffset: destination, using: session) {
                ToastCenter.shared.show("The video couldn’t be moved")
            }
        }
    }

    private func remove(at offsets: IndexSet) {
        Task {
            if await !model.remove(atOffsets: offsets, using: session) {
                ToastCenter.shared.show("The video couldn’t be removed")
            }
        }
    }
}
