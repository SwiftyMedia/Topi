import SwiftUI
import SwiftyTube
import WebKit

struct YouTubeLoginView: View {
    @State private var model = YouTubeLoginModel()
    @State private var isShowingWebLogin = false
    @State private var selectedVideo: YouTubeVideo?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    Text("Home")
                        .font(.largeTitle)
                        .fontWeight(.bold)
                    Spacer()
                    accountButton
                }
                .padding(.horizontal)
                .padding(.vertical, 8)

                homeView
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task {
            await model.loadSavedSession()
        }
        .sheet(isPresented: $isShowingWebLogin) {
            NavigationStack {
                YouTubeLoginWebView { session in
                    isShowingWebLogin = false
                    Task { await model.finishLogin(with: session) }
                }
                .ignoresSafeArea()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            isShowingWebLogin = false
                        }
                    }
                }
            }
        }
        .sheet(isPresented: selectedVideoBinding) {
            if let selectedVideo {
                YouTubePlayerView(video: selectedVideo)
            }
        }
    }

    private var selectedVideoBinding: Binding<Bool> {
        Binding(
            get: { selectedVideo != nil },
            set: { isPresented in
                if !isPresented {
                    selectedVideo = nil
                }
            }
        )
    }

    @ViewBuilder
    private var homeView: some View {
        switch model.state {
        case .loading, .signingIn:
            ProgressView("Loading YouTube…")
        case .signedOut, .signedIn:
            if model.isLoadingRecommendations && model.recommendations.isEmpty {
                ProgressView("Loading recommendations…")
            } else if let recommendationError = model.recommendationError,
                      model.recommendations.isEmpty {
                ContentUnavailableView {
                    Label("Couldn’t load recommendations", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(recommendationError)
                } actions: {
                    Button("Try Again") {
                        Task { await model.refreshHome() }
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 20) {
                        ForEach(model.recommendations, id: \.videoId) { video in
                            YouTubeRecommendationRow(video: video) {
                                selectedVideo = video
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .refreshable {
                    await model.refreshHome()
                }
            }
        }
    }

    @ViewBuilder
    private var accountButton: some View {
        switch model.state {
        case .signedIn(let account):
            Menu {
                Button("Sign Out", role: .destructive) {
                    Task { await model.signOut() }
                }
            } label: {
                accountAvatar(account)
            }
        default:
            Button {
                model.beginLogin()
                isShowingWebLogin = true
            } label: {
                fallbackAvatar
            }
            .buttonStyle(.plain)
        }
    }

    private func accountAvatar(_ account: AccountInfo) -> some View {
        Group {
            if let thumbnailUrl = account.thumbnailUrl,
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
        .frame(width: 32, height: 32)
        .clipShape(Circle())
    }

    private var fallbackAvatar: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .foregroundStyle(.secondary)
            }
    }
}

private struct YouTubeRecommendationRow: View {
    let video: YouTubeVideo
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
            AsyncImage(url: thumbnailURL) { phase in
                if let image = phase.image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay { Image(systemName: "play.rectangle") }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            Text(video.title.isEmpty ? "Untitled video" : video.title)
                .font(.headline)
                .lineLimit(2)
            if let channelTitle = video.channelTitle {
                Text(channelTitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            }
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    private var thumbnailURL: URL? {
        guard let thumbnailURL = video.thumbnailURL else { return nil }
        return URL(string: thumbnailURL)
    }
}

private struct YouTubeLoginWebView: View {
    let onLogin: (LoginSession) -> Void

    var body: some View {
        LoginWebViewRepresentable(onLogin: onLogin)
    }
}

private typealias LoginSession = (cookies: [String: String], sapisid: String)

private struct LoginWebViewRepresentable: UIViewRepresentable {
    let onLogin: (LoginSession) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLogin: onLogin)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = LoginWebviewHarvest.userAgent
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onLogin: (LoginSession) -> Void
        var hasCollected = false

        init(onLogin: @escaping (LoginSession) -> Void) {
            self.onLogin = onLogin
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !hasCollected, webView.url?.host?.contains("youtube.com") == true else { return }
            hasCollected = true
            Task { @MainActor in
                guard let session = await LoginWebviewHarvest.collectSession(from: webView) else { return }
                onLogin(session)
            }
        }
    }
}
