import SwiftUI
import SwiftyTube
import WebKit

struct YouTubeLoginView: View {
    @State private var model = YouTubeLoginModel()
    @State private var isShowingWebLogin = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .loading:
                    ProgressView("Checking YouTube…")
                case .signedOut, .failed:
                    signedOutView
                case .signingIn:
                    ProgressView("Signing in…")
                case .signedIn:
                    Color.clear
                }
            }
            .toolbar {
                if case .signedIn(let account) = model.state {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("Sign Out", role: .destructive) {
                                Task { await model.signOut() }
                            }
                        } label: {
                            accountAvatar(account)
                        }
                    }
                }
            }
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
    }

    private var signedOutView: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle")
                .font(.system(size: 52))
            Text("Sign in to YouTube")
                .font(.title2.weight(.semibold))
            Text("Sign in with Google to access your YouTube account.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Continue with Google") {
                model.beginLogin()
                isShowingWebLogin = true
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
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
