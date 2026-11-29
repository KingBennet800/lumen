import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                tiles.padding(.horizontal, 28)

                if !app.library.history.isEmpty {
                    Shelf(title: "Recently watched", items: Array(app.library.history.prefix(20))) { entry in
                        VideoCard(video: entry.video)
                    }
                }
                if !app.library.watchLater.isEmpty {
                    Shelf(title: "Watch Later", items: app.library.watchLater) { VideoCard(video: $0) }
                }
                if app.auth.isSignedIn, !app.playlists.isEmpty {
                    Shelf(title: "Your playlists", items: app.playlists) { PlaylistCard(playlist: $0) }
                }
                StatsCard().padding(.horizontal, 28)
            }
            .padding(.vertical, 16)
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("Library")
        .toolbarTitleDisplayMode(.inlineLarge)
        .mainToolbar(app)
        .lumenBackground()
        .task { await app.loadPlaylistsIfNeeded() }
    }

    private var tiles: some View {
        GlassEffectContainer(spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 18)], spacing: 18) {
                Tile(title: "History", detail: "\(app.library.history.count) videos", symbol: "clock.arrow.circlepath", color: .orange, route: .history)
                Tile(title: "Watch Later", detail: "\(app.library.watchLater.count) videos", symbol: "clock.badge", color: .blue, route: .watchLater)
                Tile(title: "Liked videos", detail: app.auth.isSignedIn ? "From YouTube" : "Sign in", symbol: "hand.thumbsup.fill", color: .pink, route: .liked)
                Tile(title: "Playlists", detail: app.auth.isSignedIn ? "\(app.playlists.count) playlists" : "Sign in", symbol: "list.bullet.rectangle.fill", color: .purple, route: .playlists)
                Tile(title: "Channels", detail: "\(app.library.channels.count) followed", symbol: "person.2.fill", color: .green, route: .channels)
            }
        }
    }

    private struct Tile: View {
        let title: String
        let detail: String
        let symbol: String
        let color: Color
        let route: Route

        var body: some View {
            NavigationLink(value: route) {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: symbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(color.gradient, in: .rect(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline)
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct StatsCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 28) {
            stat("\(app.library.adsBlockedTotal)", "ads and promos blocked", "checkmark.shield.fill", .green)
            Divider().frame(height: 44)
            stat("\(app.library.segmentsSkippedTotal)", "sponsor segments skipped", "forward.end.alt.fill", .yellow)
            Divider().frame(height: 44)
            stat("\(app.library.history.count)", "videos in your history", "clock.fill", .orange)
            Spacer(minLength: 0)
        }
        .padding(22)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }

    private func stat(_ value: String, _ label: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.title.weight(.bold).monospacedDigit()).contentTransition(.numericText())
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var confirmClear = false

    var body: some View {
        let entries = app.library.history.filter {
            query.isEmpty || $0.video.title.localizedCaseInsensitiveContains(query)
                || ($0.video.channelName ?? "").localizedCaseInsensitiveContains(query)
        }
        ScrollView {
            if entries.isEmpty {
                EmptyStateView(title: query.isEmpty ? "No history yet" : "No matches", systemImage: "clock.arrow.circlepath",
                               message: query.isEmpty ? "Videos you watch show up here. History stays on this iPad." : nil)
                    .padding(.top, 80)
            }
            LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                ForEach(entries) { entry in
                    VideoCard(video: entry.video)
                        .contextMenu {
                            Button(role: .destructive) { app.library.removeFromHistory(entry.id) } label: {
                                Label("Remove from history", systemImage: "trash")
                            }
                        }
                }
            }
            .padding(28)
            .padding(.bottom, 100)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search history")
        .navigationTitle("History")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear", role: .destructive) { confirmClear = true }
                    .disabled(app.library.history.isEmpty)
            }
        }
        .confirmationDialog("Clear all watch history on this iPad?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { app.library.clearHistory() }
        }
        .lumenBackground()
    }
}

struct WatchLaterView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            if app.library.watchLater.isEmpty {
                EmptyStateView(title: "Nothing saved", systemImage: "clock.badge",
                               message: "Long-press any video and choose Watch Later.")
                    .padding(.top, 80)
            } else {
                HStack(spacing: 12) {
                    Button {
                        if let first = app.library.watchLater.first {
                            app.player.play(first)
                            for v in app.library.watchLater.dropFirst().reversed() { app.player.enqueue(v) }
                        }
                    } label: { Label("Play all", systemImage: "play.fill") }
                    .buttonStyle(.glassProminent)
                    Spacer()
                }
                .padding(.horizontal, 28)
                .padding(.top, 12)
            }
            LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                ForEach(app.library.watchLater) { video in
                    VideoCard(video: video)
                        .contextMenu {
                            Button(role: .destructive) { app.library.removeFromWatchLater(video.id) } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                }
            }
            .padding(28)
            .padding(.bottom, 100)
        }
        .navigationTitle("Watch Later")
        .lumenBackground()
    }
}

struct LikedView: View {
    @Environment(AppModel.self) private var app
    @State private var videos: [Video]?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if !app.auth.isSignedIn {
                EmptyStateView(title: "Sign in to see likes", systemImage: "hand.thumbsup",
                               message: "Liked videos come from your Google account.",
                               actionTitle: "Sign in with Google") { app.showSettings = true }
                    .padding(.top, 80)
            } else if let error {
                ErrorBanner(message: error) { Task { await load() } }.padding(28)
            } else if let videos {
                LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                    ForEach(videos) { VideoCard(video: $0) }
                }
                .padding(28)
            } else {
                LoadingGrid().padding(28)
            }
        }
        .navigationTitle("Liked videos")
        .lumenBackground()
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard app.auth.isSignedIn else { return }
        do {
            videos = try await app.api.likedVideos()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PlaylistsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            if !app.auth.isSignedIn {
                EmptyStateView(title: "Sign in to see playlists", systemImage: "list.bullet.rectangle",
                               message: "Your playlists come from your Google account.",
                               actionTitle: "Sign in with Google") { app.showSettings = true }
                    .padding(.top, 80)
            } else {
                LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                    ForEach(app.playlists) { PlaylistCard(playlist: $0) }
                }
                .padding(28)
            }
        }
        .navigationTitle("Playlists")
        .lumenBackground()
        .task { await app.loadPlaylistsIfNeeded() }
        .refreshable { await app.loadPlaylistsIfNeeded(force: true) }
    }
}
