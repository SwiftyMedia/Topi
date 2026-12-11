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
    /// A hashtag's page; `params` come with links from YouTube's own text
    case openHashtag(tag: String, params: String?)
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
            guard let stringRange = link.range(in: details.description),
                  let url = url(for: link.target, text: details.description[stringRange], currentVideoId: currentVideoId),
                  let range = Range<AttributedString.Index>(stringRange, in: result) else { continue }
            result[range].link = url
            result[range].foregroundColor = TopiTheme.link
        }
        return result
    }

    /// The tags above a description, each opening its page
    static func attributedString(hashtags: [String]) -> AttributedString {
        var result = AttributedString()
        for (index, tag) in hashtags.enumerated() {
            if index > 0 { result += AttributedString(" ") }
            let name = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
            result += hashtagURL(tag: name, params: nil).map { linked(tag, to: $0) } ?? AttributedString(tag)
        }
        return result
    }

    private static func hashtagURL(tag: String, params: String?) -> URL? {
        guard !tag.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "hashtag"
        components.queryItems = [URLQueryItem(name: "tag", value: tag)]
            + (params.map { [URLQueryItem(name: "params", value: $0)] } ?? [])
        return components.url
    }

    /// A comment's text with its links and timestamps tappable
    static func attributedString(for runs: [CommentTextRun]) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            switch run {
            case .text(let text):
                result += AttributedString(text)
            case .link(let text, let url):
                result += linked(text, to: url)
            case .timestamp(let text, let seconds, let videoId):
                let url = videoId.map { URL(string: "\(scheme)://watch?v=\($0)&t=\(Int(seconds))") }
                    ?? URL(string: "\(scheme)://seek?t=\(Int(seconds))")
                result += url.map { linked(text, to: $0) } ?? AttributedString(text)
            }
        }
        return result
    }

    private static func linked(_ text: String, to url: URL) -> AttributedString {
        var part = AttributedString(text)
        part.link = url
        part.foregroundColor = TopiTheme.link
        return part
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
                let start = query["t"].flatMap(Int.init)
                if videoId == currentVideoId, let start {
                    return .seek(seconds: start)
                }
                return .playVideo(videoId: videoId, startSeconds: start)
            case "channel":
                return query["id"].map { .openChannel(channelId: $0) }
            case "playlist":
                return query["id"].map { .openPlaylist(playlistId: $0) }
            case "hashtag":
                return query["tag"].map { .openHashtag(tag: $0, params: query["params"]) }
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
        if let host = url.host, host.hasSuffix("youtube.com"), url.pathComponents.count == 3,
           url.pathComponents[1] == "hashtag" {
            return .openHashtag(tag: url.pathComponents[2], params: nil)
        }
        if let host = url.host, host.hasSuffix("youtube.com"), url.pathComponents.count >= 3,
           url.pathComponents[1] == "channel", url.pathComponents[2].hasPrefix("UC") {
            return .openChannel(channelId: url.pathComponents[2])
        }
        return .openURL(url)
    }

    private static func url(for target: YouTubeTextLink.Target, text: Substring, currentVideoId: String) -> URL? {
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
        case .browse(let browseId, let params):
            if browseId.hasPrefix("UC") {
                return URL(string: "\(scheme)://channel?id=\(browseId)")
            }
            if browseId.hasPrefix("VL") {
                return URL(string: "\(scheme)://playlist?id=\(browseId.dropFirst(2))")
            }
            if browseId == YouTubeHashtagParser.browseId {
                return hashtagURL(tag: String(text.drop { $0 == "#" }), params: params)
            }
            // Other browse pages have no screen in Topi yet
            return nil
        }
    }

    /// youtube.com/@handle, which needs resolving to a channel id first
    static func isChannelHandle(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), host.hasSuffix("youtube.com") else { return false }
        return url.pathComponents.count >= 2 && url.pathComponents[1].hasPrefix("@")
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
    nonisolated private static func seconds(fromTimeParameter value: String) -> Int? {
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
            .handlesDescriptionLinks(currentVideoId: currentVideoId, onAction: onAction)
    }
}

extension View {
    /// Sends taps on in-app links to `onAction`; web links open in the browser
    func handlesDescriptionLinks(
        currentVideoId: String,
        onAction: @escaping (DescriptionLinkAction) -> Void
    ) -> some View {
        environment(\.openURL, OpenURLAction { url in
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
