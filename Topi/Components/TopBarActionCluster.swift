//
//  TopBarActionCluster.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

/// Home tab wordmark: plain bold title, like YouTube's top bar.
struct TopiWordmark: View {
    var body: some View {
        Text("Home")
            .font(.system(size: 19, weight: .bold))
            .tracking(-0.8)
            .accessibilityLabel("Home")
    }
}

struct TopBarActionCluster: View {
    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink {
                YouTubeSearchView()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 34, height: 34)
            }
            .glassEffect(.regular.interactive(), in: .circle)

            Button {
                session.isShowingAccountSheet = true
            } label: {
                accountAvatar
                    .frame(width: 34, height: 34)
                    .clipShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var accountAvatar: some View {
        if case .signedIn(let account) = session.state,
           let thumbnailUrl = account.thumbnailUrl,
           let url = URL(string: thumbnailUrl) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    fallbackAvatar
                }
            }
        } else {
            fallbackAvatar
        }
    }

    private var fallbackAvatar: some View {
        Circle()
            .fill(TopiTheme.chip)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(TopiTheme.textSecondary)
            }
    }
}
