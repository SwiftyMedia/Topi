//
//  YouTubeLoginWebView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import SwiftyTube
import WebKit

typealias YouTubeLoginSession = (cookies: [String: String], sapisid: String)

struct YouTubeLoginWebView: View {
    let onLogin: (YouTubeLoginSession) -> Void

    var body: some View {
        LoginWebViewRepresentable(onLogin: onLogin)
    }
}

private struct LoginWebViewRepresentable: UIViewRepresentable {
    let onLogin: (YouTubeLoginSession) -> Void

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
        let onLogin: (YouTubeLoginSession) -> Void
        var hasCollected = false

        init(onLogin: @escaping (YouTubeLoginSession) -> Void) {
            self.onLogin = onLogin
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !hasCollected, webView.url?.host?.contains("youtube.com") == true else { return }
            hasCollected = true
            Task { @MainActor in
                guard let session = await LoginWebviewHarvest.collectSession(from: webView) else {
                    hasCollected = false
                    return
                }
                onLogin(session)
            }
        }
    }
}
