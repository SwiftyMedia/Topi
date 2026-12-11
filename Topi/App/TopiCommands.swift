//
//  TopiCommands.swift
//  Topi
//
//  Created by 686udjie on 11/12/2026.
//

import SwiftUI

extension FocusedValues {
    /// The window's player, router and account, for the menu bar's commands
    @Entry var topiPlayer: TopiPlayerManager?
    @Entry var topiRouter: AppRouter?
    @Entry var topiSession: YouTubeAccountSession?
}

/// Whether a text field or view is being typed in, so playback shortcuts leave its keys alone
@MainActor
@Observable
final class TextEntryMonitor {
    static let shared = TextEntryMonitor()

    private(set) var isTyping = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        let changes: [(Notification.Name, Bool)] = [
            (UITextField.textDidBeginEditingNotification, true),
            (UITextView.textDidBeginEditingNotification, true),
            (UITextField.textDidEndEditingNotification, false),
            (UITextView.textDidEndEditingNotification, false)
        ]
        observers = changes.map { name, typing in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isTyping = typing }
            }
        }
    }
}

/// Hardware keyboard shortcuts, listed in the iPad menu bar and when ⌘ is held: playback as on YouTube, tabs by number
struct TopiCommands: Commands {
    @FocusedValue(\.topiPlayer) private var player
    @FocusedValue(\.topiRouter) private var router
    @FocusedValue(\.topiSession) private var session

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                player?.isExpanded = false
                session?.isShowingAccountSheet = true
            }
            .keyboardShortcut(",")
            .disabled(session == nil)
        }

        CommandMenu("Playback") {
            // All stand aside while typing, so Space, F and the arrows reach the field
            Button(player?.player.state.isPlaying == true ? "Pause" : "Play") {
                player?.togglePlayPause()
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!canControl)

            // Only on the watch page, where arrows aren't moving through a list
            Button("Back 10 Seconds") { player?.skip(by: -10) }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(!canControl || player?.isExpanded != true)
            Button("Forward 10 Seconds") { player?.skip(by: 10) }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(!canControl || player?.isExpanded != true)

            Divider()

            Button("Previous Video") { player?.playPreviousVideo() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(!canControl)
            Button("Next Video") { player?.playNextVideo() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(!canControl)

            Divider()

            Button("Toggle Full Screen") { toggleFullscreen() }
                .keyboardShortcut("f", modifiers: [])
                .disabled(!canControl)
            Button("Exit Full Screen") { player?.isFullscreen = false }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!canControl || player?.isFullscreen != true)
            Button("Minimize Player") { player?.isExpanded = false }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(!canControl || player?.isExpanded != true)
        }

        CommandMenu("Go") {
            tabButton(.home, key: "1")
            tabButton(.shorts, key: "2")
                .disabled(TopiSettings.shared.hideShorts)
            tabButton(.subscriptions, key: "3")
            tabButton(.library, key: "4")
            Divider()
            Button("Search") { go(to: .search) }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(router == nil)
        }
    }

    private var canControl: Bool {
        player?.currentVideo != nil && !TextEntryMonitor.shared.isTyping
    }

    private func tabButton(_ tab: AppTab, key: KeyEquivalent) -> some View {
        Button(tab.title) { go(to: tab) }
            .keyboardShortcut(key, modifiers: .command)
            .disabled(router == nil)
    }

    /// The watch page covers the tabs, so it steps down to the mini player first
    private func go(to tab: AppTab) {
        player?.isExpanded = false
        router?.selectedTab = tab
    }

    /// Fullscreen opens from the watch page, which holds what it shows
    private func toggleFullscreen() {
        guard let player else { return }
        if player.isFullscreen {
            player.isFullscreen = false
        } else {
            player.isExpanded = true
            player.wantsFullscreen = true
        }
    }
}
