import SwiftUI

@main
struct LumenApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(app.settings.accent.color)
                .onOpenURL { url in app.handle(url) }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var router = app.router
        @Bindable var model = app
        ZStack {
            AmbientBackground(tint: app.player.ambient, enabled: app.settings.ambient)

            TabView(selection: $router.tab) {
                Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                    NavigationStack(path: $router.home) { HomeView().appRoutes() }
                }
                Tab("Subscriptions", systemImage: "play.square.stack.fill", value: AppTab.subscriptions) {
                    NavigationStack(path: $router.subscriptions) { SubscriptionsView().appRoutes() }
                }
                Tab("Explore", systemImage: "safari.fill", value: AppTab.explore) {
                    NavigationStack(path: $router.explore) { ExploreView().appRoutes() }
                }
                Tab("Library", systemImage: "books.vertical.fill", value: AppTab.library) {
                    NavigationStack(path: $router.library) { LibraryView().appRoutes() }
                }
                Tab(value: AppTab.search, role: .search) {
                    NavigationStack(path: $router.search) { SearchView().appRoutes() }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabViewSidebarHeader {
                HStack(spacing: 10) {
                    LumenMark(size: 30)
                    Text("Lumen").font(.title2.weight(.bold))
                }
                .padding(.vertical, 6)
            }
            .tabViewSidebarBottomBar {
                SidebarAccountRow()
            }
            .tabBarMinimizeBehavior(.onScrollDown)

            PlayerOverlay()

            if let toast = app.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, app.player.presentation == .mini ? 150 : 34)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView()
        }
        .task {
            await app.subscriptions.refresh()
            await app.home.refresh(app: app)
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background { app.library.saveNow() }
            if newPhase == .active { Task { await app.subscriptions.refresh() } }
        }
    }
}

extension View {
    func appRoutes() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .channel(let id): ChannelView(channelID: id)
            case .playlist(let id): PlaylistView(playlistID: id)
            case .history: HistoryView()
            case .watchLater: WatchLaterView()
            case .liked: LikedView()
            case .playlists: PlaylistsView()
            case .channels: ChannelsView()
            }
        }
    }

    /// The settings and account buttons every top-level screen shows.
    func mainToolbar(_ app: AppModel) -> some View {
        toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { app.showSettings = true } label: {
                    if let picture = app.auth.account?.picture {
                        Avatar(url: picture, size: 30)
                    } else {
                        Image(systemName: "gearshape")
                    }
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settings-button")
            }
        }
    }
}

/// Lumen's mark: a play triangle in a rounded lens.
struct LumenMark: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.3, blue: 0.45), Color(red: 0.45, green: 0.25, blue: 1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.45, weight: .black))
                .foregroundStyle(.white)
                .offset(x: size * 0.03)
        }
        .frame(width: size, height: size)
    }
}

private struct SidebarAccountRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.showSettings = true } label: {
            HStack(spacing: 10) {
                if let account = app.auth.account {
                    Avatar(url: account.picture, size: 34, name: account.name)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("Settings").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Image(systemName: "person.crop.circle.badge.plus").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Sign in with Google").font(.subheadline.weight(.semibold))
                        Text("Settings").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "gearshape").foregroundStyle(.secondary)
            }
            .padding(10)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
