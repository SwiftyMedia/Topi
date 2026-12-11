//
//  StateViews.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

/// A centered message with an optional action, for empty and error states.
struct TopiMessageView: View {
    let title: String
    let systemImage: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            if let message {
                Text(message)
            }
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.topiProminent)
            }
        }
    }
}

/// A quiet spinner that fills the space it's given.
struct TopiLoadingView: View {
    var body: some View {
        ProgressView()
            .controlSize(.large)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
