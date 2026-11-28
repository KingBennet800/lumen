import Foundation
import Observation

/// Latest uploads from every channel you follow, newest first.
@MainActor @Observable
final class SubscriptionFeed {
    private(set) var videos: [Video] = []
    private(set) var isLoading = false
    private(set) var lastUpdated: Date?
    private(set) var error: String?

    private let library: LibraryStore
    private let auth: GoogleAuth
    private var importedThisLaunch = false
    private let cacheURL: URL

    init(library: LibraryStore, auth: GoogleAuth) {
        self.library = library
        self.auth = auth
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheURL = folder.appendingPathComponent("subscriptions.json")
        if let data = try? Data(contentsOf: cacheURL), let cached = try? JSONDecoder().decode([Video].self, from: data) {
            videos = cached
        }
    }

    nonisolated private static func latest(from channel: ChannelSummary) async -> [Video] {
        await ChannelFeed.latest(channelID: channel.id).map { video in
            var v = video
            v.channelAvatar = channel.avatar
            return v
        }
    }

    func refresh(force: Bool = false) async {
        guard !isLoading else { return }
        if !force, let lastUpdated, Date().timeIntervalSince(lastUpdated) < 600 { return }
        isLoading = true
        error = nil
        defer { isLoading = false }

        if auth.isSignedIn, force || !importedThisLaunch {
            do {
                library.importChannels(try await DataAPI(auth: auth).subscriptions())
                importedThisLaunch = true
            } catch {
                self.error = "Couldn't read your subscriptions: \(error.localizedDescription)"
            }
        }

        let channels = library.channels
        guard !channels.isEmpty else {
            videos = []
            lastUpdated = Date()
            return
        }
        var collected: [Video] = []
        await withTaskGroup(of: [Video].self) { group in
            var next = 0
            while next < min(12, channels.count) {
                let channel = channels[next]
                next += 1
                group.addTask { await Self.latest(from: channel) }
            }
            while let batch = await group.next() {
                collected += batch
                if next < channels.count {
                    let channel = channels[next]
                    next += 1
                    group.addTask { await Self.latest(from: channel) }
                }
            }
        }
        let cutoff = Date().addingTimeInterval(-45 * 24 * 3600)
        var sorted = collected
            .filter { ($0.publishedDate ?? .distantPast) > cutoff }
            .sorted { ($0.publishedDate ?? .distantPast) > ($1.publishedDate ?? .distantPast) }
        if sorted.count > 600 { sorted = Array(sorted.prefix(600)) }

        // Keep lengths we already know; ask the Data API for the rest.
        let known = Dictionary(videos.compactMap { v in v.lengthSeconds.map { (v.id, $0) } }, uniquingKeysWith: { a, _ in a })
        for i in sorted.indices {
            if let s = known[sorted[i].id] { sorted[i].lengthSeconds = s; sorted[i].durationText = Format.clock(Double(s)) }
        }
        if auth.isSignedIn {
            let missing = sorted.filter { $0.lengthSeconds == nil && !$0.isShort }.map(\.id)
            if !missing.isEmpty, let lengths = try? await DataAPI(auth: auth).lengths(of: Array(missing.prefix(500))) {
                for i in sorted.indices {
                    if let s = lengths[sorted[i].id] {
                        sorted[i].lengthSeconds = s
                        sorted[i].durationText = s > 0 ? Format.clock(Double(s)) : nil
                        if s == 0 { sorted[i].isLive = true }
                    }
                }
            }
        }
        videos = sorted
        lastUpdated = Date()
        if let data = try? JSONEncoder().encode(sorted) { try? data.write(to: cacheURL, options: .atomic) }
    }
}

struct HomeSection: Identifiable {
    enum Style { case shelf, grid, shorts }
    var id: String
    var title: String
    var subtitle: String?
    var style: Style
    var items: [FeedItem]
}

/// Lumen's own home feed: new uploads from your channels, picks based on
/// what you watched (computed on the iPad), and what's popular.
@MainActor @Observable
final class HomeFeed {
    private(set) var sections: [HomeSection] = []
    private(set) var isLoading = false
    private(set) var lastUpdated: Date?

    func refresh(app: AppModel, force: Bool = false) async {
        guard !isLoading else { return }
        if !force, let lastUpdated, Date().timeIntervalSince(lastUpdated) < 900, !sections.isEmpty { return }
        isLoading = true
        defer { isLoading = false }

        let library = app.library
        let watched = Set(library.history.filter { $0.progress > 0.8 }.map(\.id))
        func fresh(_ items: [FeedItem]) -> [FeedItem] {
            items.filter { item in
                guard let v = item.asVideo else { return true }
                return !watched.contains(v.id) && !library.isHidden(v.id) && !(app.settings.hideShorts && v.isShort)
            }
        }

        // Seeds: the latest distinct videos you watched.
        var seeds: [Video] = []
        for entry in library.history where !seeds.contains(where: { $0.channelID == entry.video.channelID && $0.channelID != nil }) {
            seeds.append(entry.video)
            if seeds.count == 4 { break }
        }

        let region = Locale.current.region?.identifier ?? "US"
        let signedIn = app.auth.isSignedIn
        let api = app.api

        async let picks = Self.related(to: seeds)
        async let trending = Self.trending(api: api, region: region, enabled: signedIn)
        async let music = Self.explore(.music)
        async let live = Self.explore(.live)

        var built: [HomeSection] = []
        let subs = app.subscriptions.videos
            .filter { !watched.contains($0.id) && !library.isHidden($0.id) && !$0.isShort }
            .prefix(16)
        if !subs.isEmpty {
            built.append(HomeSection(id: "subs", title: "New from your channels", style: .shelf, items: subs.map(FeedItem.video)))
        }
        for (seed, related) in await picks {
            let items = Array(fresh(related).prefix(14))
            guard items.count >= 4 else { continue }
            built.append(HomeSection(id: "because-\(seed.id)", title: "Because you watched", subtitle: seed.title, style: .shelf, items: items))
        }
        let trend = fresh(await trending)
        if !trend.isEmpty {
            built.append(HomeSection(id: "trending", title: "Trending", subtitle: Locale.current.localizedString(forRegionCode: region), style: .grid, items: Array(trend.prefix(24))))
        }
        let pages = [await music, await live].compactMap { $0 }
        for page in pages {
            for section in page.sections.prefix(3) where section.title != nil && !section.isShorts {
                let items = Array(fresh(section.items).prefix(16))
                guard items.count >= 4 else { continue }
                built.append(HomeSection(id: "explore-\(section.id)", title: section.title!, style: .shelf, items: items))
            }
        }
        if !built.isEmpty || sections.isEmpty { sections = built }
        lastUpdated = Date()
    }

    nonisolated private static func related(to seeds: [Video]) async -> [(Video, [FeedItem])] {
        await withTaskGroup(of: (Int, Video, [FeedItem]).self) { group in
            for (i, seed) in seeds.enumerated() {
                group.addTask {
                    let related = (try? await InnerTube.shared.details(seed.id))?.related ?? []
                    return (i, seed, related.filter { $0.asVideo?.isShort != true })
                }
            }
            var results: [(Int, Video, [FeedItem])] = []
            for await r in group { results.append(r) }
            return results.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
    }

    private static func trending(api: DataAPI, region: String, enabled: Bool) async -> [FeedItem] {
        guard enabled, let videos = try? await api.popular(region: region) else { return [] }
        return videos.map(FeedItem.video)
    }

    nonisolated private static func explore(_ topic: ExploreTopic) async -> FeedPage? {
        try? await InnerTube.shared.feed(topic.browseID)
    }
}
