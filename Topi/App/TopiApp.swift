//
//  TopiApp.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import OSLog
import SwiftyTube

@main
struct TopiApp: App {
    @UIApplicationDelegateAdaptor(TopiAppDelegate.self) private var appDelegate

    init() {
        TopiImages.configure()
        // SwiftyTubeLog's os.Logger.debug output is suppressed by default, so
        // forward every level through print to keep it visible in the console.
        SwiftyTubeLog.handler = { message, level in
            print("[SwiftyTube][\(level.rawValue)] \(message)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .commands {
            TopiCommands()
        }
    }
}

final class TopiAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Both must be set before launch finishes
        NotificationAlerts.shared.start()
        NotificationRefresh.register()
        // Scene apps don't get applicationDidEnterBackground, but this still posts
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { NotificationRefresh.schedule() }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        TopiOrientation.supported
    }
}
