//
//  TopiApp.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import OSLog

@main
struct TopiApp: App {
    @UIApplicationDelegateAdaptor(TopiAppDelegate.self) private var appDelegate

    init() {
        TopiImages.configure()
        TopiFiles.ensureDirectories()
        TopiLog.wireSwiftyTube()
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
        CastController.configure()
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
