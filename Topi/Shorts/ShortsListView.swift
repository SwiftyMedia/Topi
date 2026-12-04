//
//  ShortsListView.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// A Shorts pager over a given list (a channel's Shorts tab), starting at
/// the one that was tapped.
struct ShortsListView: View {
    @State private var model: YouTubeShortsModel
    @State private var selectedIndex: Int?

    @Environment(TopiPlayerManager.self) private var playerManager

    init(videos: [YouTubeVideo], startIndex: Int) {
        _model = State(initialValue: YouTubeShortsModel(videos: videos))
        _selectedIndex = State(initialValue: startIndex)
    }

    var body: some View {
        // The system back button over a see-through bar: a hidden bar loses
        // swipe-back, and can't be hidden over an active search anyway.
        ShortsPager(model: model, selectedIndex: $selectedIndex) { EmptyView() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        .onAppear {
            playerManager.pauseForExternalPlayback()
            TopiOrientation.setPortrait()
        }
    }
}
