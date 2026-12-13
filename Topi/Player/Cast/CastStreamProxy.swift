//
//  CastStreamProxy.swift
//  Topi
//
//  Created by 686udjie on 12/12/2026.
//

import Foundation
import Network
import OSLog
import SwiftyTube

/// Relays videos to a Cast device over the local network, as receivers need CORS, which googlevideo.com gives only YouTube's sites; videos go as DASH over YouTube's MP4 files, live streams as HLS
actor CastStreamProxy {
    static let shared = CastStreamProxy()

    nonisolated struct Served: Sendable {
        /// The manifest, on this device's local network address
        let url: URL
        let format: CastMedia.Format
    }

    nonisolated enum ProxyError: Error {
        case noLocalAddress
        case badPlaylist
        case notMP4
    }

    private let session: URLSession
    private let queue = DispatchQueue(label: "Topi.CastStreamProxy")
    private var listener: NWListener?
    private var port: UInt16?
    /// Random path prefix per stream, so other devices on the network can't use the relay
    private var token: String?
    private var multivariant: String?
    /// Live playlists are trimmed to this much before the edge; YouTube's run to hours
    private let liveWindowSeconds: Double = 120
    /// Live media playlists as last fetched; the receiver reloads them every segment and they can be megabytes
    private var livePlaylists: [URL: (playlist: HLSMediaPlaylist, fetchedAt: Date)] = [:]
    /// A video's DASH manifest and the files it names ("v.mp4", "a.mp4")
    private var dash: (manifest: String, files: [String: URL])?
    /// "http://address:port/token", which the current stream's URLs start with
    private var base: String?
    /// Caption files by name ("c0.vtt"): YouTube's WebVTT, or a download's saved copy
    private var captionFiles: [String: URL] = [:]
    /// The most a relayed range carries; the receiver asks for the rest as it plays
    private let rangeCap = 4 * 1024 * 1024

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
    }

    /// Serves `manifest` (a YouTube HLS playlist) at an address in the same network as `deviceAddress`
    func serve(manifest: URL, deviceAddress: String?) async throws -> Served {
        let port = try await startListening()
        guard let host = Self.localAddress(near: deviceAddress) else { throw ProxyError.noLocalAddress }
        let (data, response) = try await session.data(from: manifest)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(bytes: data, encoding: .utf8),
              text.hasPrefix("#EXTM3U") else { throw ProxyError.badPlaylist }
        let token = UUID().uuidString.lowercased()
        self.token = token
        let served: (text: String, hasSeparateAudio: Bool)
        if text.contains("#EXT-X-STREAM-INF") {
            served = Self.rewriteMultivariant(text, base: manifest, token: token)
        } else {
            // Already a media playlist: wrap it as the only variant
            served = ("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000000\n\(Self.path(token, "p", manifest, ext: "m3u8"))\n", false)
        }
        multivariant = served.text
        dash = nil
        base = "http://\(host):\(port)/\(token)"
        captionFiles = [:]
        guard let url = URL(string: "http://\(host):\(port)/\(token)/index.m3u8") else { throw ProxyError.noLocalAddress }
        return Served(url: url, format: .hls(separateAudio: served.hasSeparateAudio))
    }

    /// Serves an on-demand video's MP4 video and AAC audio as DASH, or one MP4 that has both as itself
    func serve(video: URL, audio: URL?, duration: Double, deviceAddress: String?) async throws -> Served {
        let port = try await startListening()
        guard let host = Self.localAddress(near: deviceAddress) else { throw ProxyError.noLocalAddress }
        let token = UUID().uuidString.lowercased()
        let base = "http://\(host):\(port)/\(token)"
        let served: Served
        if let audio {
            async let videoLayout = layout(of: video)
            async let audioLayout = layout(of: audio)
            let manifest = try await Self.manifest(video: videoLayout, audio: audioLayout, duration: duration)
            dash = (manifest, ["v.mp4": video, "a.mp4": audio])
            served = Served(url: URL(string: "\(base)/manifest.mpd")!, format: .dash)
        } else {
            dash = ("", ["v.mp4": video])
            served = Served(url: URL(string: "\(base)/v.mp4")!, format: .mp4)
        }
        self.token = token
        self.base = base
        multivariant = nil
        captionFiles = [:]
        return served
    }

    /// Relays caption files alongside the stream; the URLs the device fetches them from, in the same order
    func serveCaptions(_ sources: [URL]) -> [URL] {
        guard let base else { return [] }
        captionFiles = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ("c\($0.offset).vtt", $0.element) })
        return sources.indices.compactMap { URL(string: "\(base)/c\($0).vtt") }
    }

    /// Stops relaying the current stream; its URLs answer 404 from now on
    func stop() {
        token = nil
        base = nil
        captionFiles = [:]
        multivariant = nil
        dash = nil
        livePlaylists = [:]
    }

    // MARK: - DASH

    /// Where a YouTube MP4's header (ftyp and moov) ends, where its segment index (sidx) sits, and its codec
    nonisolated struct MP4Layout: Sendable {
        let initEnd: Int
        let index: ClosedRange<Int>
        let codecs: String
        let bandwidth: Int
    }

    /// Reads the file's first boxes, which YouTube puts in its first few kilobytes
    private func layout(of url: URL) async throws -> MP4Layout {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
        let bytes = try await [UInt8](session.data(for: request).0)
        func number(_ at: Int, _ count: Int) -> Int {
            bytes[at..<at + count].reduce(0) { $0 << 8 | Int($1) }
        }
        var offset = 0
        var moov: Range<Int>?
        while offset + 8 <= bytes.count {
            var size = number(offset, 4)
            if size == 1, offset + 16 <= bytes.count { size = number(offset + 8, 8) }
            let type = String(bytes: bytes[offset + 4..<offset + 8], encoding: .ascii)
            guard size >= 8 else { break }
            if type == "moov" { moov = offset..<offset + size }
            if type == "sidx", let moov, moov.upperBound <= bytes.count {
                return try Self.layout(header: Data(bytes[moov]), initEnd: moov.upperBound - 1, index: offset...(offset + size - 1), url: url)
            }
            offset += size
        }
        throw ProxyError.notMP4
    }

    /// The codec from the moov box: avc1 with its profile and level, or AAC
    private nonisolated static func layout(header: Data, initEnd: Int, index: ClosedRange<Int>, url: URL) throws -> MP4Layout {
        let codecs: String
        if let avcC = header.range(of: Data("avcC".utf8)), avcC.upperBound + 4 <= header.count {
            let start = avcC.upperBound + 1
            codecs = "avc1." + header[start..<start + 3].map { String(format: "%02x", $0) }.joined()
        } else if header.contains(Data("mp4a".utf8)) {
            codecs = url.queryValue("itag") == "139" ? "mp4a.40.5" : "mp4a.40.2"
        } else {
            throw ProxyError.notMP4
        }
        let length = url.queryValue("clen").flatMap(Double.init) ?? 0
        let seconds = url.queryValue("dur").flatMap(Double.init) ?? 0
        let bandwidth = seconds > 0 ? Int(length * 8 / seconds) : 1_000_000
        return MP4Layout(initEnd: initEnd, index: index, codecs: codecs, bandwidth: bandwidth)
    }

    /// An on-demand DASH manifest: one video and one audio file, each indexed by its own sidx
    private nonisolated static func manifest(video: MP4Layout, audio: MP4Layout, duration: Double) -> String {
        func representation(_ id: String, _ layout: MP4Layout, _ file: String) -> String {
            "<Representation id=\"\(id)\" codecs=\"\(layout.codecs)\" bandwidth=\"\(layout.bandwidth)\"><BaseURL>\(file)</BaseURL>"
                + "<SegmentBase indexRange=\"\(layout.index.lowerBound)-\(layout.index.upperBound)\">"
                + "<Initialization range=\"0-\(layout.initEnd)\"/></SegmentBase></Representation>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" profiles="urn:mpeg:dash:profile:isoff-on-demand:2011" \
        mediaPresentationDuration="PT\(String(format: "%.3f", duration))S" minBufferTime="PT2S"><Period>
        <AdaptationSet contentType="video" mimeType="video/mp4" startWithSAP="1">\(representation("video", video, "v.mp4"))</AdaptationSet>
        <AdaptationSet contentType="audio" mimeType="audio/mp4" startWithSAP="1">\(representation("audio", audio, "a.mp4"))</AdaptationSet>
        </Period></MPD>
        """
    }

    // MARK: - Playlists

    /// Keeps the H.264 variants and their audio groups (YouTube's VP9 ones are fMP4, which can't share their segment format) and points every playlist URI here
    private nonisolated static func rewriteMultivariant(_ text: String, base: URL, token: String) -> (text: String, hasSeparateAudio: Bool) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var variants: [(info: String, uri: String)] = []
        var media: [String] = []
        var header: [String] = []
        var pendingInfo: String?
        for line in lines where !line.isEmpty {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pendingInfo = line
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                media.append(line)
            } else if line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF") || line == "#EXTM3U" {
                continue
            } else if line.hasPrefix("#") {
                header.append(line)
            } else if let info = pendingInfo {
                variants.append((info, line))
                pendingInfo = nil
            }
        }
        let h264 = variants.filter { attribute("CODECS", in: $0.info)?.contains("avc1") == true }
        func bandwidth(_ variant: (info: String, uri: String)) -> Int { attribute("BANDWIDTH", in: variant.info).flatMap(Int.init) ?? 0 }
        var kept = (h264.isEmpty ? variants : h264).sorted { bandwidth($0) > bandwidth($1) }
        // Receivers start on the first variant: the best up to about 720p60 rather than YouTube's 240p
        if let start = kept.firstIndex(where: { bandwidth($0) <= 4_000_000 }) {
            kept.insert(kept.remove(at: start), at: 0)
        }
        let audioGroups = Set(kept.compactMap { attribute("AUDIO", in: $0.info) })
        let keptMedia = media.filter { line in
            guard attribute("TYPE", in: line) == "AUDIO" else { return true }
            return attribute("GROUP-ID", in: line).map(audioGroups.contains) ?? false
        }
        var output = ["#EXTM3U"] + header
        var hasSeparateAudio = false
        for line in keptMedia {
            if attribute("TYPE", in: line) == "AUDIO", attribute("URI", in: line) != nil {
                hasSeparateAudio = true
            }
            output.append(rewritingURIAttribute(in: line, base: base, token: token, kind: "p", ext: "m3u8"))
        }
        for variant in kept {
            guard let url = URL(string: variant.uri, relativeTo: base)?.absoluteURL else { continue }
            output.append(variant.info)
            output.append(path(token, "p", url, ext: "m3u8"))
        }
        return (output.joined(separator: "\n") + "\n", hasSeparateAudio)
    }

    /// A media playlist with its segments pointing here; live ones only near the edge
    private func mediaPlaylist(from upstream: URL, token: String) async -> Reply {
        guard let playlist = await fetchPlaylist(upstream) else { return .notFound }
        let first = playlist.hasEnded ? playlist.segments[0].sequence : playlist.sequence(behindLive: liveWindowSeconds)
        var output = playlist.text(from: first) { segment in
            URL(string: segment.uri).map { Self.path(token, "s", $0, ext: "ts") } ?? segment.uri
        }
        // Header and segment tags such as maps and keys can carry URIs too
        output = output.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.hasPrefix("#") && line.contains("URI=\"")
                ? Self.rewritingURIAttribute(in: String(line), base: upstream, token: token, kind: "s", ext: "seg")
                : String(line)
        }.joined(separator: "\n")
        return .playlist(output)
    }

    /// A live playlist fetched less than half a segment ago is reused
    private func fetchPlaylist(_ upstream: URL) async -> HLSMediaPlaylist? {
        if let cached = livePlaylists[upstream], Date.now.timeIntervalSince(cached.fetchedAt) < cached.playlist.targetDuration / 2 {
            return cached.playlist
        }
        guard let (data, response) = try? await session.data(from: upstream),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(bytes: data, encoding: .utf8),
              let playlist = HLSMediaPlaylist(text, baseURL: upstream) else { return nil }
        if !playlist.hasEnded {
            livePlaylists[upstream] = (playlist, .now)
        }
        return playlist
    }

    private nonisolated static func attribute(_ name: String, in line: String) -> String? {
        guard let range = line.range(of: "\(name)=") else { return nil }
        // A match inside another name (e.g. AUDIO in GROUP-ID's value) can't follow ':' or ','
        if range.lowerBound > line.startIndex {
            let before = line[line.index(before: range.lowerBound)]
            guard before == ":" || before == "," else {
                return attribute(name, in: String(line[range.upperBound...]))
            }
        }
        let rest = line[range.upperBound...]
        if rest.hasPrefix("\"") {
            return rest.dropFirst().split(separator: "\"", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        }
        return rest.split(separator: ",", maxSplits: 1).first.map(String.init)
    }

    private nonisolated static func rewritingURIAttribute(in line: String, base: URL, token: String, kind: String, ext: String) -> String {
        guard let range = line.range(of: #"URI="[^"]*""#, options: .regularExpression) else { return line }
        let uri = String(line[range].dropFirst(5).dropLast())
        guard let url = URL(string: uri, relativeTo: base)?.absoluteURL else { return line }
        var line = line
        line.replaceSubrange(range, with: "URI=\"\(path(token, kind, url, ext: ext))\"")
        return line
    }

    /// "/token/p/<base64url>.m3u8": a playlist; "/token/s/<base64url>.ts": a segment
    private nonisolated static func path(_ token: String, _ kind: String, _ url: URL, ext: String) -> String {
        let encoded = Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "/\(token)/\(kind)/\(encoded).\(ext)"
    }

    private nonisolated static func upstreamURL(from encoded: Substring) -> URL? {
        var base64 = encoded.split(separator: ".").first.map(String.init) ?? ""
        base64 = base64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let string = String(data: data, encoding: .utf8),
              let url = URL(string: string), url.scheme == "https", let host = url.host() else { return nil }
        // Only YouTube's media hosts, so the relay can't fetch anything else
        return host.hasSuffix(".googlevideo.com") || host.hasSuffix(".youtube.com") ? url : nil
    }

    // MARK: - Serving

    private nonisolated struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
    }

    private nonisolated enum Reply: Sendable {
        case playlist(String, type: String = "application/vnd.apple.mpegurl")
        case segment(Data, status: Int, contentRange: String?, type: String = "video/mp2t")
        case preflight(allowHeaders: String)
        case notFound

        func bytes(forHead isHead: Bool) -> Data {
            var head: [String]
            var body = Data()
            switch self {
            case .playlist(let text, let type):
                body = Data(text.utf8)
                head = ["HTTP/1.1 200 OK", "Content-Type: \(type)", "Cache-Control: no-cache"]
            case .segment(let data, let status, let contentRange, let type):
                body = data
                head = ["HTTP/1.1 \(status == 206 ? "206 Partial Content" : "200 OK")", "Content-Type: \(type)", "Accept-Ranges: bytes"]
                if let contentRange { head.append("Content-Range: \(contentRange)") }
            case .preflight(let allowHeaders):
                head = [
                    "HTTP/1.1 204 No Content",
                    "Access-Control-Allow-Methods: GET, HEAD, OPTIONS",
                    "Access-Control-Allow-Headers: \(allowHeaders)",
                    "Access-Control-Max-Age: 600"
                ]
            case .notFound:
                head = ["HTTP/1.1 404 Not Found"]
            }
            head += [
                "Access-Control-Allow-Origin: *",
                "Access-Control-Expose-Headers: Content-Length, Content-Range",
                // Chrome asks before a public page reaches a private address
                "Access-Control-Allow-Private-Network: true",
                "Content-Length: \(body.count)",
                "Connection: keep-alive"
            ]
            let headData = Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            return isHead ? headData : headData + body
        }
    }

    private func reply(to request: Request) async -> Reply {
        if request.method == "OPTIONS" {
            return .preflight(allowHeaders: request.headers["access-control-request-headers"] ?? "Range")
        }
        guard let token else { return .notFound }
        let parts = request.path.split(separator: "?").first?.split(separator: "/") ?? []
        guard parts.count >= 2, parts[0] == token else { return .notFound }
        if parts.count == 2, parts[1] == "index.m3u8", let multivariant {
            return .playlist(multivariant)
        }
        if parts.count == 2, let source = captionFiles[String(parts[1])] {
            let data = source.isFileURL ? try? Data(contentsOf: source) : try? await session.data(from: source).0
            guard let data, let text = String(bytes: data, encoding: .utf8) else { return .notFound }
            return .playlist(Self.centered(text), type: "text/vtt")
        }
        if parts.count == 2, let dash {
            if parts[1] == "manifest.mpd" { return .playlist(dash.manifest, type: "application/dash+xml") }
            guard let file = dash.files[String(parts[1])] else { return .notFound }
            return await relay(file, range: cappedRange(request.headers["range"]), type: "video/mp4")
        }
        guard parts.count == 3, let upstream = Self.upstreamURL(from: parts[2]) else { return .notFound }
        if parts[1] == "p" {
            return await mediaPlaylist(from: upstream, token: token)
        }
        return await relay(upstream, range: request.headers["range"], type: "video/mp2t")
    }

    /// Captions placed as mpv draws them: without YouTube's left-aligned cue settings and word timings
    private nonisolated static func centered(_ vtt: String) -> String {
        vtt.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if line.contains("-->") {
                return line.split(separator: " ").prefix(3).joined(separator: " ")
            }
            return String(line.replacing(/<[\d:.]+>|<\/?c(\.[\w.]+)?>/, with: ""))
        }.joined(separator: "\n")
    }

    /// An open-ended or long range shortened to `rangeCap`, which the receiver takes as a partial answer
    private func cappedRange(_ range: String?) -> String {
        let bounds = (range ?? "bytes=0-").dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        let start = bounds.first.flatMap { Int($0) } ?? 0
        let end = bounds.count > 1 ? Int(bounds[1]) : nil
        return "bytes=\(start)-\(min(end ?? .max, start + rangeCap - 1))"
    }

    /// Fetches the bytes from YouTube, retrying a dropped request twice
    private func relay(_ upstream: URL, range: String?, type: String) async -> Reply {
        var upstreamRequest = URLRequest(url: upstream)
        if let range {
            upstreamRequest.setValue(range, forHTTPHeaderField: "Range")
        }
        var failure = "no answer"
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(300 * attempt)) }
            guard let (data, response) = try? await session.data(for: upstreamRequest),
                  let http = response as? HTTPURLResponse else { continue }
            if (200...299).contains(http.statusCode) {
                return .segment(data, status: http.statusCode, contentRange: http.value(forHTTPHeaderField: "Content-Range"), type: type)
            }
            failure = "HTTP \(http.statusCode)"
            if (400...499).contains(http.statusCode) { break }
        }
        TopiLog.player.error("Cast proxy couldn't fetch \(type, privacy: .public) from YouTube: \(failure, privacy: .public)")
        return .notFound
    }

    // MARK: - Listening

    private func startListening() async throws -> UInt16 {
        if let port, listener?.state == .ready { return port }
        listener?.cancel()
        // Every interface, so the Cast device can reach it over Wi-Fi
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            // Answers once: the handler goes as soon as the listener is ready or has failed
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case .failed(let error):
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        self.listener = listener
        self.port = port
        return port
    }

    private nonisolated func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Reads one request at a time and answers it, keeping the connection open for the next
    private nonisolated func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if isComplete || error != nil || buffer.count > 64 * 1024 {
                    connection.cancel()
                } else {
                    self.receive(on: connection, buffer: buffer)
                }
                return
            }
            let head = String(bytes: buffer[..<end.lowerBound], encoding: .utf8) ?? ""
            let rest = Data(buffer[end.upperBound...])
            let request = Self.parse(head)
            Task {
                let reply = await self.reply(to: request)
                let bytes = reply.bytes(forHead: request.method == "HEAD")
                connection.send(content: bytes, completion: .contentProcessed { error in
                    if error != nil { return connection.cancel() }
                    self.receive(on: connection, buffer: rest)
                })
            }
        }
    }

    private nonisolated static func parse(_ head: String) -> Request {
        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.first?.split(separator: " ") ?? []
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return Request(
            method: requestLine.first.map(String.init) ?? "",
            path: requestLine.count > 1 ? String(requestLine[1]) : "",
            headers: headers
        )
    }

    // MARK: - Address

    private nonisolated struct LocalInterface {
        let name: String
        let address: String
        let sameSubnet: Bool
    }

    /// This device's IPv4 address on the Cast device's subnet, else on Wi-Fi (en0)
    private nonisolated static func localAddress(near deviceAddress: String?) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        let device = deviceAddress.flatMap(IPv4Address.init).map { UInt32(bigEndian: $0.rawValue.withUnsafeBytes { $0.load(as: UInt32.self) }) }
        var candidates: [LocalInterface] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(entry.ifa_flags)
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = entry.ifa_netmask.map {
                $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            } ?? 0
            // Link-local addresses can't be reached from the device
            guard ip >> 16 != 0xA9FE else { continue }
            let text = "\(ip >> 24).\(ip >> 16 & 0xFF).\(ip >> 8 & 0xFF).\(ip & 0xFF)"
            let sameSubnet = device.map { mask != 0 && ($0 & mask) == (ip & mask) } ?? false
            candidates.append(LocalInterface(name: String(cString: entry.ifa_name), address: text, sameSubnet: sameSubnet))
        }
        return (candidates.first { $0.sameSubnet } ?? candidates.first { $0.name == "en0" } ?? candidates.first)?.address
    }
}
