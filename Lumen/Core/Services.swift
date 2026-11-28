import CryptoKit
import Foundation

/// Community-sourced sponsor segments (sponsor.ajay.app). Lumen asks with
/// the first characters of the video's hash, so the server never learns
/// which video is playing.
enum SponsorBlock {
    static func segments(for videoID: String) async -> [SponsorSegment] {
        let digest = SHA256.hash(data: Data(videoID.utf8)).map { String(format: "%02x", $0) }.joined()
        let categories = SponsorCategory.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(digest.prefix(4))")!
        components.queryItems = [
            .init(name: "categories", value: "[\(categories)]"),
            .init(name: "actionTypes", value: "[\"skip\"]"),
        ]
        guard let url = components.url,
              let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSON(data: result.0) else { return [] }
        let match = json.array.first { $0["videoID"].string == videoID }
        return (match?["segments"].array ?? []).compactMap { s in
            guard let category = s["category"].string.flatMap(SponsorCategory.init(rawValue:)),
                  let start = s["segment"][0].double, let end = s["segment"][1].double, end > start else { return nil }
            return SponsorSegment(id: s["UUID"].string ?? "\(start)", category: category, start: start, end: end)
        }.sorted { $0.start < $1.start }
    }
}

/// Like and dislike estimates from the Return YouTube Dislike project.
enum Dislikes {
    static func votes(for videoID: String) async -> VoteCounts? {
        guard let url = URL(string: "https://returnyoutubedislikeapi.com/votes?videoId=\(videoID)"),
              let result = try? await URLSession.shared.data(from: url),
              let json = try? JSON(data: result.0),
              let likes = json["likes"].int, let dislikes = json["dislikes"].int else { return nil }
        return VoteCounts(likes: likes, dislikes: dislikes)
    }
}

/// A channel's public upload feed. It needs no account and no API quota.
enum ChannelFeed {
    static func latest(channelID: String) async -> [Video] {
        guard let url = URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelID)"),
              let result = try? await URLSession.shared.data(from: url) else { return [] }
        let parser = FeedParser()
        let xml = XMLParser(data: result.0)
        xml.delegate = parser
        xml.parse()
        return parser.videos
    }

    private final class FeedParser: NSObject, XMLParserDelegate {
        var videos: [Video] = []
        private var current: [String: String]?
        private var text = ""
        private var channelName: String?
        private var inEntry = false
        private var inAuthor = false
        private static let dates: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime]
            return f
        }()

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "entry": inEntry = true; current = [:]
            case "author": inAuthor = true
            case "link" where inEntry: current?["link"] = attributes["href"]
            case "media:thumbnail" where inEntry: current?["thumb"] = attributes["url"]
            case "media:statistics" where inEntry: current?["views"] = attributes["views"]
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "author": inAuthor = false
            case "name" where inAuthor:
                if inEntry { current?["author"] = value } else { channelName = value }
            case "yt:videoId", "yt:channelId", "title", "published":
                if inEntry { current?[name] = value }
            case "entry":
                inEntry = false
                if let e = current, let id = e["yt:videoId"] {
                    let date = e["published"].flatMap { Self.dates.date(from: $0) }
                    let views = e["views"].flatMap(Int.init)
                    videos.append(Video(
                        id: id,
                        title: e["title"] ?? "",
                        channelName: e["author"] ?? channelName,
                        channelID: e["yt:channelId"],
                        thumbnail: URL(string: "https://i.ytimg.com/vi/\(id)/hq720.jpg"),
                        viewsText: views.map { Format.compact($0) + " views" },
                        publishedText: date.map(Format.relative),
                        publishedDate: date,
                        isShort: e["link"]?.contains("/shorts/") ?? false
                    ))
                }
                current = nil
            default: break
            }
            text = ""
        }
    }
}

/// WebVTT captions, cleaned up for Lumen's own caption view.
struct CaptionCue: Hashable, Sendable {
    var start: Double
    var end: Double
    var text: String
}

enum Captions {
    static func load(_ track: CaptionTrack, translateTo language: String? = nil) async -> [CaptionCue] {
        guard var components = URLComponents(url: track.url, resolvingAgainstBaseURL: false) else { return [] }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "fmt" || $0.name == "tlang" }
        items.append(.init(name: "fmt", value: "vtt"))
        if let language { items.append(.init(name: "tlang", value: language)) }
        components.queryItems = items
        guard let url = components.url,
              let result = try? await URLSession.shared.data(from: url) else { return [] }
        return parse(String(decoding: result.0, as: UTF8.self))
    }

    static func parse(_ vtt: String) -> [CaptionCue] {
        var cues: [CaptionCue] = []
        let blocks = vtt.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        var previousLines: [String] = []
        for block in blocks {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timing].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = time(parts[0]),
                  let end = time(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "") else { continue }
            var text = lines[(timing + 1)...]
                .map { strip($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            // Auto captions repeat the previous line as a scrolling first line.
            if let first = text.first, previousLines.last == first, text.count > 1 { text.removeFirst() }
            guard !text.isEmpty, end - start > 0.05 else { continue }
            previousLines = text
            cues.append(CaptionCue(start: start, end: end, text: text.joined(separator: "\n")))
        }
        return cues
    }

    private static func strip(_ line: String) -> String {
        line.replacing(#/<[^>]+>/#, with: "")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private static func time(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count >= 2 else { return nil }
        var total = 0.0
        for part in parts {
            guard let n = Double(part) else { return nil }
            total = total * 60 + n
        }
        return total
    }
}
