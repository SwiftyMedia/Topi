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
    @Environment(\.dismiss) private var dismiss

    init(videos: [YouTubeVideo], startIndex: Int) {
        _model = State(initialValue: YouTubeShortsModel(videos: videos))
        _selectedIndex = State(initialValue: startIndex)
    }

    var body: some View {
        ShortsPager(model: model, selectedIndex: $selectedIndex) {
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.3), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .padding(.leading, TopiTheme.pagePadding)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            playerManager.pauseForExternalPlayback()
            TopiOrientation.setPortrait()
        }
    }
}
