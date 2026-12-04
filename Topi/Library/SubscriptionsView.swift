//
//  SubscriptionsView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube

struct SubscriptionsView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(AppRouter.self) private var router
    @State private var model = SubscriptionsModel()

    var body: some View {
        NavigationStack(path: router.path(for: .subscriptions)) {
            content
                .navigationTitle("Subscriptions")
                .navigationBarTitleDisplayMode(.inline)
                .appDestinations()
        }
        .task(id: session.state) {
            if session.isSignedIn {
                await model.refresh(using: session)
            } else {
                model.clear()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .loading, .signingIn:
            ProgressView("Loading account…")
        case .signedOut:
            ContentUnavailableView {
                Label("Sign in for Subscriptions", systemImage: "bell.fill")
            } description: {
                Text("Sign in with your YouTube account to see uploads from channels you follow.")
            } actions: {
                Button("Sign In") {
                    session.requestSignIn()
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(.white)
            }
        case .signedIn:
            if model.isLoading && model.videos.isEmpty {
                ProgressView("Loading subscriptions…")
            } else if let errorMessage = model.errorMessage, model.videos.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load subscriptions", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refresh(using: session) }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
                    .foregroundStyle(.white)
                }
            } else if model.videos.isEmpty {
                ContentUnavailableView(
                    "No subscription videos",
                    systemImage: "bell.slash",
                    description: Text("New uploads from your subscribed channels will appear here.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        ForEach(model.videos, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                playerManager.playNow(video)
                            }
                            .onAppear {
                                if video.videoId == model.videos.last?.videoId {
                                    Task { await model.loadMore(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMore {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .background(TopiTheme.background.ignoresSafeArea())
                .refreshable {
                    await model.refresh(using: session)
                }
            }
        }
    }
}
