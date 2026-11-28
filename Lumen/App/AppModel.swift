import Observation
import SwiftUI

enum AppTab: Hashable {
    case home, subscriptions, explore, library, search
}

enum Route: Hashable {
    case channel(String)
    case playlist(String)
    case history
    case watchLater
    case liked
    case playlists
    case channels
}

@MainActor @Observable
final class Router {
    var tab: AppTab = .home
    var home = NavigationPath()
    var subscriptions = NavigationPath()
    var explore = NavigationPath()
    var library = NavigationPath()
    var search = NavigationPath()

    func push(_ route: Route) {
        switch tab {
        case .home: home.append(route)
        case .subscriptions: subscriptions.append(route)
        case .explore: explore.append(route)
        case .library: library.append(route)
        case .search: search.append(route)
        }
    }
}

@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let library = LibraryStore()
    let auth = GoogleAuth()
    let router = Router()
    let player: PlayerModel
    let subscriptions: SubscriptionFeed
    let home: HomeFeed

    var showSettings = false
    var toast: String?
    private(set) var playlists: [PlaylistSummary] = []
    private var playlistsLoaded = false
    private var ratings: [String: String] = [:]

    init() {
        player = PlayerModel(settings: settings, library: library)
        subscriptions = SubscriptionFeed(library: library, auth: auth)
        home = HomeFeed()
    }

    var api: DataAPI { DataAPI(auth: auth) }

    // MARK: Navigation

    func open(_ route: Route) {
        if player.presentation == .full { player.minimize() }
        router.push(route)
    }

    /// Handles lumen:// links and YouTube links tapped inside the app.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        if url.scheme == "lumen", url.host == "seek",
           let t = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value,
           let seconds = Double(t) {
            player.seek(to: seconds)
            return true
        }
        if let id = Self.videoID(in: url.absoluteString) {
            player.play(Video(id: id, title: ""))
            return true
        }
        if let host = url.host, host.contains("youtube.com") {
            let parts = url.pathComponents
            if let i = parts.firstIndex(of: "channel"), parts.count > i + 1 {
                open(.channel(parts[i + 1]))
                return true
            }
            if let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "list" })?.value {
                open(.playlist(list))
                return true
            }
        }
        return false
    }

    /// Finds a video ID in a YouTube link (watch, youtu.be, shorts, live, embed).
    nonisolated static func videoID(in text: String) -> String? {
        let patterns = [
            #/(?:youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|live/|embed/)|youtu\.be/)([A-Za-z0-9_-]{11})/#,
            #/^lumen://watch\?v=([A-Za-z0-9_-]{11})/#,
        ]
        for pattern in patterns {
            if let match = text.firstMatch(of: pattern) { return String(match.1) }
        }
        return nil
    }

    func show(_ message: String) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if toast == message { withAnimation(.easeOut) { toast = nil } }
        }
    }

    // MARK: Account actions

    func toggleSubscription(_ channel: ChannelSummary) async {
        let following = library.isFollowing(channel.id)
        if following { library.unfollow(channel.id) } else { library.follow(channel) }
        guard auth.isSignedIn else {
            show(following ? "Unsubscribed from \(channel.name)" : "Subscribed to \(channel.name) on this iPad")
            return
        }
        do {
            if following { try await api.unsubscribe(from: channel.id) } else { try await api.subscribe(to: channel.id) }
            show(following ? "Unsubscribed from \(channel.name)" : "Subscribed to \(channel.name)")
        } catch {
            show("Saved on this iPad. YouTube said: \(error.localizedDescription)")
        }
    }

    func rating(for videoID: String) -> String { ratings[videoID] ?? "none" }

    func loadRating(for videoID: String) async {
        guard auth.isSignedIn, ratings[videoID] == nil else { return }
        if let rating = try? await api.rating(for: videoID) { ratings[videoID] = rating }
    }

    func rate(_ videoID: String, _ rating: String) async {
        guard auth.isSignedIn else {
            show("Sign in with Google to like videos")
            return
        }
        let previous = ratings[videoID]
        ratings[videoID] = rating
        do {
            try await api.rate(videoID, rating)
        } catch {
            ratings[videoID] = previous
            show(error.localizedDescription)
        }
    }

    func loadPlaylistsIfNeeded(force: Bool = false) async {
        guard auth.isSignedIn, force || !playlistsLoaded else { return }
        playlistsLoaded = true
        if let lists = try? await api.playlists() { playlists = lists }
    }

    func add(_ video: Video, to playlist: PlaylistSummary) async {
        do {
            try await api.addToPlaylist(videoID: video.id, playlistID: playlist.id)
            show("Saved to \(playlist.title)")
        } catch {
            show(error.localizedDescription)
        }
    }

    func signedIn() async {
        guard auth.isSignedIn else { return }
        await subscriptions.refresh(force: true)
        await loadPlaylistsIfNeeded(force: true)
        await home.refresh(app: self)
    }

    func signOut() {
        auth.signOut()
        playlists = []
        playlistsLoaded = false
        ratings = [:]
    }
}
