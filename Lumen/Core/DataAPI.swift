import Foundation

/// Google's official YouTube Data API v3, used for everything tied to the
/// signed-in account: subscriptions, playlists, likes and popular videos.
@MainActor
struct DataAPI {
    let auth: GoogleAuth

    private func request(_ path: String, query: [String: String], method: String = "GET", body: [String: Any]? = nil) async throws -> JSON {
        var components = URLComponents(string: "https://www.googleapis.com/youtube/v3/" + path)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("Bearer \(try await auth.token())", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if let json = try? JSON(data: data), let message = json["error"]["message"].string {
                throw LumenError.message(message)
            }
            throw LumenError.http(http.statusCode)
        }
        return data.isEmpty ? .null : try JSON(data: data)
    }

    private func pages(_ path: String, query: [String: String], limit: Int) async throws -> [JSON] {
        var items: [JSON] = []
        var token: String?
        repeat {
            var q = query
            q["maxResults"] = "50"
            if let token { q["pageToken"] = token }
            let page = try await request(path, query: q)
            items += page["items"].array
            token = page["nextPageToken"].string
        } while token != nil && items.count < limit
        return items
    }

    func subscriptions() async throws -> [ChannelSummary] {
        try await pages("subscriptions", query: ["part": "snippet", "mine": "true", "order": "alphabetical"], limit: 2000).compactMap { item in
            let s = item["snippet"]
            guard let id = s["resourceId"]["channelId"].string else { return nil }
            return ChannelSummary(id: id, name: s["title"].string ?? "", avatar: s["thumbnails"]["high"]["url"].string.flatMap(URL.init(string:))
                ?? s["thumbnails"]["default"]["url"].string.flatMap(URL.init(string:)))
        }
    }

    func subscribe(to channelID: String) async throws {
        _ = try await request("subscriptions", query: ["part": "snippet"], method: "POST",
                              body: ["snippet": ["resourceId": ["kind": "youtube#channel", "channelId": channelID]]])
    }

    func unsubscribe(from channelID: String) async throws {
        let found = try await request("subscriptions", query: ["part": "id", "mine": "true", "forChannelId": channelID])
        guard let id = found["items"][0]["id"].string else { return }
        _ = try await request("subscriptions", query: ["id": id], method: "DELETE")
    }

    func playlists() async throws -> [PlaylistSummary] {
        try await pages("playlists", query: ["part": "snippet,contentDetails", "mine": "true"], limit: 500).compactMap { item in
            guard let id = item["id"].string else { return nil }
            let s = item["snippet"]
            let count = item["contentDetails"]["itemCount"].int
            return PlaylistSummary(id: id, title: s["title"].string ?? "", thumbnail: thumbnail(s["thumbnails"]),
                                   videoCountText: count.map { "\($0) videos" }, channelName: s["channelTitle"].string)
        }
    }

    func playlistVideos(_ id: String) async throws -> [Video] {
        try await pages("playlistItems", query: ["part": "snippet", "playlistId": id], limit: 1000).compactMap { item in
            let s = item["snippet"]
            guard let videoID = s["resourceId"]["videoId"].string, s["title"].string != "Private video" else { return nil }
            return Video(id: videoID, title: s["title"].string ?? "", channelName: s["videoOwnerChannelTitle"].string,
                         channelID: s["videoOwnerChannelId"].string, thumbnail: thumbnail(s["thumbnails"]))
        }
    }

    func addToPlaylist(videoID: String, playlistID: String) async throws {
        _ = try await request("playlistItems", query: ["part": "snippet"], method: "POST",
                              body: ["snippet": ["playlistId": playlistID, "resourceId": ["kind": "youtube#video", "videoId": videoID]]])
    }

    func likedVideos() async throws -> [Video] {
        try await pages("videos", query: ["part": "snippet,contentDetails,statistics", "myRating": "like"], limit: 200).compactMap(video)
    }

    func rating(for videoID: String) async throws -> String {
        try await request("videos/getRating", query: ["id": videoID])["items"][0]["rating"].string ?? "none"
    }

    /// "like", "dislike" or "none".
    func rate(_ videoID: String, _ rating: String) async throws {
        _ = try await request("videos/rate", query: ["id": videoID, "rating": rating], method: "POST")
    }

    func popular(region: String) async throws -> [Video] {
        try await request("videos", query: ["part": "snippet,contentDetails,statistics", "chart": "mostPopular",
                                            "regionCode": region, "maxResults": "40"])["items"].array.compactMap(video)
    }

    /// Lengths for up to 50 videos per call.
    func lengths(of ids: [String]) async throws -> [String: Int] {
        var result: [String: Int] = [:]
        for start in stride(from: 0, to: ids.count, by: 50) {
            let chunk = ids[start..<min(start + 50, ids.count)]
            let json = try await request("videos", query: ["part": "contentDetails", "id": chunk.joined(separator: ","), "maxResults": "50"])
            for item in json["items"].array {
                if let id = item["id"].string, let d = item["contentDetails"]["duration"].string, let s = Format.seconds(fromISODuration: d) {
                    result[id] = s
                }
            }
        }
        return result
    }

    private func video(_ item: JSON) -> Video? {
        guard let id = item["id"].string else { return nil }
        let s = item["snippet"]
        let seconds = item["contentDetails"]["duration"].string.flatMap(Format.seconds(fromISODuration:))
        let date = s["publishedAt"].string.flatMap { ISO8601DateFormatter().date(from: $0) }
        let views = item["statistics"]["viewCount"].int
        return Video(
            id: id, title: s["title"].string ?? "", channelName: s["channelTitle"].string, channelID: s["channelId"].string,
            thumbnail: thumbnail(s["thumbnails"]),
            durationText: seconds.flatMap { $0 > 0 ? Format.clock(Double($0)) : nil },
            viewsText: views.map { Format.compact($0) + " views" },
            publishedText: date.map(Format.relative), publishedDate: date,
            isLive: s["liveBroadcastContent"].string == "live",
            lengthSeconds: seconds
        )
    }

    private func thumbnail(_ thumbs: JSON) -> URL? {
        for size in ["maxres", "standard", "high", "medium", "default"] {
            if let url = thumbs[size]["url"].string.flatMap(URL.init(string:)) { return url }
        }
        return nil
    }
}
