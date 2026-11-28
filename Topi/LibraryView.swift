import SwiftUI
import SwiftyTube

struct HistoryListView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Bindable var model: LibraryModel
    let onPlayVideo: (YouTubeVideo) -> Void

    var body: some View {
        let items = model.mergedHistory(local: session.localHistory)
        Group {
            if model.isLoadingHistory && items.isEmpty {
                ProgressView("Loading watch history…")
                    .frame(maxHeight: .infinity)
            } else if let error = model.historyError, items.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load history", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refreshHistory(using: session) }
                    }
                }
            } else if items.isEmpty {
                ContentUnavailableView {
                    Label("No watch history", systemImage: "clock")
                } description: {
                    Text(session.isSignedIn
                         ? "Videos you watch will appear here."
                         : "Videos you watch in Topi appear here. Sign in to sync your YouTube history.")
                } actions: {
                    if !session.isSignedIn {
                        Button("Sign In") {
                            session.requestSignIn()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        if !session.isSignedIn {
                            HStack {
                                Text("Showing local watch history")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Sign In to Sync") {
                                    session.requestSignIn()
                                }
                                .font(.footnote.weight(.semibold))
                            }
                        }

                        ForEach(items, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                onPlayVideo(video)
                            }
                            .onAppear {
                                if video.videoId == items.last?.videoId {
                                    Task { await model.loadMoreHistory(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMoreHistory {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .refreshable {
                    await model.refreshHistory(using: session)
                }
            }
        }
        .navigationTitle("Watch History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !session.localHistory.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear Local", role: .destructive) {
                        session.clearLocalHistory()
                    }
                }
            }
        }
    }
}

struct LikesListView: View {
    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: LibraryModel
    let onPlayVideo: (YouTubeVideo) -> Void

    var body: some View {
        Group {
            if !session.isSignedIn {
                ContentUnavailableView {
                    Label("Sign in for Liked Videos", systemImage: "hand.thumbsup.fill")
                } description: {
                    Text("Sign in with your YouTube account to view and manage your liked videos.")
                } actions: {
                    Button("Sign In") {
                        session.requestSignIn()
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if model.isLoadingLikes && model.likedVideos.isEmpty {
                ProgressView("Loading liked videos…")
                    .frame(maxHeight: .infinity)
            } else if let error = model.likesError, model.likedVideos.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load liked videos", systemImage: "hand.thumbsup")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refreshLikes(using: session) }
                    }
                }
            } else if model.likedVideos.isEmpty {
                ContentUnavailableView(
                    "No liked videos",
                    systemImage: "hand.thumbsup",
                    description: Text("Videos you like will appear here.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        ForEach(model.likedVideos, id: \.videoId) { video in
                            VideoRowView(video: video) {
                                onPlayVideo(video)
                            }
                            .onAppear {
                                if video.videoId == model.likedVideos.last?.videoId {
                                    Task { await model.loadMoreLikes(using: session) }
                                }
                            }
                        }

                        if model.isLoadingMoreLikes {
                            ProgressView()
                                .padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .refreshable {
                    await model.refreshLikes(using: session)
                }
            }
        }
        .navigationTitle("Liked Videos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.isSignedIn && !model.likedVideos.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                        playerManager.playQueue(model.likedVideos, startAt: 0)
                    } label: {
                        Label("Play All", systemImage: "play.fill")
                    }
                }
            }
        }
    }
}
