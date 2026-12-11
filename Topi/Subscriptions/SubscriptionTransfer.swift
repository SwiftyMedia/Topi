//
//  SubscriptionTransfer.swift
//  Topi
//
//  Created by 686udjie on 11/12/2026.
//

import Foundation

/// A channel read from a subscriptions file
nonisolated struct TransferredChannel: Identifiable, Hashable {
    let id: String
    var title: String?
}

/// Reads and writes subscription lists: Google Takeout CSV, NewPipe and FreeTube exports, or anything listing channel links
/// Plain data work, so it runs anywhere rather than on the main actor
nonisolated enum SubscriptionTransfer {
    enum Format: String, CaseIterable, Identifiable {
        case takeoutCSV
        case newPipe

        var id: String { rawValue }

        var label: String {
            switch self {
            case .takeoutCSV: "Google Takeout (CSV)"
            case .newPipe: "NewPipe (JSON)"
            }
        }

        var fileName: String {
            switch self {
            case .takeoutCSV: "subscriptions.csv"
            case .newPipe: "newpipe_subscriptions.json"
            }
        }
    }

    // MARK: - Reading

    /// Channels in file order, each once; entries without a `UC…` channel id are skipped
    static func channels(in data: Data) -> [TransferredChannel] {
        let found: [TransferredChannel]
        if let json = try? JSONSerialization.jsonObject(with: data) {
            found = jsonChannels(json)
        } else {
            let text = String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
            let lines = text.split(whereSeparator: \.isNewline)
            let freeTube = lines.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
            found = !freeTube.isEmpty && freeTube.count == lines.count
                ? freeTube.flatMap(jsonChannels)
                : csvChannels(lines.map(String.init))
        }
        var seen = Set<String>()
        var merged: [TransferredChannel] = []
        for channel in found {
            if seen.insert(channel.id).inserted {
                merged.append(channel)
            } else if channel.title != nil, let index = merged.firstIndex(where: { $0.id == channel.id }),
                      merged[index].title == nil {
                merged[index].title = channel.title
            }
        }
        return merged
    }

    /// NewPipe `{subscriptions: [{url, name}]}`, FreeTube `{subscriptions: [{id, name}]}`, or any JSON holding channel links
    private static func jsonChannels(_ json: Any) -> [TransferredChannel] {
        if let object = json as? [String: Any], let list = object["subscriptions"] as? [[String: Any]] {
            return list.compactMap { entry in
                let source = [entry["id"], entry["url"], entry["channelId"]]
                    .compactMap { $0 as? String }
                    .lazy.compactMap(channelId(in:)).first
                guard let id = source else { return nil }
                return TransferredChannel(id: id, title: title(entry["name"] as? String))
            }
        }
        if let array = json as? [Any] {
            return array.flatMap(jsonChannels)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return channelIds(in: text).map { TransferredChannel(id: $0, title: nil) }
    }

    /// Takeout rows are `id,url,title`; other lists contribute any channel id they mention
    private static func csvChannels(_ lines: [String]) -> [TransferredChannel] {
        lines.flatMap { line -> [TransferredChannel] in
            let fields = csvFields(line)
            if let first = fields.first, let id = channelId(exact: first) {
                return [TransferredChannel(id: id, title: fields.count >= 3 ? title(fields[2]) : nil)]
            }
            return channelIds(in: line).map { TransferredChannel(id: $0, title: nil) }
        }
    }

    private static func csvFields(_ line: String) -> [String] {
        var fields: [String] = []
        var field = ""
        var quoted = false
        var iterator = line.makeIterator()
        while let character = iterator.next() {
            switch character {
            case "\"" where quoted:
                // A doubled quote inside quotes is a literal one
                if let next = iterator.next() {
                    if next == "\"" {
                        field.append("\"")
                    } else {
                        quoted = false
                        if next == "," {
                            fields.append(field)
                            field = ""
                        } else {
                            field.append(next)
                        }
                    }
                } else {
                    quoted = false
                }
            case "\"" where field.isEmpty:
                quoted = true
            case "," where !quoted:
                fields.append(field)
                field = ""
            default:
                field.append(character)
            }
        }
        fields.append(field)
        return fields.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static let idPattern = #/UC[0-9A-Za-z_-]{22}/#

    private static func channelId(exact text: String) -> String? {
        text.wholeMatch(of: idPattern).map { String($0.output) }
    }

    private static func channelId(in text: String) -> String? {
        text.firstMatch(of: idPattern).map { String($0.output) }
    }

    private static func channelIds(in text: String) -> [String] {
        text.matches(of: idPattern).map { String($0.output) }
    }

    private static func title(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    // MARK: - Writing

    static func data(for channels: [TransferredChannel], as format: Format) -> Data {
        switch format {
        case .takeoutCSV:
            var text = "Channel Id,Channel Url,Channel Title\n"
            for channel in channels {
                text += "\(channel.id),http://www.youtube.com/channel/\(channel.id),\(csvEscaped(channel.title ?? ""))\n"
            }
            return Data(text.utf8)
        case .newPipe:
            let object: [String: Any] = [
                "app_version": "0.27.6",
                "app_version_int": 1_000,
                "subscriptions": channels.map { channel in
                    [
                        "service_id": 0,
                        "url": "https://www.youtube.com/channel/\(channel.id)",
                        "name": channel.title ?? ""
                    ] as [String: Any]
                }
            ]
            let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return (try? JSONSerialization.data(withJSONObject: object, options: options)) ?? Data()
        }
    }

    /// Writes the export to a temporary file for the share sheet
    static func exportFile(for channels: [TransferredChannel], as format: Format) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SubscriptionExport", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(format.fileName)
        try data(for: channels, as: format).write(to: url, options: .atomic)
        return url
    }

    private static func csvEscaped(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
