//
//  PostDetailView.swift
//  Topi
//
//  Created by 686udjie on 10/12/2026.
//

import SwiftUI
import SwiftyTube

struct PostRoute: Hashable {
    /// The post page's `FEpost_detail` params
    let params: String
}

/// One community post on its own page, as a notification opens it
struct PostDetailView: View {
    let route: PostRoute

    @Environment(YouTubeAccountSession.self) private var session
    @State private var post: YouTubePost?
    @State private var commentsContinuation: String?
    @State private var errorMessage: String?

    var body: some View {
        Group {
            if let post {
                ScrollView {
                    ChannelPostView(post: post, commentsContinuation: commentsContinuation) { self.post = $0 }
                }
            } else if let errorMessage {
                TopiMessageView(
                    title: "Couldn’t load this post",
                    systemImage: "text.bubble",
                    message: errorMessage,
                    actionTitle: "Try Again"
                ) {
                    Task { await load() }
                }
            } else {
                TopiLoadingView()
            }
        }
        .background(TopiTheme.background.ignoresSafeArea())
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard post == nil else { return }
            await load()
        }
    }

    private func load() async {
        errorMessage = nil
        do {
            let json = try await session.client.browse(browseId: "FEpost_detail", params: route.params, client: .web)
            if var first = YouTubePostsParser.posts(in: json).first {
                // On its own page the post has no reply button; this page is its comments page
                first.commentsParams = first.commentsParams ?? route.params
                commentsContinuation = CommentsParser.findInitialCommentsToken(in: json)
                post = first
            } else {
                errorMessage = "This post isn’t available."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
