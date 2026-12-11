//
//  FullscreenPlayer.swift
//  Topi
//
//  Created by 686udjie on 05/12/2026.
//

import SwiftUI
import SwiftyTube
import UIKit

/// Fullscreen is its own landscape-only screen, presented over the app the
/// way a movie player is. iOS brings it in already sideways, sliding in
/// from the side, instead of turning the portrait page around under the
/// video.
@MainActor
enum FullscreenPlayerPresenter {
    private static weak var controller: UIViewController?
    private static var afterDismissal: [() -> Void] = []

    static func present(_ content: some View) {
        guard controller == nil, let presenter = topViewController() else { return }
        let controller = LandscapePlayerController(rootView: AnyView(content))
        controller.modalPresentationStyle = .fullScreen
        self.controller = controller
        TopiOrientation.supported = TopiOrientation.normal.union(.landscape)

        if let leaving = presenter.presentedViewController, leaving.isBeingDismissed,
           let coordinator = presenter.transitionCoordinator {
            // Back in before the last fullscreen has gone: wait for it.
            coordinator.animate(alongsideTransition: nil) { _ in
                presenter.present(controller, animated: true)
            }
        } else {
            presenter.present(controller, animated: true)
        }
    }

    /// Takes the fullscreen screen away; the app turns back upright with it.
    static func dismiss() {
        guard let controller, let presenter = controller.presentingViewController else {
            runAfterDismissal()
            return
        }
        self.controller = nil
        TopiOrientation.supported = TopiOrientation.normal
        presenter.dismiss(animated: true) {
            runAfterDismissal()
        }
    }

    /// Runs `action` once fullscreen has gone, for what can't show over it
    /// (the sign-in sheet).
    static func whenDismissed(_ action: @escaping () -> Void) {
        if controller == nil {
            action()
        } else {
            afterDismissal.append(action)
        }
    }

    private static func runAfterDismissal() {
        let actions = afterDismissal
        afterDismissal = []
        actions.forEach { $0() }
    }

    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

/// Hosts the fullscreen player in landscape only on iPhone, without the status bar
/// or the home indicator in the way.
private final class LandscapePlayerController: UIHostingController<AnyView> {
    /// An iPad stays the way it's held: it may sit upright in a keyboard case or share the screen
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isPad ? .all : .landscape
    }

    /// The way the device is held, if it's sideways already; an iPad as it is
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        if isPad, let current = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.effectiveGeometry.interfaceOrientation, current != .unknown {
            return current
        }
        return UIDevice.current.orientation == .landscapeRight ? .landscapeLeft : .landscapeRight
    }

    override var prefersStatusBarHidden: Bool {
        true
    }

    override var prefersHomeIndicatorAutoHidden: Bool {
        true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        // Dark like the video, for its menus, panels and sheets too
        overrideUserInterfaceStyle = .dark
    }
}

/// Edge-to-edge fullscreen video, controls clear of the Dynamic Island and home indicator, panels beside it
struct FullscreenPlayerScreen: View {
    let liveChat: LiveChatModel
    /// The watch page's comments, so likes and replies show in both
    let comments: CommentsViewModel
    let onCollapse: () -> Void
    let onSetFullscreen: (Bool) -> Void

    @Environment(TopiPlayerManager.self) private var playerManager
    @Environment(YouTubeAccountSession.self) private var session
    @State private var showControls = true
    /// Fullscreen lock: gestures and controls are off until it's undone.
    @State private var isLocked = false
    @State private var fullscreenPanel: FullscreenPanel?
    @State private var dragOffset: CGFloat = 0
    @State private var screenSize: CGSize = .zero

    /// An iPad held upright: a panel goes under the video, not beside it
    private var isUpright: Bool {
        screenSize.height > screenSize.width
    }

    var body: some View {
        let layout = isUpright ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ZStack {
                Color.black
                    .ignoresSafeArea()

                if let video = playerManager.currentVideo {
                    PlayerVideoLayers(
                        video: video,
                        isActive: playerManager.isFullscreen,
                        showControls: $showControls,
                        dragOffset: $dragOffset,
                        isLocked: $isLocked,
                        onCollapse: onCollapse,
                        onSetFullscreen: onSetFullscreen
                    )
                    .ignoresSafeArea()

                    // Gone as fullscreen leaves, before they'd take the
                    // portrait layout.
                    if playerManager.isFullscreen {
                        PlayerControlsLayer(
                            video: video,
                            showControls: $showControls,
                            isLocked: $isLocked,
                            fullscreenPanel: $fullscreenPanel,
                            onCollapse: onCollapse,
                            onSetFullscreen: onSetFullscreen
                        )
                    }
                }
            }

            if let fullscreenPanel {
                Group {
                    switch fullscreenPanel {
                    case .chat where playerManager.liveChat != nil:
                        LiveChatPanel(model: liveChat, placement: .beside, onClose: closePanel) {
                            FullscreenPlayerPresenter.whenDismissed { session.requestSignIn() }
                            onSetFullscreen(false)
                        }
                        .environment(\.colorScheme, .dark)
                    case .comments:
                        if let video = playerManager.currentVideo {
                            CommentsSheetView(
                                videoId: video.videoId,
                                commentsContinuation: playerManager.commentsContinuation,
                                model: comments,
                                placement: .beside,
                                onClose: closePanel
                            )
                            .environment(\.colorScheme, .dark)
                            .id(video.videoId)
                        }
                    case .suggestions:
                        FullscreenSuggestionsPanel(onClose: closePanel)
                    default:
                        EmptyView()
                    }
                }
                .frame(width: isUpright ? nil : 320, height: isUpright ? screenSize.height * 0.55 : nil)
                .transition(.move(edge: isUpright ? .bottom : .trailing))
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { screenSize = $0 }
        .background(Color.black.ignoresSafeArea())
        .tint(.primary)
        .toastHost(bottomPadding: 24)
        // Like the portrait page's panel; a chat column would stay up empty for a video with no chat
        .onChange(of: playerManager.currentVideo?.videoId) {
            closePanel()
        }
        .onChange(of: playerManager.liveChat == nil) { _, chatGone in
            if chatGone, fullscreenPanel == .chat { closePanel() }
        }
    }

    private func closePanel() {
        withAnimation(.easeInOut(duration: 0.25)) { fullscreenPanel = nil }
    }
}
