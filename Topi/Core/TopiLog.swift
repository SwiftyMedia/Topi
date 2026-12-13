//
//  TopiLog.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import OSLog
import SwiftyTube

/// Each area logs its failures to the system log and to its file in Documents/Debug (`TopiLogStore`)
enum TopiLog {
    nonisolated static let subsystem = "com.topi.app"

    nonisolated static let auth = TopiLogger(category: "Auth", file: "auth")
    nonisolated static let comments = TopiLogger(category: "Comments", file: "comments")
    nonisolated static let library = TopiLogger(category: "Library", file: "data")
    nonisolated static let subscriptions = TopiLogger(category: "Subscriptions", file: "data")
    nonisolated static let search = TopiLogger(category: "Search", file: "networking")
    nonisolated static let notifications = TopiLogger(category: "Notifications", file: "services")
    nonisolated static let player = TopiLogger(category: "Player", file: "stream")
    nonisolated static let downloads = TopiLogger(category: "Downloads", file: "downloads")
    nonisolated static let home = TopiLogger(category: "Home", file: "ui")
    nonisolated static let shorts = TopiLogger(category: "Shorts", file: "ui")
    nonisolated static let swiftyTube = TopiLogger(category: "SwiftyTube", file: "swiftytube")

    /// SwiftyTube's errors, leaving out the requests it cancels itself (NSURLError -999)
    nonisolated static func wireSwiftyTube() {
        SwiftyTubeLog.handler = { message, level in
            guard level == .error, !message.contains("Code=-999") else { return }
            TopiLog.swiftyTube.error("\(message, privacy: .public)")
        }
    }
}

/// Logs like os.Logger, privacy arguments included, and copies each line to its Debug file
nonisolated struct TopiLogger: Sendable {
    let category: String
    /// The file in Documents/Debug, without ".log"
    let file: String
    private let logger: Logger

    init(category: String, file: String) {
        self.category = category
        self.file = file
        logger = Logger(subsystem: TopiLog.subsystem, category: category)
    }

    /// Something went wrong and Topi recovered, such as resolving a stream again
    func warning(_ message: TopiLogMessage) { write(message, type: .default, level: "WARNING") }
    func error(_ message: TopiLogMessage) { write(message, type: .error, level: "ERROR") }

    private func write(_ message: TopiLogMessage, type: OSLogType, level: String) {
        // Work that was cancelled, like the last video's loading, didn't fail
        guard !Task.isCancelled else { return }
        if message.isPublic {
            logger.log(level: type, "\(message.text, privacy: .public)")
        } else {
            logger.log(level: type, "\(message.text, privacy: .private)")
        }
        TopiLogStore.shared.append(message.text, level: level, category: category, file: file)
    }
}

/// Whether a value may show in the system log; the Debug files keep everything
nonisolated struct TopiLogPrivacy: Sendable {
    let isPublic: Bool

    static let `public` = TopiLogPrivacy(isPublic: true)
    static let `private` = TopiLogPrivacy(isPublic: false)
}

/// A message written as for os.Logger; the system log keeps it private unless every value is public
nonisolated struct TopiLogMessage: ExpressibleByStringInterpolation, Sendable {
    let text: String
    let isPublic: Bool

    init(stringLiteral value: String) {
        text = value
        isPublic = true
    }

    init(stringInterpolation: StringInterpolation) {
        text = stringInterpolation.text
        isPublic = stringInterpolation.isPublic
    }

    nonisolated struct StringInterpolation: StringInterpolationProtocol {
        var text = ""
        var isPublic = true

        init(literalCapacity: Int, interpolationCount: Int) {
            text.reserveCapacity(literalCapacity)
        }

        mutating func appendLiteral(_ literal: String) {
            text += literal
        }

        /// Private unless marked public, as os.Logger does with strings
        mutating func appendInterpolation<T>(_ value: T, privacy: TopiLogPrivacy = .private) {
            text += String(describing: value)
            if !privacy.isPublic { isPublic = false }
        }

        /// Numbers and flags are public, as with os.Logger
        mutating func appendInterpolation(_ value: some Numeric, privacy: TopiLogPrivacy = .public) {
            text += "\(value)"
            if !privacy.isPublic { isPublic = false }
        }

        mutating func appendInterpolation(_ value: Bool, privacy: TopiLogPrivacy = .public) {
            text += value ? "true" : "false"
            if !privacy.isPublic { isPublic = false }
        }
    }
}
