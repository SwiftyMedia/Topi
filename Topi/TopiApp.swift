//
//  TopiApp.swift
//  Topi
//
//  Created by Uriah on 28/11/2026.
//

import SwiftUI
import OSLog
import SwiftyTube

@main
struct TopiApp: App {
    init() {
        let logger = Logger(subsystem: "com.topi.app", category: "SwiftyTube")
        SwiftyTubeLog.handler = { message, level in
            switch level {
            case .error:
                logger.error("\(message, privacy: .public)")
            case .notice, .debug, .info:
                break
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
