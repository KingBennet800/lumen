import SwiftUI

extension View {
    /// The ambient, color-shifting backdrop behind every screen.
    func lumenBackground() -> some View {
        background { LumenBackdrop() }
    }
}

private struct LumenBackdrop: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        AmbientBackground(tint: app.player.ambient, enabled: app.settings.ambient)
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                if let hero = heroVideo {
                    HeroBanner(video: hero)
                } else {
                    Greeting().padding(.horizontal, 28).padding(.top, 12)
                }

                let resume = app.library.continueWatching
                if !resume.isEmpty {
                    Shelf(title: "Continue watching", items: resume) { entry in
                        VideoCard(video: entry.video)
                    }
                }

                if !app.auth.isSignedIn && app.library.channels.isEmpty {
                    WelcomeCard().padding(.horizontal, 28)
                }

                ForEach(app.home.sections) { section in
                    HomeSectionView(section: section)
                }

                if app.home.isLoading && app.home.sections.isEmpty {
                    LoadingGrid().padding(.horizontal, 28)
                }
            }
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .refreshable {
            await app.subscriptions.refresh(force: true)
            await app.home.refresh(app: app, force: true)
        }
        .navigationTitle("Home")
        .toolbarTitleDisplayMode(.inlineLarge)
        .mainToolbar(app)
        .lumenBackground()
        .onChange(of: app.subscriptions.lastUpdated) {
            Task { await app.home.refresh(app: app, force: true) }
        }
    }

    private var heroVideo: Video? {
        let watched = Set(app.library.history.map(\.id))
        return app.subscriptions.videos.first { !watched.contains($0.id) && !$0.isShort && !app.library.isHidden($0.id) }
            ?? app.home.sections.first?.items.compactMap(\.asVideo).first { !watched.contains($0.id) }
    }
}

private struct Greeting: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(greeting).font(.largeTitle.weight(.bold))
            Text("Ad-free, sponsor-free, all yours.").font(.title3).foregroundStyle(.secondary)
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let part = hour < 5 ? "Good night" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        if let name = app.auth.account?.name.split(separator: " ").first { return "\(part), \(name)" }
        return part
    }
}

/// A wide featured video at the top of Home, extending under the sidebar.
private struct HeroBanner: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: video.largeThumbnailURL, maxPixel: 1800)
                .frame(height: 440)
                .clipped()
                .backgroundExtensionEffect()
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.15), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                }
            VStack(alignment: .leading, spacing: 14) {
                Text("NEW FROM \((video.channelName ?? "your channels").uppercased())")
                    .font(.caption.weight(.heavy))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.8))
                Text(video.title)
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(maxWidth: 720, alignment: .leading)
                    .shadow(color: .black.opacity(0.4), radius: 12)
                HStack(spacing: 12) {
                    Button { app.player.play(video) } label: {
                        Label("Play", systemImage: "play.fill").font(.headline).padding(.horizontal, 10)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.extraLarge)
                    Button { app.library.toggleWatchLater(video) } label: {
                        Label(app.library.isInWatchLater(video.id) ? "Saved" : "Watch Later",
                              systemImage: app.library.isInWatchLater(video.id) ? "checkmark" : "clock")
                            .font(.headline)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.extraLarge)
                    if !video.statsLine.isEmpty {
                        Text(video.statsLine).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.8)).padding(.leading, 6)
                    }
                }
                .environment(\.colorScheme, .dark)
            }
            .padding(.horizontal, 36)
            .padding(.bottom, 34)
        }
        .frame(height: 440)
        .contentShape(.rect)
        .onTapGesture { app.player.play(video) }
    }
}

private struct WelcomeCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            LumenMark(size: 84)
            VStack(alignment: .leading, spacing: 8) {
                Text("Bring your YouTube with you").font(.title2.weight(.bold))
                Text("Sign in with Google to load your subscriptions, playlists and likes. Or just search and subscribe to channels here; Lumen keeps them on this iPad.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { app.showSettings = true } label: {
                        Label("Sign in with Google", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .buttonStyle(.glassProminent)
                    Button { app.router.tab = .search } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.glass)
                }
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(26)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
    }
}

struct HomeSectionView: View {
    let section: HomeSection

    var body: some View {
        switch section.style {
        case .shelf:
            Shelf(title: section.title, subtitle: section.subtitle, items: section.items) { item in FeedItemCard(item: item) }
        case .shorts:
            Shelf(title: section.title, items: section.items, minCardWidth: 190) { item in
                if let v = item.asVideo { ShortCard(video: v) }
            }
        case .grid:
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(section.title, subtitle: section.subtitle)
                LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                    ForEach(section.items) { item in FeedItemCard(item: item) }
                }
            }
            .padding(.horizontal, 28)
        }
    }
}
