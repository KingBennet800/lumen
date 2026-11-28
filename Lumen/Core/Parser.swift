import Foundation

/// Turns InnerTube responses into Lumen's models.
///
/// The walker is deliberately generic: it looks for the renderers it knows
/// anywhere in a response, so small layout changes on YouTube's side don't
/// break whole screens. Ads and shopping shelves are dropped on the way.
enum Parser {
    /// Renderers that only ever carry ads, promos or shopping.
    static let adRenderers: Set<String> = [
        "adSlotRenderer", "displayAdRenderer", "promotedSparklesWebRenderer",
        "promotedSparklesTextSearchRenderer", "searchPyvRenderer", "promotedVideoRenderer",
        "compactPromotedVideoRenderer", "inFeedAdLayoutRenderer", "bannerPromoRenderer",
        "statementBannerRenderer", "brandVideoShelfRenderer", "brandVideoSingletonRenderer",
        "actionCompanionAdRenderer", "adBreakServiceRenderer", "ticketShelfRenderer",
        "merchandiseShelfRenderer", "productListRenderer", "primetimePromoRenderer",
        "mealbarPromoRenderer", "movieOfferModuleRenderer", "compactMovieRenderer",
        "playerLegacyDesktopWatchAdsRenderer", "carouselAdRenderer", "videoMastheadAdV3Renderer",
        "shoppingCarouselRenderer", "inlineSurveyRenderer", "emergencyOnebox",
        "feedNudgeRenderer", "backgroundPromoRenderer", "searchRefinementCardRenderer",
    ]

    /// Branches that never hold feed items.
    private static let ignoredKeys: Set<String> = [
        "topbar", "responseContext", "frameworkUpdates", "header", "engagementPanels",
        "overlay", "microformat", "trackingParams", "loggingDirectives", "sidebar",
        "subMenu", "chipCloudRenderer", "feedFilterChipBarRenderer", "playerOverlays",
        "menu", "unifiedSharePanelRenderer", "playlistSidebarRenderer",
    ]

    private static let shelfKeys: Set<String> = [
        "richShelfRenderer", "shelfRenderer", "reelShelfRenderer", "gridShelfViewModel",
        "horizontalCardListRenderer", "expandedShelfContentsRenderer",
    ]

    // MARK: Feeds

    static func page(from json: JSON) -> FeedPage {
        var walker = Walker()
        walker.walk(json)
        walker.flush()
        var page = FeedPage(sections: walker.sections, continuation: walker.continuation, adsBlocked: walker.ads)
        // Number duplicate section ids so SwiftUI identity stays stable.
        var seen: [String: Int] = [:]
        for i in page.sections.indices {
            let base = page.sections[i].id
            let n = seen[base, default: 0]
            seen[base] = n + 1
            if n > 0 { page.sections[i].id = "\(base)#\(n)" }
        }
        return page
    }

    private struct Walker {
        var sections: [FeedSection] = []
        var loose: [FeedItem] = []
        var continuation: String?
        var ads = 0

        mutating func flush() {
            guard !loose.isEmpty else { return }
            sections.append(FeedSection(id: "items-\(sections.count)", title: nil, items: loose))
            loose = []
        }

        mutating func walk(_ json: JSON) {
            switch json {
            case .list(let list):
                for value in list { walk(value) }
            case .dictionary(let dict):
                // Objects that are a single renderer are the common case;
                // sort keys so traversal order is stable.
                for key in dict.keys.sorted() {
                    let value = dict[key]!
                    if Parser.ignoredKeys.contains(key) { continue }
                    if Parser.adRenderers.contains(key) { ads += 1; continue }
                    if key == "continuationItemRenderer" {
                        if let token = Parser.continuationToken(value) { continuation = token }
                        continue
                    }
                    if Parser.shelfKeys.contains(key) {
                        var inner = Walker()
                        inner.walk(value["contents"].exists ? value["contents"] : value["content"].exists ? value["content"] : value["items"].exists ? value["items"] : value["cards"])
                        inner.flush()
                        ads += inner.ads
                        let items = inner.sections.flatMap(\.items)
                        guard !items.isEmpty else { continue }
                        flush()
                        let title = Parser.shelfTitle(value)
                        let shorts = key == "reelShelfRenderer" || key == "gridShelfViewModel"
                            || items.allSatisfy { $0.asVideo?.isShort == true }
                        sections.append(FeedSection(id: (title ?? key) + "-\(sections.count)", title: title, items: items, isShorts: shorts))
                        continue
                    }
                    if let item = Parser.item(key: key, value: value) {
                        if Parser.isSponsored(value) { ads += 1; continue }
                        loose.append(item)
                        continue
                    }
                    if Parser.isItemKey(key) { continue }
                    walk(value)
                }
            default:
                break
            }
        }
    }

    static func shelfTitle(_ shelf: JSON) -> String? {
        shelf["title"].text
            ?? shelf["header"]["sectionHeaderViewModel"]["headline"]["content"].string
            ?? shelf["header"]["richListHeaderRenderer"]["title"].text
            ?? shelf["header"].first("title")?.text
    }

    static func continuationToken(_ renderer: JSON) -> String? {
        renderer["continuationEndpoint"].first("token")?.string
            ?? renderer["button"].first("token")?.string
            ?? renderer.first("token")?.string
    }

    private static let itemKeys: Set<String> = [
        "videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "playlistVideoRenderer",
        "playlistPanelVideoRenderer", "videoWithContextRenderer", "reelItemRenderer",
        "shortsLockupViewModel", "lockupViewModel", "channelRenderer", "gridChannelRenderer",
        "playlistRenderer", "gridPlaylistRenderer", "radioRenderer", "compactRadioRenderer",
        "compactPlaylistRenderer",
    ]

    static func isItemKey(_ key: String) -> Bool { itemKeys.contains(key) }

    static func item(key: String, value: JSON) -> FeedItem? {
        switch key {
        case "videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "playlistVideoRenderer",
             "playlistPanelVideoRenderer", "videoWithContextRenderer":
            return videoRenderer(value).map(FeedItem.video)
        case "reelItemRenderer":
            return reelItem(value).map(FeedItem.video)
        case "shortsLockupViewModel":
            return shortsLockup(value).map(FeedItem.video)
        case "lockupViewModel":
            return lockup(value)
        case "channelRenderer", "gridChannelRenderer":
            return channelRenderer(value).map(FeedItem.channel)
        case "playlistRenderer", "gridPlaylistRenderer", "radioRenderer", "compactRadioRenderer", "compactPlaylistRenderer":
            return playlistRenderer(value).map(FeedItem.playlist)
        default:
            return nil
        }
    }

    static func isSponsored(_ renderer: JSON) -> Bool {
        for badge in renderer["badges"].array {
            let label = badge["metadataBadgeRenderer"]["label"].string ?? ""
            let style = badge["metadataBadgeRenderer"]["style"].string ?? ""
            if label == "Ad" || label == "Sponsored" || style == "BADGE_STYLE_TYPE_AD" { return true }
        }
        return false
    }

    // MARK: Item renderers

    static func videoRenderer(_ j: JSON) -> Video? {
        guard let id = j["videoId"].string else { return nil }
        let owner = [j["longBylineText"], j["shortBylineText"], j["ownerText"]]
            .map { $0["runs"][0] }
            .first { $0["text"].exists } ?? .null
        let overlays = j["thumbnailOverlays"].array
        let timeStatus = overlays.first { $0["thumbnailOverlayTimeStatusRenderer"].exists }?["thumbnailOverlayTimeStatusRenderer"] ?? .null
        let overlayStyle = timeStatus["style"].string ?? ""
        let badges = j["badges"].array.map { $0["metadataBadgeRenderer"]["style"].string ?? "" }
        let views = j["shortViewCountText"].text ?? j["viewCountText"].text
        var duration = j["lengthText"].text ?? timeStatus["text"].text
        if duration == "SHORTS" || duration == "LIVE" { duration = nil }
        let isLive = badges.contains("BADGE_STYLE_TYPE_LIVE_NOW") || overlayStyle == "LIVE"
            || (views?.contains("watching") ?? false)
        let isShort = overlayStyle == "SHORTS" || j["navigationEndpoint"]["reelWatchEndpoint"].exists
        let length = j["lengthSeconds"].int ?? duration.flatMap(Format.seconds(fromClock:))
        return Video(
            id: id,
            title: j["title"].text ?? j["headline"].text ?? "",
            channelName: owner["text"].string,
            channelID: owner["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
            channelAvatar: j["channelThumbnailSupportedRenderers"]["channelThumbnailWithLinkRenderer"]["thumbnail"].bestImageURL
                ?? j["channelThumbnail"].bestImageURL,
            thumbnail: j["thumbnail"].bestImageURL,
            durationText: duration,
            viewsText: views.map(normalizedViews),
            publishedText: j["publishedTimeText"].text,
            isLive: isLive,
            isShort: isShort,
            isUpcoming: j["upcomingEventData"].exists,
            lengthSeconds: length
        )
    }

    static func reelItem(_ j: JSON) -> Video? {
        guard let id = j["videoId"].string else { return nil }
        return Video(id: id, title: j["headline"].text ?? "", thumbnail: j["thumbnail"].bestImageURL,
                     viewsText: j["viewCountText"].text, isShort: true)
    }

    static func shortsLockup(_ j: JSON) -> Video? {
        let id = j["onTap"]["innertubeCommand"]["reelWatchEndpoint"]["videoId"].string
            ?? j["entityId"].string?.replacingOccurrences(of: "shorts-shelf-item-", with: "")
        guard let id, !id.isEmpty else { return nil }
        return Video(
            id: id,
            title: j["overlayMetadata"]["primaryText"]["content"].string ?? "",
            thumbnail: j["thumbnailViewModel"]["thumbnailViewModel"]["image"].bestImageURL
                ?? j["thumbnail"].bestImageURL ?? j.first("image")?.bestImageURL,
            viewsText: j["overlayMetadata"]["secondaryText"]["content"].string,
            isShort: true
        )
    }

    static func lockup(_ j: JSON) -> FeedItem? {
        guard let contentID = j["contentId"].string else { return nil }
        let type = j["contentType"].string ?? ""
        let meta = j["metadata"]["lockupMetadataViewModel"]
        let title = meta["title"]["content"].string ?? ""
        let rows = meta["metadata"]["contentMetadataViewModel"]["metadataRows"].array
            .filter { $0["isSpacerRow"].bool != true }
            .map { row in row["metadataParts"].array.compactMap { $0["text"]["content"].string } }
            .filter { !$0.isEmpty }
        let image = j["contentImage"]
        let thumbnail = image["thumbnailViewModel"]["image"].bestImageURL
            ?? image["collectionThumbnailViewModel"]["primaryThumbnail"]["thumbnailViewModel"]["image"].bestImageURL
            ?? image.first("image")?.bestImageURL
        let badgeViews = image.all("thumbnailBadgeViewModel")
        let badgeTexts = badgeViews.compactMap { $0["text"].string }
        let channelID = meta.all("browseId").compactMap(\.string).first { $0.hasPrefix("UC") }
        let avatar = meta["image"]["decoratedAvatarViewModel"]["avatar"]["avatarViewModel"]["image"].bestImageURL

        if type.contains("VIDEO") || (type.isEmpty && contentID.count == 11) {
            var channelName: String?
            var stats: [String] = []
            if rows.count >= 2 {
                channelName = rows[0].first
                stats = rows[rows.count - 1]
            } else if let only = rows.first {
                if only.count >= 2 || only.first.map(looksLikeStat) == true { stats = only } else { channelName = only.first }
            }
            let duration = badgeTexts.first { $0.range(of: #"^\d+(:\d+)+$"#, options: .regularExpression) != nil }
            let isLive = badgeTexts.contains { $0.uppercased() == "LIVE" }
                || badgeViews.contains { ($0["badgeStyle"].string ?? "").contains("LIVE") }
                || stats.contains { $0.contains("watching") }
            return .video(Video(
                id: contentID,
                title: title,
                channelName: channelName,
                channelID: channelID,
                channelAvatar: avatar,
                thumbnail: thumbnail,
                durationText: duration,
                viewsText: stats.first.map(normalizedViews),
                publishedText: stats.count > 1 ? stats[1] : nil,
                isLive: isLive,
                lengthSeconds: duration.flatMap(Format.seconds(fromClock:))
            ))
        }
        if type.contains("CHANNEL") {
            return .channel(ChannelSummary(id: contentID, name: title, avatar: thumbnail ?? avatar,
                                           subscribersText: rows.flatMap { $0 }.first { $0.contains("subscriber") }))
        }
        // Playlists, mixes, podcasts and albums.
        let firstVideo = j.first("watchEndpoint")?["videoId"].string
        let count = badgeTexts.first { $0.contains("video") || $0.contains("episode") || $0.contains("lesson") }
            ?? rows.flatMap { $0 }.first { $0.contains("video") }
        return .playlist(PlaylistSummary(
            id: contentID,
            title: title,
            thumbnail: thumbnail,
            videoCountText: count ?? (contentID.hasPrefix("RD") ? "Mix" : nil),
            channelName: rows.first?.first,
            firstVideoID: firstVideo
        ))
    }

    static func channelRenderer(_ j: JSON) -> ChannelSummary? {
        guard let id = j["channelId"].string else { return nil }
        let a = j["subscriberCountText"].text
        let b = j["videoCountText"].text
        // Search results put the handle where the subscriber count used to be.
        let subscribers = [a, b].compactMap { $0 }.first { $0.contains("subscriber") }
        let handle = [a, b].compactMap { $0 }.first { $0.hasPrefix("@") }
        return ChannelSummary(
            id: id,
            name: j["title"].text ?? "",
            avatar: j["thumbnail"].bestImageURL,
            subscribersText: subscribers,
            handle: handle,
            videoCountText: [a, b].compactMap { $0 }.first { $0.contains("video") }
        )
    }

    static func playlistRenderer(_ j: JSON) -> PlaylistSummary? {
        guard let id = j["playlistId"].string else { return nil }
        let thumb = j["thumbnails"][0].bestImageURL ?? j["thumbnail"].bestImageURL
            ?? j["thumbnailRenderer"].first("thumbnail")?.bestImageURL
        let count = j["videoCountText"].text ?? j["videoCountShortText"].text
            ?? j["videoCount"].string.map { "\($0) videos" }
        return PlaylistSummary(
            id: id,
            title: j["title"].text ?? "",
            thumbnail: thumb,
            videoCountText: count,
            channelName: j["shortBylineText"].text ?? j["longBylineText"].text,
            firstVideoID: j["navigationEndpoint"]["watchEndpoint"]["videoId"].string
        )
    }

    private static func looksLikeStat(_ s: String) -> Bool {
        s.contains("view") || s.contains("watching") || s.contains("ago")
    }

    /// Related videos say "2.5B" where search says "2.5B views".
    static func normalizedViews(_ s: String) -> String {
        if s.range(of: "[A-Za-z]{3,}", options: .regularExpression) == nil { return s + " views" }
        return s
    }

    // MARK: Watch page

    static func details(from json: JSON, videoID: String) -> VideoDetails {
        let results = json["contents"]["twoColumnWatchNextResults"]
        let primaryContents = results["results"]["results"]["contents"].array
        let primary = primaryContents.first { $0["videoPrimaryInfoRenderer"].exists }?["videoPrimaryInfoRenderer"] ?? .null
        let secondary = primaryContents.first { $0["videoSecondaryInfoRenderer"].exists }?["videoSecondaryInfoRenderer"] ?? .null
        let owner = secondary["owner"]["videoOwnerRenderer"]
        let viewCount = primary["viewCount"]["videoViewCountRenderer"]

        let channel: ChannelSummary? = owner["navigationEndpoint"]["browseEndpoint"]["browseId"].string.map { id in
            ChannelSummary(id: id, name: owner["title"].text ?? "", avatar: owner["thumbnail"].bestImageURL,
                           subscribersText: owner["subscriberCountText"].text)
        }
        var video = Video(
            id: videoID,
            title: primary["title"].text ?? "",
            channelName: channel?.name,
            channelID: channel?.id,
            channelAvatar: channel?.avatar,
            viewsText: viewCount["extraShortViewCount"].text.map { $0 + " views" } ?? viewCount["viewCount"].text,
            publishedText: primary["relativeDateText"].text
        )
        video.isLive = viewCount["isLive"].bool ?? false

        let actions = primary["videoActions"]
        let likesText = actions.first("likeCountIfIndifferent")?["content"].string
            ?? actions.first("likeCountWithLikeText")?.string
        let likeCount = actions.first("likeCountIfIndifferentNumber")?.int

        let related = page(from: results["secondaryResults"])
        let commentSection = primaryContents.first { $0["itemSectionRenderer"]["sectionIdentifier"].string == "comment-item-section" }
        var commentsToken = commentSection?.first("token")?.string
        var commentsCount: String?
        for panel in json["engagementPanels"].array {
            let p = panel["engagementPanelSectionListRenderer"]
            guard (p["panelIdentifier"].string ?? p["targetId"].string ?? "").contains("comments") else { continue }
            commentsToken = commentsToken ?? p["content"].first("token")?.string
            commentsCount = p["header"]["engagementPanelTitleHeaderRenderer"]["contextualInfo"].text
        }

        return VideoDetails(
            video: video,
            description: secondary["attributedDescription"]["content"].string ?? secondary["description"].text ?? "",
            likesText: likesText,
            likeCount: likeCount,
            dateText: primary["dateText"].text,
            fullViewsText: viewCount["viewCount"].text,
            channel: channel,
            chapters: chapters(from: json),
            related: related.items,
            relatedContinuation: related.continuation,
            commentsToken: commentsToken,
            commentsCountText: commentsCount,
            nextVideoID: results["autoplay"]["autoplay"]["sets"][0]["autoplayVideo"]["watchEndpoint"]["videoId"].string,
            adsBlocked: related.adsBlocked + countAds(in: json)
        )
    }

    static func chapters(from json: JSON) -> [Chapter] {
        var chapters = json.all("chapterRenderer").compactMap { c -> Chapter? in
            guard let ms = c["timeRangeStartMillis"].double else { return nil }
            return Chapter(title: c["title"].text ?? "", start: ms / 1000, thumbnail: c["thumbnail"].bestImageURL)
        }
        if chapters.isEmpty {
            for panel in json["engagementPanels"].array {
                let id = panel["engagementPanelSectionListRenderer"]["panelIdentifier"].string ?? ""
                guard id.contains("chapters") else { continue }
                chapters = panel.all("macroMarkersListItemRenderer").compactMap { m in
                    guard let start = m["onTap"]["watchEndpoint"]["startTimeSeconds"].double else { return nil }
                    return Chapter(title: m["title"].text ?? "", start: start, thumbnail: m["thumbnail"].bestImageURL)
                }
            }
        }
        var seen = Set<Double>()
        return chapters.filter { seen.insert($0.start).inserted }.sorted { $0.start < $1.start }
    }

    /// Chapters written as "00:00 Intro" lines in a description.
    static func chapters(fromDescription text: String) -> [Chapter] {
        var found: [Chapter] = []
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let match = trimmed.firstMatch(of: #/^\(?((?:\d{1,2}:)?\d{1,2}:\d{2})\)?\s*[-–—:|]?\s*(.+)$/#) else { continue }
            guard let start = Format.seconds(fromClock: String(match.1)) else { continue }
            found.append(Chapter(title: String(match.2), start: Double(start)))
        }
        guard found.count >= 3, found.first?.start == 0 else { return [] }
        return found
    }

    static func countAds(in json: JSON) -> Int {
        var count = 0
        func visit(_ j: JSON) {
            switch j {
            case .dictionary(let dict):
                for (k, v) in dict {
                    if adRenderers.contains(k) { count += 1 } else { visit(v) }
                }
            case .list(let list):
                list.forEach(visit)
            default:
                break
            }
        }
        visit(json["contents"])
        for panel in json["engagementPanels"].array {
            if (panel["engagementPanelSectionListRenderer"]["panelIdentifier"].string ?? "").contains("ads") { count += 1 }
        }
        return count
    }

    // MARK: Comments

    static func comments(from json: JSON) -> CommentPage {
        var entities: [String: JSON] = [:]
        for mutation in json["frameworkUpdates"]["entityBatchUpdate"]["mutations"].array {
            if let key = mutation["entityKey"].string, mutation["payload"]["commentEntityPayload"].exists {
                entities[key] = mutation["payload"]["commentEntityPayload"]
            }
        }
        var page = CommentPage()
        let endpoints = json["onResponseReceivedEndpoints"].array
        for endpoint in endpoints {
            let action = endpoint["reloadContinuationItemsCommand"].exists ? endpoint["reloadContinuationItemsCommand"] : endpoint["appendContinuationItemsAction"]
            for item in action["continuationItems"].array {
                if item["commentsHeaderRenderer"].exists {
                    let header = item["commentsHeaderRenderer"]
                    page.countText = header["countText"].text
                    page.sorts = header["sortMenu"]["sortFilterSubMenuRenderer"]["subMenuItems"].array.compactMap { s in
                        guard let t = s["title"].string, let token = s["serviceEndpoint"].first("token")?.string else { return nil }
                        return CommentSort(title: t, token: token)
                    }
                } else if item["commentThreadRenderer"].exists {
                    let thread = item["commentThreadRenderer"]
                    let vm = thread["commentViewModel"]["commentViewModel"]
                    guard let key = vm["commentKey"].string, let entity = entities[key] else { continue }
                    var parsed = Parser.comment(from: entity, viewModel: vm)
                    parsed.repliesToken = thread["replies"]["commentRepliesRenderer"].first("token")?.string
                    page.comments.append(parsed)
                } else if item["commentViewModel"].exists {
                    // Replies come back as bare view models.
                    let vm = item["commentViewModel"]
                    guard let key = vm["commentKey"].string, let entity = entities[key] else { continue }
                    page.comments.append(Parser.comment(from: entity, viewModel: vm))
                } else if item["continuationItemRenderer"].exists {
                    page.continuation = continuationToken(item["continuationItemRenderer"])
                }
            }
        }
        return page
    }

    private static func comment(from e: JSON, viewModel vm: JSON) -> Comment {
        let p = e["properties"]
        let author = e["author"]
        let toolbar = e["toolbar"]
        let replies = toolbar["replyCount"].string.flatMap { Format.count(fromAbbreviated: $0) } ?? 0
        return Comment(
            id: p["commentId"].string ?? UUID().uuidString,
            author: author["displayName"].string ?? "",
            authorAvatar: author["avatarThumbnailUrl"].string.flatMap(URL.init(string:)),
            authorChannelID: author["channelId"].string,
            text: p["content"]["content"].string ?? "",
            published: p["publishedTime"].string,
            likes: toolbar["likeCountNotliked"].string.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 },
            replyCount: replies,
            isCreator: author["isCreator"].bool ?? false,
            isVerified: author["isVerified"].bool ?? false,
            isPinned: vm["pinnedText"].exists,
            isHearted: toolbar["heartState"].string == "TOOLBAR_HEART_STATE_HEARTED"
        )
    }

    // MARK: Channels and playlists

    static func channel(from json: JSON, id: String) -> ChannelPage {
        let header = json["header"]["pageHeaderRenderer"]["content"]["pageHeaderViewModel"]
        let legacy = json["header"]["c4TabbedHeaderRenderer"]
        let meta = json["metadata"]["channelMetadataRenderer"]
        let parts = header["metadata"]["contentMetadataViewModel"]["metadataRows"].array
            .flatMap { $0["metadataParts"].array.compactMap { $0["text"]["content"].string } }
        let name = header["title"]["dynamicTextViewModel"]["text"]["content"].string
            ?? json["header"]["pageHeaderRenderer"]["pageTitle"].string
            ?? legacy["title"].string ?? meta["title"].string ?? ""
        let channel = ChannelSummary(
            id: id,
            name: name,
            avatar: header["image"].first("image")?.bestImageURL ?? legacy["avatar"].bestImageURL ?? meta["avatar"].bestImageURL,
            subscribersText: parts.first { $0.contains("subscriber") } ?? legacy["subscriberCountText"].text,
            handle: parts.first { $0.hasPrefix("@") },
            videoCountText: parts.first { $0.contains("video") }
        )
        let tabs = json["contents"]["twoColumnBrowseResultsRenderer"]["tabs"].array
        let channelTabs: [ChannelTab] = tabs.compactMap { tab in
            let t = tab["tabRenderer"]
            guard let title = t["title"].string, let params = t["endpoint"]["browseEndpoint"]["params"].string else { return nil }
            return ChannelTab(title: title, params: params.removingPercentEncoding ?? params)
        }
        let selected = tabs.first { $0["tabRenderer"]["selected"].bool == true }?["tabRenderer"]["content"] ?? json["contents"]
        var content = page(from: selected)
        for s in content.sections.indices {
            for i in content.sections[s].items.indices {
                if case .video(var v) = content.sections[s].items[i] {
                    v.channelName = v.channelName ?? name
                    v.channelID = v.channelID ?? id
                    v.channelAvatar = v.channelAvatar ?? channel.avatar
                    content.sections[s].items[i] = .video(v)
                }
            }
        }
        return ChannelPage(
            channel: channel,
            banner: header["banner"]["imageBannerViewModel"]["image"].bestImageURL ?? legacy["banner"].bestImageURL,
            description: header["description"]["descriptionPreviewViewModel"]["description"]["content"].string ?? meta["description"].string,
            tabs: channelTabs,
            content: content
        )
    }

    static func playlist(from json: JSON, id: String) -> PlaylistPage {
        let meta = json["metadata"]["playlistMetadataRenderer"]
        let header = json["header"]
        let contents = page(from: json["contents"])
        let parts = header.first("metadataRows")?.array
            .flatMap { $0["metadataParts"].array.compactMap { $0["text"]["content"].string } } ?? []
        return PlaylistPage(
            id: id,
            title: meta["title"].string ?? header.first("pageTitle")?.string ?? "Playlist",
            author: parts.first { !$0.contains("video") && !$0.contains("view") && !$0.contains("Playlist") },
            videoCountText: parts.first { $0.contains("video") },
            description: meta["description"].string,
            videos: contents.videos,
            continuation: contents.continuation
        )
    }

    // MARK: Player

    static func player(from json: JSON, videoID: String) throws -> PlayerData {
        let status = json["playabilityStatus"]
        let state = status["status"].string ?? "UNKNOWN"
        guard state == "OK" else {
            let reason = status["reason"].string
                ?? status["errorScreen"].first("reason")?.text
                ?? "This video can't be played (\(state))."
            throw LumenError.unplayable(reason)
        }
        let details = json["videoDetails"]
        let streaming = json["streamingData"]
        func format(_ f: JSON) -> StreamFormat? {
            guard let itag = f["itag"].int, let raw = f["url"].string, let url = URL(string: raw),
                  let mime = f["mimeType"].string else { return nil }
            let codecs = mime.components(separatedBy: "codecs=\"").dropFirst().first?.replacingOccurrences(of: "\"", with: "") ?? ""
            func range(_ r: JSON) -> ClosedRange<Int>? {
                guard let a = r["start"].int, let b = r["end"].int, b >= a else { return nil }
                return a...b
            }
            let track = f["audioTrack"]
            let label = f["qualityLabel"].string
            return StreamFormat(
                itag: itag, url: url, mimeType: mime, codecs: codecs,
                width: f["width"].int, height: f["height"].int, fps: f["fps"].int,
                bitrate: f["bitrate"].int ?? 0, averageBitrate: f["averageBitrate"].int,
                contentLength: f["contentLength"].int,
                initRange: range(f["initRange"]), indexRange: range(f["indexRange"]),
                qualityLabel: label,
                audioTrackID: track["id"].string,
                audioTrackName: track["displayName"].string,
                isDefaultAudio: track["audioIsDefault"].bool ?? true,
                isDrc: f["isDrc"].bool ?? false,
                isHDR: (label ?? "").contains("HDR") || (f["colorInfo"]["primaries"].string ?? "").contains("BT2020")
            )
        }
        let captions = json["captions"]["playerCaptionsTracklistRenderer"]["captionTracks"].array.compactMap { c -> CaptionTrack? in
            guard let raw = c["baseUrl"].string, let url = URL(string: raw), let lang = c["languageCode"].string else { return nil }
            return CaptionTrack(name: c["name"].text ?? lang, languageCode: lang, url: url, isAuto: c["kind"].string == "asr")
        }
        return PlayerData(
            videoID: videoID,
            title: details["title"].string ?? "",
            channelName: details["author"].string,
            channelID: details["channelId"].string,
            duration: details["lengthSeconds"].double ?? 0,
            isLive: details["isLive"].bool ?? false,
            hlsURL: streaming["hlsManifestUrl"].string.flatMap(URL.init(string:)),
            formats: streaming["adaptiveFormats"].array.compactMap(format),
            progressive: streaming["formats"].array.compactMap(format),
            captions: captions,
            viewCount: details["viewCount"].int,
            shortDescription: details["shortDescription"].string
        )
    }
}

enum LumenError: LocalizedError {
    case unplayable(String)
    case http(Int)
    case notSignedIn
    case message(String)

    var errorDescription: String? {
        switch self {
        case .unplayable(let reason): return reason
        case .http(let code): return "YouTube answered with error \(code)."
        case .notSignedIn: return "Sign in with Google first."
        case .message(let text): return text
        }
    }
}
