//
//  ToastCenter.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import Observation
import SwiftUI

/// Short confirmations at the bottom of the screen, like YouTube's
/// snackbar: "Saved to Watch later", "Video will play next".
@MainActor
@Observable
final class ToastCenter {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let systemImage: String?
    }

    static let shared = ToastCenter()

    private(set) var current: Toast?

    private init() {}

    func show(_ message: String, systemImage: String? = nil) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            current = Toast(message: message, systemImage: systemImage)
        }
    }

    fileprivate func dismiss(_ toast: Toast) {
        guard current?.id == toast.id else { return }
        withAnimation(.easeOut(duration: 0.25)) { current = nil }
    }
}

private struct ToastHost: ViewModifier {
    /// Keeps the toast clear of the tab bar.
    let bottomPadding: CGFloat

    @State private var center = ToastCenter.shared
    @State private var downloads = TopiDownloads.shared

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = center.current {
                HStack(spacing: 10) {
                    if let systemImage = toast.systemImage {
                        Image(systemName: systemImage)
                    }
                    Text(toast.message)
                        .lineLimit(2)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 24)
                .padding(.bottom, bottomPadding)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.isStaticText)
                .task(id: toast.id) {
                    try? await Task.sleep(for: .seconds(2.5))
                    center.dismiss(toast)
                }
                .onTapGesture { center.dismiss(toast) }
            } else if let toast = downloads.toast {
                // A download's progress shows under any short message, and comes back after it
                DownloadProgressToast(toast: toast)
                    .padding(.horizontal, 24)
                    .padding(.bottom, bottomPadding)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast.state) {
                        guard toast.state != .active else { return }
                        // 100% stays a moment, then goes
                        try? await Task.sleep(for: .seconds(toast.state == .finished ? 1.2 : 4))
                        withAnimation(.easeOut(duration: 0.25)) { downloads.dismissToast(toast.id) }
                    }
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.25)) { downloads.dismissToast(toast.id) }
                    }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: downloads.toast?.id)
    }
}

extension View {
    /// Shows `ToastCenter.shared` toasts over this view. Add it at the root
    /// and in sheets that can raise toasts, since a sheet covers the root.
    func toastHost(bottomPadding: CGFloat = 16) -> some View {
        modifier(ToastHost(bottomPadding: bottomPadding))
    }
}
