import SwiftUI

struct SubscriptionsView: View {
    @Environment(AppModel.self) private var app
    @State private var filter = Filter.all
    @State private var channelFilter: String?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", today = "Today", week = "This week", unwatched = "Unwatched", live = "Live"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if app.library.channels.isEmpty {
                    EmptyStateView(
                        title: "No subscriptions yet",
                        systemImage: "play.square.stack",
                        message: app.auth.isSignedIn
                            ? "Your Google account isn't subscribed to any channels. Subscribe from any channel page."
                            : "Sign in with Google to bring your subscriptions, or subscribe to channels from their pages.",
                        actionTitle: app.auth.isSignedIn ? nil : "Sign in with Google",
                        action: app.auth.isSignedIn ? nil : { app.showSettings = true }
                    )
                    .padding(.top, 80)
                } else {
                    channelStrip
                    filterBar
                    if let error = app.subscriptions.error {
                        ErrorBanner(message: error) { Task { await app.subscriptions.refresh(force: true) } }
                            .padding(.horizontal, 28)
                    }
                    let groups = grouped
                    if groups.isEmpty {
                        if app.subscriptions.isLoading {
                            LoadingGrid().padding(.horizontal, 28)
                        } else {
                            EmptyStateView(title: "Nothing here", systemImage: "line.3.horizontal.decrease.circle",
                                           message: "No videos match this filter.")
                        }
                    }
                    ForEach(groups, id: \.title) { group in
                        VStack(alignment: .leading, spacing: 16) {
                            SectionHeader(group.title)
                            LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                                ForEach(group.videos) { VideoCard(video: $0) }
                            }
                        }
                        .padding(.horizontal, 28)
                    }
                }
            }
            .padding(.vertical, 16)
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .refreshable { await app.subscriptions.refresh(force: true) }
        .navigationTitle("Subscriptions")
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if app.subscriptions.isLoading {
                    ProgressView()
                } else {
                    Button { Task { await app.subscriptions.refresh(force: true) } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.channels) { Image(systemName: "person.2") }
                    .accessibilityLabel("Manage channels")
            }
        }
        .mainToolbar(app)
        .lumenBackground()
        .task { await app.subscriptions.refresh() }
    }

    private var channelStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(app.library.channels) { channel in
                    let selected = channelFilter == channel.id
                    Button {
                        withAnimation(.spring(response: 0.35)) { channelFilter = selected ? nil : channel.id }
                    } label: {
                        VStack(spacing: 8) {
                            Avatar(url: channel.avatar, size: 64, name: channel.name)
                                .padding(4)
                                .glassEffect(selected ? .regular.tint(Color.accentColor.opacity(0.6)).interactive() : .regular.interactive(), in: .circle)
                            Text(channel.name)
                                .font(.caption.weight(selected ? .bold : .regular))
                                .lineLimit(1)
                                .frame(width: 80)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { app.open(.channel(channel.id)) } label: { Label("Open channel", systemImage: "person.crop.square") }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private var filterBar: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(Filter.allCases) { f in
                        GlassChip(title: f.rawValue, isOn: filter == f) {
                            withAnimation(.spring(response: 0.35)) { filter = f }
                        }
                    }
                    if let id = channelFilter, let channel = app.library.channels.first(where: { $0.id == id }) {
                        GlassChip(title: channel.name, systemImage: "xmark", isOn: true) {
                            withAnimation { channelFilter = nil }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
        }
        .scrollIndicators(.hidden)
    }

    private struct DayGroup {
        var title: String
        var videos: [Video]
    }

    private var grouped: [DayGroup] {
        let calendar = Calendar.current
        let now = Date()
        let watched = Set(app.library.history.filter { $0.progress > 0.8 }.map(\.id))
        let videos = app.subscriptions.videos.filter { v in
            if app.library.isHidden(v.id) { return false }
            if app.settings.hideShorts && v.isShort { return false }
            if let channelFilter, v.channelID != channelFilter { return false }
            let date = v.publishedDate ?? .distantPast
            switch filter {
            case .all: return true
            case .today: return calendar.isDateInToday(date)
            case .week: return now.timeIntervalSince(date) < 7 * 86400
            case .unwatched: return !watched.contains(v.id)
            case .live: return v.isLive
            }
        }
        var groups: [DayGroup] = []
        for v in videos {
            let date = v.publishedDate ?? .distantPast
            let title: String
            if calendar.isDateInToday(date) { title = "Today" }
            else if calendar.isDateInYesterday(date) { title = "Yesterday" }
            else if now.timeIntervalSince(date) < 7 * 86400 { title = "This week" }
            else if now.timeIntervalSince(date) < 30 * 86400 { title = "This month" }
            else { title = "Earlier" }
            if groups.last?.title == title { groups[groups.count - 1].videos.append(v) } else { groups.append(DayGroup(title: title, videos: [v])) }
        }
        return groups
    }
}

struct ChannelsView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""

    var body: some View {
        let channels = app.library.channels.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 220), spacing: 20)], spacing: 20) {
                ForEach(channels) { channel in
                    ChannelCard(channel: channel)
                        .contextMenu {
                            Button(role: .destructive) { Task { await app.toggleSubscription(channel) } } label: {
                                Label("Unsubscribe", systemImage: "person.crop.circle.badge.minus")
                            }
                        }
                }
            }
            .padding(28)
            .padding(.bottom, 100)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Filter channels")
        .navigationTitle("Channels (\(app.library.channels.count))")
        .lumenBackground()
    }
}
