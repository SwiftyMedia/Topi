//
//  ChunkedFetcher.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation

/// Fetches a googlevideo stream in 10 MB Range requests over a few connections, each piece written in place, so a stopped fetch resumes with what it has
nonisolated enum ChunkedFetcher {
    /// googlevideo sends a Range of up to 10 MB at full speed; 20 MB ones were held to 0.5 MB/s (as yt-dlp found)
    static let chunkSize: Int64 = 10 * 1024 * 1024

    enum FetchError: LocalizedError {
        /// The link stopped working (expired or refused): resolve again and carry on with the pieces fetched
        case expired(Int)
        case badResponse(Int)
        case noLength

        var errorDescription: String? {
            switch self {
            case .expired: return "The video link expired."
            case .badResponse(let status): return "The server answered \(status)."
            case .noLength: return "The video's size is unknown."
            }
        }
    }

    /// Fills `file` with `url`'s stream, `connections` pieces at a time; `onBytes` gets the bytes fetched so far and the total
    static func fetch(_ url: URL, to file: URL, connections: Int, onBytes: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        guard let total = try await contentLength(of: url) else { throw FetchError.noLength }
        // Pieces from another stream (a new quality, another client) don't carry over
        let part = try PartFile(file, stream: "\(url.queryValue("itag") ?? "?"):\(total)", total: total) { onBytes($0, total) }
        var pending = part.pendingChunks.makeIterator()
        try await withThrowingTaskGroup(of: Void.self) { group in
            func startNext() {
                guard let index = pending.next() else { return }
                group.addTask {
                    try await fetchChunk(index, of: url, total: total, into: part)
                    part.markDone(index)
                }
            }
            for _ in 0..<max(connections, 1) { startNext() }
            while try await group.next() != nil { startNext() }
        }
    }

    /// From `clen`, or a one-byte Range request's Content-Range
    private static func contentLength(of url: URL) async throws -> Int64? {
        if let length = url.streamLength { return length }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if [401, 403, 410].contains(http.statusCode) { throw FetchError.expired(http.statusCode) }
        return http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) }
    }

    /// One piece, picked up where it stopped when the connection drops
    private static func fetchChunk(_ index: Int, of url: URL, total: Int64, into part: PartFile) async throws {
        let start = Int64(index) * chunkSize
        let end = min(start + chunkSize, total) - 1
        var received: Int64 = 0
        var failures = 0
        while start + received <= end {
            try Task.checkCancellation()
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.setValue("bytes=\(start + received)-\(end)", forHTTPHeaderField: "Range")
            let receiver = RangeReceiver(part: part, offset: start + received)
            do {
                defer { received += receiver.written }
                try await receiver.run(request)
                failures = 0
            } catch {
                if case FetchError.expired = error { throw error }
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                // A dropped connection or a server hiccup: try the rest of the piece again a few times
                failures += 1
                guard failures < 4 else { throw error }
                try await Task.sleep(for: .seconds(Double(failures)))
            }
        }
    }
}

nonisolated extension URL {
    /// A googlevideo link's parameter, such as "itag", "dur" or "xtags"
    func queryValue(_ name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    var streamLength: Int64? { queryValue("clen").flatMap(Int64.init) }
}

/// The part file, sized up front, each connection writing at its piece's offset; finished pieces are listed in `<file>.pieces`, under their stream, to survive a relaunch
private nonisolated final class PartFile: @unchecked Sendable {
    let pendingChunks: [Int]
    private let lock = NSLock()
    private let handle: FileHandle
    private let ledger: URL
    private let onBytes: @Sendable (Int64) -> Void
    private var bytes: Int64

    init(_ file: URL, stream: String, total: Int64, onBytes: @escaping @Sendable (Int64) -> Void) throws {
        ledger = file.appendingPathExtension("pieces")
        self.onBytes = onBytes
        let lines = (try? String(contentsOf: ledger, encoding: .utf8))?.split(separator: "\n") ?? []
        // The first line is the stream; another one means nothing counts
        var done = Set<Int>()
        if lines.first.map(String.init) == stream {
            done = Set(lines.dropFirst().compactMap { Int($0) })
        } else {
            try? FileManager.default.removeItem(at: file)
            try? "\(stream)\n".write(to: ledger, atomically: true, encoding: .utf8)
        }
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        handle = try FileHandle(forWritingTo: file)
        if try handle.seekToEnd() != UInt64(total) { try handle.truncate(atOffset: UInt64(total)) }
        let size = ChunkedFetcher.chunkSize
        pendingChunks = (0..<Int((total + size - 1) / size)).filter { !done.contains($0) }
        bytes = done.reduce(0) { $0 + min(size, total - Int64($1) * size) }
        onBytes(bytes)
    }

    deinit {
        try? handle.close()
    }

    func write(_ data: Data, at offset: Int64) throws {
        let now = try lock.withLock {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: data)
            bytes += Int64(data.count)
            return bytes
        }
        onBytes(now)
    }

    func markDone(_ index: Int) {
        lock.withLock {
            guard let handle = try? FileHandle(forWritingTo: ledger) else { return }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data("\(index)\n".utf8))
            try? handle.close()
        }
    }
}

/// Writes one Range response into its place in the file as it arrives, so progress moves smoothly
private nonisolated final class RangeReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: configuration)
    }()

    private let part: PartFile
    private let offset: Int64
    private let lock = NSLock()
    private var count: Int64 = 0
    private var writeError: Error?
    private var status = 0
    private var continuation: CheckedContinuation<Void, Error>?

    /// Bytes this request wrote, so a retry starts after them
    var written: Int64 { lock.withLock { count } }

    init(part: PartFile, offset: Int64) {
        self.part = part
        self.offset = offset
    }

    func run(_ request: URLRequest) async throws {
        let task = Self.session.dataTask(with: request)
        task.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock { self.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    /// Only a Range answer writes into place; a whole-file 200 fits only at the start
    private func fits(_ status: Int) -> Bool {
        status == 206 || (status == 200 && offset == 0)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        lock.withLock { self.status = status }
        completionHandler(fits(status) ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let position: Int64? = lock.withLock {
            guard writeError == nil else { return nil }
            defer { count += Int64(data.count) }
            return offset + count
        }
        guard let position else {
            dataTask.cancel()
            return
        }
        do {
            try part.write(data, at: position)
        } catch {
            lock.withLock { writeError = error }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, status, writeError) = lock.withLock {
            defer { self.continuation = nil }
            return (self.continuation, self.status, self.writeError)
        }
        continuation?.resume(with: Result {
            if let writeError { throw writeError }
            if [401, 403, 410].contains(status) { throw ChunkedFetcher.FetchError.expired(status) }
            if status != 0, !fits(status) { throw ChunkedFetcher.FetchError.badResponse(status) }
            if let error { throw (error as? URLError)?.code == .cancelled ? CancellationError() : error }
        })
    }
}
