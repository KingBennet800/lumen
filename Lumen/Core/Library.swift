import Foundation
import Observation

struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    var video: Video
    var watchedAt: Date
    var position: Double
    var duration: Double

    var id: String { video.id }
    var progress: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
}

/// Everything Lumen keeps on the iPad: history, Watch Later, channels
/// you follow without an account, searches and hidden videos.
@MainActor @Observable
final class LibraryStore {
    private(set) var history: [HistoryEntry] = []
    private(set) var watchLater: [Video] = []
    private(set) var channels: [ChannelSummary] = []
    private(set) var recentSearches: [String] = []
    private(set) var hidden: Set<String> = []
    var adsBlockedTotal = 0 { didSet { scheduleSave() } }
    var segmentsSkippedTotal = 0 { didSet { scheduleSave() } }

    private struct Snapshot: Codable {
        var history: [HistoryEntry] = []
        var watchLater: [Video] = []
        var channels: [ChannelSummary] = []
        var recentSearches: [String] = []
        var hidden: [String] = []
        var adsBlockedTotal = 0
        var segmentsSkippedTotal = 0
    }

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?
    private var loading = false

    init(fileName: String = "library.json") {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent(fileName)
        load()
    }

    // MARK: History

    func record(_ video: Video, position: Double, duration: Double) {
        guard UserDefaults.standard.bool(forKey: AppSettings.Key.pauseHistory) == false else { return }
        guard position.isFinite, duration.isFinite else { return }
        var entry = HistoryEntry(video: video, watchedAt: .now, position: position, duration: duration)
        if let old = history.first(where: { $0.id == video.id }) {
            entry.video = video.merged(with: old.video)
        }
        history.removeAll { $0.id == video.id }
        history.insert(entry, at: 0)
        if history.count > 1000 { history.removeLast(history.count - 1000) }
        scheduleSave()
    }

    func entry(for id: String) -> HistoryEntry? { history.first { $0.id == id } }

    func progress(for id: String) -> Double? {
        guard let e = entry(for: id), e.progress > 0.02 else { return nil }
        return e.progress
    }

    /// Where to pick a video up again, if it's worth resuming.
    func resumePosition(for id: String) -> Double? {
        guard let e = entry(for: id), e.position > 15, e.duration - e.position > 20 else { return nil }
        return e.position
    }

    var continueWatching: [HistoryEntry] {
        history.filter { $0.progress > 0.03 && $0.progress < 0.93 && !$0.video.isLive }.prefix(20).map { $0 }
    }

    func removeFromHistory(_ id: String) {
        history.removeAll { $0.id == id }
        scheduleSave()
    }

    func clearHistory() {
        history = []
        scheduleSave()
    }

    // MARK: Watch Later

    func isInWatchLater(_ id: String) -> Bool { watchLater.contains { $0.id == id } }

    func toggleWatchLater(_ video: Video) {
        if isInWatchLater(video.id) {
            watchLater.removeAll { $0.id == video.id }
        } else {
            watchLater.insert(video, at: 0)
        }
        scheduleSave()
    }

    func removeFromWatchLater(_ id: String) {
        watchLater.removeAll { $0.id == id }
        scheduleSave()
    }

    // MARK: Channels

    func isFollowing(_ id: String) -> Bool { channels.contains { $0.id == id } }

    func follow(_ channel: ChannelSummary) {
        guard !isFollowing(channel.id) else { return }
        channels.append(channel)
        channels.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        scheduleSave()
    }

    func unfollow(_ id: String) {
        channels.removeAll { $0.id == id }
        scheduleSave()
    }

    /// Adds channels from the Google account, keeping local ones.
    func importChannels(_ list: [ChannelSummary]) {
        var byID = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in list { byID[c.id] = c }
        channels = byID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        scheduleSave()
    }

    // MARK: Searches and hiding

    func rememberSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        recentSearches.insert(q, at: 0)
        if recentSearches.count > 30 { recentSearches.removeLast() }
        scheduleSave()
    }

    func clearSearches() {
        recentSearches = []
        scheduleSave()
    }

    func hide(_ id: String) {
        hidden.insert(id)
        scheduleSave()
    }

    func isHidden(_ id: String) -> Bool { hidden.contains(id) }

    // MARK: Storage

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        loading = true
        history = snapshot.history
        watchLater = snapshot.watchLater
        channels = snapshot.channels
        recentSearches = snapshot.recentSearches
        hidden = Set(snapshot.hidden)
        adsBlockedTotal = snapshot.adsBlockedTotal
        segmentsSkippedTotal = snapshot.segmentsSkippedTotal
        loading = false
    }

    private func scheduleSave() {
        guard !loading else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        let snapshot = Snapshot(history: history, watchLater: watchLater, channels: channels, recentSearches: recentSearches,
                                hidden: Array(hidden), adsBlockedTotal: adsBlockedTotal, segmentsSkippedTotal: segmentsSkippedTotal)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
