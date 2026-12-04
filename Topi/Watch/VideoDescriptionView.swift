//
//  VideoDescriptionView.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// What tapping a link in a video description does inside Topi.
enum DescriptionLinkAction: Equatable {
    /// A timestamp in the current video.
    case seek(seconds: Int)
    case playVideo(videoId: String, startSeconds: Int?)
    case openChannel(channelId: String)
    case openPlaylist(playlistId: String)
    /// Anything else opens in the browser.
    case openURL(URL)
}

/// Builds the tappable description text and maps its links back to
/// in-app actions. In-app targets use a private URL scheme that never
/// leaves the app (the text's `openURL` handler intercepts it).
enum DescriptionLinks {
    private static let scheme = "topi-description"

    static func attributedString(for details: YouTubeVideoDetails, currentVideoId: String) -> AttributedString {
        var result = AttributedString(details.description)
        for link in details.descriptionLinks {
            guard let url = url(for: link.target, currentVideoId: currentVideoId),
                  let stringRange = link.range(in: details.description),
                  let range = Range<AttributedString.Index>(stringRange, in: result) else { continue }
            result[range].link = url
            result[range].foregroundColor = TopiTheme.link
        }
        return result
    }

    static func action(for url: URL, currentVideoId: String) -> DescriptionLinkAction? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary(
            (components?.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )

        if url.scheme == scheme {
            switch url.host {
            case "seek":
                return query["t"].flatMap(Int.init).map { .seek(seconds: $0) }
            case "watch":
                guard let videoId = query["v"] else { return nil }
                return .playVideo(videoId: videoId, startSeconds: query["t"].flatMap(Int.init))
            case "channel":
                return query["id"].map { .openChannel(channelId: $0) }
            case "playlist":
                return query["id"].map { .openPlaylist(playlistId: $0) }
            default:
                return nil
            }
        }

        // Plain YouTube links in descriptions open in Topi, not Safari.
        if let videoId = youTubeVideoId(in: url) {
            let start = query["t"].flatMap(seconds(fromTimeParameter:))
            if videoId == currentVideoId, let start {
                return .seek(seconds: start)
            }
            return .playVideo(videoId: videoId, startSeconds: start)
        }
        if let host = url.host, host.hasSuffix("youtube.com"), url.path == "/playlist", let list = query["list"] {
            return .openPlaylist(playlistId: list)
        }
        return .openURL(url)
    }

    private static func url(for target: YouTubeTextLink.Target, currentVideoId: String) -> URL? {
        switch target {
        case .url(let string):
            guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return nil }
            return url
        case .video(let videoId, let startSeconds):
            if videoId == currentVideoId, let startSeconds {
                return URL(string: "\(scheme)://seek?t=\(startSeconds)")
            }
            let time = startSeconds.map { "&t=\($0)" } ?? ""
            return URL(string: "\(scheme)://watch?v=\(videoId)\(time)")
        case .browse(let browseId, _):
            if browseId.hasPrefix("UC") {
                return URL(string: "\(scheme)://channel?id=\(browseId)")
            }
            if browseId.hasPrefix("VL") {
                return URL(string: "\(scheme)://playlist?id=\(browseId.dropFirst(2))")
            }
            // Hashtag and other browse pages have no screen in Topi yet.
            return nil
        }
    }

    private static func youTubeVideoId(in url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        if host == "youtu.be" {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : id
        }
        guard host.hasSuffix("youtube.com") else { return nil }
        if url.path == "/watch" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "v" }?.value
        }
        if url.path.hasPrefix("/shorts/") {
            let id = String(url.path.dropFirst("/shorts/".count))
            return id.isEmpty ? nil : id
        }
        return nil
    }

    /// `t=65`, `t=65s` or `t=1m5s` → 65.
    private static func seconds(fromTimeParameter value: String) -> Int? {
        if let plain = Int(value) { return plain }
        var total = 0
        var number = ""
        for character in value {
            if character.isNumber {
                number.append(character)
                continue
            }
            guard let amount = Int(number) else { return nil }
            switch character {
            case "h": total += amount * 3600
            case "m": total += amount * 60
            case "s": total += amount
            default: return nil
            }
            number = ""
        }
        return number.isEmpty ? total : nil
    }
}

/// Full description with tappable timestamps, links and channel mentions.
struct VideoDescriptionText: View {
    let details: YouTubeVideoDetails
    let currentVideoId: String
    let onAction: (DescriptionLinkAction) -> Void

    var body: some View {
        Text(DescriptionLinks.attributedString(for: details, currentVideoId: currentVideoId))
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                switch DescriptionLinks.action(for: url, currentVideoId: currentVideoId) {
                case .openURL, nil:
                    return .systemAction
                case .some(let action):
                    onAction(action)
                    return .handled
                }
            })
    }
}

/// Collapsed description box on the watch page; tapping it opens the full
/// description sheet.
struct VideoDescriptionPreview: View {
    let details: YouTubeVideoDetails
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 4) {
                if let headline {
                    Text(headline)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                if !details.description.isEmpty {
                    Text(details.description)
                        .font(.system(size: 13))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Text("more")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(TopiTheme.chip, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Description")
        .accessibilityHint("Shows the full description")
    }

    private var headline: AttributedString? {
        var parts: [AttributedString] = []
        if let date = details.dateText, !date.isEmpty {
            parts.append(AttributedString(date))
        }
        if !details.hashtags.isEmpty {
            var tags = AttributedString(details.hashtags.joined(separator: " "))
            tags.foregroundColor = TopiTheme.link
            parts.append(tags)
        }
        guard var line = parts.first else { return nil }
        for part in parts.dropFirst() {
            line += AttributedString("  ")
            line += part
        }
        return line
    }
}
