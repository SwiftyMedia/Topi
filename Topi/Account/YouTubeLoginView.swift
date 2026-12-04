//
//  YouTubeLoginView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct YouTubeLoginView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @State private var model = YouTubeLoginModel()

    var body: some View {
        NavigationStack(path: router.path(for: .home)) {
            VStack(spacing: 0) {
                // Same header style as Trop's TabHeaderView: large bold
                // title with the account button on the right.
                HStack(alignment: .center) {
                    Text("Home")
                        .font(.largeTitle)
                        .fontWeight(.bold)

                    Spacer()

                    accountAvatarButton
                }
                .padding(.horizontal)
                .padding(.vertical, 8)

                homeView
            }
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations()
        }
        .task(id: session.state) {
            switch session.state {
            case .signedOut, .signedIn:
                await model.refreshHome(using: session)
            case .loading, .signingIn:
                break
            }
        }
    }

    private var accountAvatarButton: some View {
        Button {
            session.isShowingAccountSheet = true
        } label: {
            accountAvatar
                .frame(width: 28, height: 28)
                .clipShape(Circle())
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
            .fill(Color(.systemGray4))
            .overlay {
                Text("T")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
            }
    }

    @ViewBuilder
    private var homeView: some View {
        switch session.state {
        case .loading, .signingIn:
            ProgressView("Loading YouTube…")
                .frame(maxHeight: .infinity)
        case .signedOut, .signedIn:
            if model.isLoadingRecommendations && model.recommendations.isEmpty {
                ProgressView("Loading recommendations…")
                    .frame(maxHeight: .infinity)
            } else if let recommendationError = model.recommendationError,
                      model.recommendations.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load recommendations", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(recommendationError)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refreshHome(using: session) }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        ForEach(model.recommendations, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                playerManager.playNow(video)
                            }
                            .onAppear {
                                if video.videoId == model.recommendations.last?.videoId {
                                    Task { await model.loadMoreHome(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMoreRecommendations {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .background(TopiTheme.background.ignoresSafeArea())
                .refreshable {
                    await model.refreshHome(using: session)
                }
            }
        }
    }
}