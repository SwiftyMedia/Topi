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
    @State private var model = YouTubeLoginModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    TopiWordmark()
                    Spacer()
                    TopBarActionCluster()
                }
                .padding(.horizontal, TopiTheme.pagePadding)
                .padding(.vertical, 8)

                homeView
            }
            .toolbar(.hidden, for: .navigationBar)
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
