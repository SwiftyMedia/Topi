//
//  AccountButton.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// The signed-in account's picture; opens account settings, and a long press pauses or resumes history
struct AccountButton: View {
    /// The bare picture, a little larger than the navigation bar's buttons
    private let size: CGFloat = 36

    @Environment(YouTubeAccountSession.self) private var session
    @State private var settings = TopiSettings.shared

    var body: some View {
        Button {
            session.isShowingAccountSheet = true
        } label: {
            Group {
                if case .signedIn(let account) = session.state {
                    AvatarView(urlString: account.thumbnailUrl, size: size)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(TopiTheme.toolbarRed)
                        .frame(width: size, height: size)
                }
            }
            .contentShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                if settings.isHistoryPaused {
                    Image(systemName: "eye.slash.circle.fill")
                        .font(.system(size: 13))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color(.systemGray))
                        .background(Circle().fill(Color(.systemBackground)).padding(-1.5))
                        .offset(x: 2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(
                settings.isHistoryPaused ? "Resume History" : "Pause History",
                systemImage: settings.isHistoryPaused ? "eye" : "eye.slash"
            ) {
                settings.isHistoryPaused.toggle()
                ToastCenter.shared.show(
                    settings.isHistoryPaused ? "History paused" : "History resumed",
                    systemImage: settings.isHistoryPaused ? "eye.slash" : "eye"
                )
            }
        }
        .accessibilityLabel("Account")
        .accessibilityValue(settings.isHistoryPaused ? "History paused" : "")
    }
}
