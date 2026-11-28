import Foundation

/// Talks to YouTube's own app API ("InnerTube") without an account.
///
/// Browsing uses the web client; playback uses the iOS app client, whose
/// stream URLs need no signature solving. Lumen never sends the user's
/// Google account here, so browsing can't affect it.
actor InnerTube {
    static let shared = InnerTube()

    struct Client: Sendable {
        var name: String
        var id: String
        var version: String
        var userAgent: String
        var extra: [String: String] = [:]
    }

    private let session: URLSession
    private var webVersion = UserDefaults.standard.string(forKey: "innertube.webVersion") ?? "2.20251120.01.00"
    private let iosVersions = ["20.10.4"]

    var language: String { Locale.current.language.languageCode?.identifier ?? "en" }
    var region: String { Locale.current.region?.identifier ?? "US" }

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["Accept-Language": "\(Locale.current.identifier.replacingOccurrences(of: "_", with: "-")),en;q=0.8"]
        session = URLSession(configuration: config)
    }

    private var web: Client {
        Client(name: "WEB", id: "1", version: webVersion,
               userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15")
    }

    private func ios(_ version: String) -> Client {
        Client(name: "IOS", id: "5", version: version,
               userAgent: "com.google.ios.youtube/\(version) (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
               extra: ["deviceMake": "Apple", "deviceModel": "iPhone16,2", "osName": "iPhone", "osVersion": "18.3.2.22D82"])
    }

    // MARK: Transport

    func call(_ endpoint: String, body: [String: Any], client: Client? = nil) async throws -> JSON {
        let client = client ?? web
        do {
            return try await send(endpoint, body: body, client: client)
        } catch LumenError.http(let code) where code == 400 && client.name == "WEB" {
            // The web client version went stale: read the current one and retry once.
            if try await refreshWebVersion() {
                return try await send(endpoint, body: body, client: web)
            }
            throw LumenError.http(code)
        }
    }

    private func send(_ endpoint: String, body: [String: Any], client: Client) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        var clientInfo: [String: Any] = ["clientName": client.name, "clientVersion": client.version, "hl": language, "gl": region]
        for (k, v) in client.extra { clientInfo[k] = v }
        var payload = body
        payload["context"] = ["client": clientInfo]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(client.id, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.version, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LumenError.http(http.statusCode)
        }
        return try JSON(data: data)
    }

    private func refreshWebVersion() async throws -> Bool {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/sw.js_data")!)
        request.setValue(web.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: request)
        let text = String(decoding: data, as: UTF8.self)
        guard let match = text.firstMatch(of: #/"(2\.\d{8}\.\d{2}\.\d{2})"/#) else { return false }
        let version = String(match.1)
        guard version != webVersion else { return false }
        webVersion = version
        UserDefaults.standard.set(version, forKey: "innertube.webVersion")
        return true
    }

    // MARK: Browsing

    func search(_ query: String, params: String? = nil) async throws -> FeedPage {
        var body: [String: Any] = ["query": query]
        if let params, !params.isEmpty { body["params"] = params }
        return Parser.page(from: try await call("search", body: body))
    }

    func searchMore(_ token: String) async throws -> FeedPage {
        Parser.page(from: try await call("search", body: ["continuation": token]))
    }

    func browse(_ browseID: String, params: String? = nil) async throws -> JSON {
        var body: [String: Any] = ["browseId": browseID]
        if let params { body["params"] = params }
        return try await call("browse", body: body)
    }

    func feed(_ browseID: String, params: String? = nil) async throws -> FeedPage {
        Parser.page(from: try await browse(browseID, params: params))
    }

    func browseMore(_ token: String) async throws -> FeedPage {
        Parser.page(from: try await call("browse", body: ["continuation": token]))
    }

    func channel(_ id: String, params: String? = nil) async throws -> ChannelPage {
        Parser.channel(from: try await browse(id, params: params), id: id)
    }

    func playlist(_ id: String) async throws -> PlaylistPage {
        Parser.playlist(from: try await browse("VL" + id), id: id)
    }

    func details(_ videoID: String) async throws -> VideoDetails {
        let json = try await call("next", body: ["videoId": videoID, "racyCheckOk": true, "contentCheckOk": true])
        var details = Parser.details(from: json, videoID: videoID)
        if details.chapters.isEmpty {
            details.chapters = Parser.chapters(fromDescription: details.description)
        }
        return details
    }

    func relatedMore(_ token: String) async throws -> FeedPage {
        Parser.page(from: try await call("next", body: ["continuation": token]))
    }

    func comments(_ token: String) async throws -> CommentPage {
        Parser.comments(from: try await call("next", body: ["continuation": token]))
    }

    /// Search-as-you-type suggestions.
    func suggestions(for query: String) async -> [String] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty,
              var components = URLComponents(string: "https://suggestqueries.google.com/complete/search") else { return [] }
        components.queryItems = [
            .init(name: "client", value: "firefox"), .init(name: "ds", value: "yt"),
            .init(name: "hl", value: language), .init(name: "gl", value: region), .init(name: "q", value: query),
        ]
        guard let url = components.url, let result = try? await session.data(from: url),
              let json = try? JSON(data: result.0) else { return [] }
        return json[1].array.compactMap(\.string)
    }

    // MARK: Playback

    func player(_ videoID: String) async throws -> PlayerData {
        var firstError: Error?
        for version in iosVersions {
            do {
                let json = try await call("player", body: [
                    "videoId": videoID, "contentCheckOk": true, "racyCheckOk": true,
                    "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
                ], client: ios(version))
                let data = try Parser.player(from: json, videoID: videoID)
                if data.hlsURL != nil || !data.formats.isEmpty || !data.progressive.isEmpty { return data }
                firstError = firstError ?? LumenError.unplayable("YouTube sent no streams for this video.")
            } catch {
                // Keep the first answer: it's the one that explains what went wrong.
                firstError = firstError ?? error
            }
        }
        throw firstError ?? LumenError.unplayable("This video can't be played.")
    }
}

/// Category pages YouTube keeps for signed-out viewers.
enum ExploreTopic: String, CaseIterable, Identifiable, Sendable {
    case music, news, sports, live, learning, style

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: return "Music"
        case .news: return "News"
        case .sports: return "Sports"
        case .live: return "Live"
        case .learning: return "Learning"
        case .style: return "Fashion & Beauty"
        }
    }

    var symbol: String {
        switch self {
        case .music: return "music.note"
        case .news: return "newspaper.fill"
        case .sports: return "sportscourt.fill"
        case .live: return "dot.radiowaves.left.and.right"
        case .learning: return "graduationcap.fill"
        case .style: return "sparkles"
        }
    }

    var browseID: String {
        switch self {
        case .music: return "UC-9-kyTW8ZkZNDHQJ6FgpwQ"
        case .news: return "UCYfdidRxbB8Qhf0Nx7ioOYw"
        case .sports: return "UCEgdi0XIXXZ-qJOFPf4JSKw"
        case .live: return "UC4R8DWoMoI7CAwX8_LjQHig"
        case .learning: return "UCtFRv9O2AHqOZjjynzrv-xg"
        case .style: return "UCrpQ4p1Ql_hG8rKXIKM1MOQ"
        }
    }
}

/// Builds search `params`: a tiny protobuf of sort order and filters.
struct SearchFilters: Hashable, Sendable {
    enum Sort: Int, CaseIterable, Identifiable { case relevance = 0, rating = 1, date = 2, views = 3; var id: Int { rawValue } }
    enum Kind: Int, CaseIterable, Identifiable { case any = 0, video = 1, channel = 2, playlist = 3; var id: Int { rawValue } }
    enum Uploaded: Int, CaseIterable, Identifiable { case any = 0, hour = 1, today = 2, week = 3, month = 4, year = 5; var id: Int { rawValue } }
    enum Length: Int, CaseIterable, Identifiable { case any = 0, short = 1, long = 2, medium = 3; var id: Int { rawValue } }

    var sort = Sort.relevance
    var kind = Kind.any
    var uploaded = Uploaded.any
    var length = Length.any
    var live = false
    var fourK = false

    var isDefault: Bool { self == SearchFilters() }

    var params: String? {
        var filters: [UInt8] = []
        if uploaded != .any { filters += [0x08, UInt8(uploaded.rawValue)] }
        if kind != .any { filters += [0x10, UInt8(kind.rawValue)] }
        if length != .any { filters += [0x18, UInt8(length.rawValue)] }
        if live { filters += [0x40, 1] }
        if fourK { filters += [0x70, 1] }
        var bytes: [UInt8] = []
        if sort != .relevance { bytes += [0x08, UInt8(sort.rawValue)] }
        if !filters.isEmpty { bytes += [0x12, UInt8(filters.count)] + filters }
        return bytes.isEmpty ? nil : Data(bytes).base64EncodedString()
    }
}
