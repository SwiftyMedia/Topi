//
//  TopiLog.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import OSLog

enum TopiLog {
    nonisolated static let auth = Logger(subsystem: "com.topi.app", category: "Auth")
    nonisolated static let home = Logger(subsystem: "com.topi.app", category: "Home")
    nonisolated static let search = Logger(subsystem: "com.topi.app", category: "Search")
    nonisolated static let shorts = Logger(subsystem: "com.topi.app", category: "Shorts")
    nonisolated static let player = Logger(subsystem: "com.topi.app", category: "Player")
    nonisolated static let subscriptions = Logger(subsystem: "com.topi.app", category: "Subscriptions")
    nonisolated static let library = Logger(subsystem: "com.topi.app", category: "Library")
    nonisolated static let comments = Logger(subsystem: "com.topi.app", category: "Comments")
    nonisolated static let notifications = Logger(subsystem: "com.topi.app", category: "Notifications")
}
