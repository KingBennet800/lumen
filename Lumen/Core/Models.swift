import Foundation

struct Video: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var channelName: String?
    var channelID: String?
    var channelAvatar: URL?
    var thumbnail: URL?
    var durationText: String?
    var viewsText: String?
    var publishedText: String?
    var publishedDate: Date?
    var isLive = false
    var isShort = false
    var isUpcoming = false
    var lengthSeconds: Int?

    var thumbnailURL: URL {
        thumbnail ?? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")!
    }

    /// Big artwork for heroes and the player background.
    var largeThumbnailURL: URL {
        URL(string: "https://i.ytimg.com/vi/\(id)/hq720.jpg")!
    }

    var watchURL: URL { URL(string: "https://www.youtube.com/watch?v=\(id)")! }

    /// "1.2M views · 3 days ago"
    var statsLine: String {
        [viewsText, publishedText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Fills gaps in this video with what `other` knows.
    func merged(with other: Video) -> Video {
        var v = self
        if v.title.isEmpty { v.title = other.title }
        v.channelName = v.channelName ?? other.channelName
        v.channelID = v.channelID ?? other.channelID
        v.channelAvatar = v.channelAvatar ?? other.channelAvatar
        v.thumbnail = v.thumbnail ?? other.thumbnail
        v.durationText = v.durationText ?? other.durationText
        v.viewsText = v.viewsText ?? other.viewsText
        v.publishedText = v.publishedText ?? other.publishedText
        v.publishedDate = v.publishedDate ?? other.publishedDate
        v.lengthSeconds = v.lengthSeconds ?? other.lengthSeconds
        return v
    }
}

struct ChannelSummary: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var avatar: URL?
    var subscribersText: String?
    var handle: String?
    var videoCountText: String?
}

struct PlaylistSummary: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var thumbnail: URL?
    var videoCountText: String?
    var channelName: String?
    var firstVideoID: String?

    var isMix: Bool { id.hasPrefix("RD") }
}

enum FeedItem: Identifiable, Hashable, Sendable {
    case video(Video)
    case channel(ChannelSummary)
    case playlist(PlaylistSummary)

    var id: String {
        switch self {
        case .video(let v): return "v:" + v.id
        case .channel(let c): return "c:" + c.id
        case .playlist(let p): return "p:" + p.id
        }
    }

    var asVideo: Video? {
        if case .video(let v) = self { return v }
        return nil
    }
}

struct FeedSection: Identifiable, Hashable, Sendable {
    var id: String
    var title: String?
    var items: [FeedItem]
    var isShorts = false

    var videos: [Video] { items.compactMap(\.asVideo) }
}

struct FeedPage: Sendable {
    var sections: [FeedSection] = []
    var continuation: String?
    var adsBlocked = 0

    var items: [FeedItem] { sections.flatMap(\.items) }
    var videos: [Video] { items.compactMap(\.asVideo) }
}

struct Chapter: Identifiable, Hashable, Sendable {
    var title: String
    var start: Double
    var thumbnail: URL?
    var id: Double { start }
}

struct VideoDetails: Sendable {
    var video: Video
    var description: String
    var likesText: String?
    var likeCount: Int?
    var dateText: String?
    var fullViewsText: String?
    var channel: ChannelSummary?
    var chapters: [Chapter] = []
    var related: [FeedItem] = []
    var relatedContinuation: String?
    var commentsToken: String?
    var commentsCountText: String?
    var nextVideoID: String?
    var adsBlocked = 0
}

struct Comment: Identifiable, Hashable, Sendable {
    var id: String
    var author: String
    var authorAvatar: URL?
    var authorChannelID: String?
    var text: String
    var published: String?
    var likes: String?
    var replyCount: Int
    var repliesToken: String?
    var isCreator = false
    var isVerified = false
    var isPinned = false
    var isHearted = false
}

struct CommentSort: Hashable, Sendable {
    var title: String
    var token: String
}

struct CommentPage: Sendable {
    var comments: [Comment] = []
    var continuation: String?
    var countText: String?
    var sorts: [CommentSort] = []
}

struct ChannelTab: Hashable, Identifiable, Sendable {
    var title: String
    var params: String
    var id: String { title }
}

struct ChannelPage: Sendable {
    var channel: ChannelSummary
    var banner: URL?
    var description: String?
    var tabs: [ChannelTab] = []
    var content = FeedPage()
}

struct PlaylistPage: Sendable {
    var id: String
    var title: String
    var author: String?
    var videoCountText: String?
    var description: String?
    var videos: [Video] = []
    var continuation: String?
}

// MARK: - Streams

struct StreamFormat: Hashable, Sendable {
    var itag: Int
    var url: URL
    var mimeType: String
    var codecs: String
    var width: Int?
    var height: Int?
    var fps: Int?
    var bitrate: Int
    var averageBitrate: Int?
    var contentLength: Int?
    var initRange: ClosedRange<Int>?
    var indexRange: ClosedRange<Int>?
    var qualityLabel: String?
    var audioTrackID: String?
    var audioTrackName: String?
    var isDefaultAudio = true
    var isDrc = false
    var isHDR = false

    var isVideo: Bool { mimeType.hasPrefix("video/") }
    var isAudio: Bool { mimeType.hasPrefix("audio/") }
    var isMP4: Bool { mimeType.contains("mp4") }
    var isAVC: Bool { codecs.hasPrefix("avc1") }
    var isAV1: Bool { codecs.hasPrefix("av01") }
    var isAAC: Bool { codecs.hasPrefix("mp4a") }
    var canSynthesizeHLS: Bool { isMP4 && initRange != nil && indexRange != nil }
}

struct AudioTrack: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var isDefault: Bool
}

struct CaptionTrack: Identifiable, Hashable, Sendable {
    var name: String
    var languageCode: String
    var url: URL
    var isAuto: Bool
    var id: String { languageCode + (isAuto ? ".auto" : "") }
}

struct PlayerData: Sendable {
    var videoID: String
    var title: String
    var channelName: String?
    var channelID: String?
    var duration: Double
    var isLive: Bool
    var hlsURL: URL?
    var formats: [StreamFormat]
    var progressive: [StreamFormat]
    var captions: [CaptionTrack]
    var viewCount: Int?
    var shortDescription: String?

    var audioTracks: [AudioTrack] {
        var seen = Set<String>()
        var tracks: [AudioTrack] = []
        for f in formats where f.isAudio && f.isAAC {
            guard let id = f.audioTrackID, !seen.contains(id) else { continue }
            seen.insert(id)
            tracks.append(AudioTrack(id: id, name: f.audioTrackName ?? id, isDefault: f.isDefaultAudio))
        }
        return tracks
    }
}

// MARK: - Extras

enum SponsorCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case sponsor, selfpromo, interaction, intro, outro, preview, filler
    case musicOfftopic = "music_offtopic"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sponsor: return "Sponsor"
        case .selfpromo: return "Self-promotion"
        case .interaction: return "Like & subscribe reminder"
        case .intro: return "Intro"
        case .outro: return "Endcards & credits"
        case .preview: return "Preview & recap"
        case .filler: return "Tangents & filler"
        case .musicOfftopic: return "Non-music section"
        }
    }
}

struct SponsorSegment: Identifiable, Hashable, Sendable {
    var id: String
    var category: SponsorCategory
    var start: Double
    var end: Double
}

struct VoteCounts: Sendable {
    var likes: Int
    var dislikes: Int
}
