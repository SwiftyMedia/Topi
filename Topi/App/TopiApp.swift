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
    }
}

final class TopiAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        TopiOrientation.supported
    }
}
