//
//  TopiLogStore.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// Writes log lines to one file per area in Documents/Debug, which the Files app shows
nonisolated final class TopiLogStore: @unchecked Sendable {
    static let shared = TopiLogStore()

    /// A file past this keeps its newer half
    private let maxBytes = 2_000_000
    // Everything below is only touched on this queue
    private let queue = DispatchQueue(label: "com.686udjie.Topi.TopiLogStore", qos: .utility)
    /// Files written since launch; each gets a launch line before its first entry
    private var startedFiles: Set<String> = []
    private let launchedAt = Date()

    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Debug", isDirectory: true)

    private init() {}

    /// Adds "time [LEVEL] [Category] message" to Debug/<file>.log
    func append(_ message: String, level: String, category: String, file: String) {
        let date = Date()
        queue.async { [self] in
            write("\(Self.time.string(from: date)) [\(level)] [\(category)] \(message)\n", to: file)
        }
    }

    private func write(_ line: String, to file: String) {
        guard let directory else { return }
        let url = directory.appendingPathComponent("\(file).log")
        var text = line
        if startedFiles.insert(file).inserted {
            text = "\n=== Topi launched \(Self.day.string(from: launchedAt)) ===\n" + text
        }
        let data = Data(text.utf8)
        var size: UInt64 = 0
        if let handle = try? FileHandle(forWritingTo: url) {
            size = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            // First line, or the file was deleted in the Files app
            createDirectory(directory)
            try? data.write(to: url)
        }
        if size + UInt64(data.count) > maxBytes {
            trim(url)
        }
    }

    /// Keeps the newer half of a file that grew past the limit, from a line start
    private func trim(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        var tail = data.suffix(maxBytes / 2)
        if let newline = tail.firstIndex(of: UInt8(ascii: "\n")) {
            tail = tail[tail.index(after: newline)...]
        }
        try? Data(tail).write(to: url, options: .atomic)
    }

    /// Logs are for this device only, so they stay out of iCloud backups
    private func createDirectory(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = directory
        try? excluded.setResourceValues(values)
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
