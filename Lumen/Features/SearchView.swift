import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var submitted = ""
    @State private var filters = SearchFilters()
    @State private var page: FeedPage?
    @State private var loading = false
    @State private var loadingMore = false
    @State private var error: String?
    @State private var suggestions: [String] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if submitted.isEmpty {
                    idle
                } else {
                    FilterBar(filters: $filters)
                    if let error {
                        ErrorBanner(message: error) { Task { await run() } }.padding(.horizontal, 28)
                    }
                    if loading && page == nil {
                        LoadingGrid().padding(.horizontal, 28)
                    } else if let page {
                        if page.items.isEmpty {
                            EmptyStateView(title: "No results", systemImage: "magnifyingglass",
                                           message: "Try other words or fewer filters.")
                        }
                        ForEach(page.sections) { section in
                            FeedSectionView(section: section, asGrid: section.title == nil)
                        }
                        if page.continuation != nil {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding()
                                .onAppear { Task { await loadMore() } }
                        }
                    }
                }
            }
            .padding(.vertical, 16)
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle(submitted.isEmpty ? "Search" : submitted)
        .toolbarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search YouTube or paste a link")
        .searchSuggestions {
            ForEach(suggestions, id: \.self) { s in
                Label(s, systemImage: "magnifyingglass").searchCompletion(s)
            }
        }
        .onSubmit(of: .search) { submit(query) }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, query != submitted else {
                suggestions = []
                return
            }
            suggestions = await InnerTube.shared.suggestions(for: query)
        }
        .onChange(of: filters) { Task { await run() } }
        .mainToolbar(app)
        .lumenBackground()
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 30) {
            if !app.library.recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Recent searches") {
                        Button("Clear") { app.library.clearSearches() }.buttonStyle(.glass)
                    }
                    FlowChips(items: app.library.recentSearches, systemImage: "clock.arrow.circlepath") { submit($0) }
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Try")
                FlowChips(items: ["lofi hip hop", "space documentaries", "iPad tips", "cooking at home", "f1 highlights", "chess"],
                          systemImage: "sparkle.magnifyingglass") { submit($0) }
            }
            Label("Paste a YouTube link to open it right away.", systemImage: "link")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28)
        .padding(.top, 10)
    }

    private func submit(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let id = AppModel.videoID(in: q) {
            app.player.play(Video(id: id, title: ""))
            return
        }
        query = q
        submitted = q
        suggestions = []
        app.library.rememberSearch(q)
        Task { await run() }
    }

    private func run() async {
        guard !submitted.isEmpty else { return }
        let q = submitted
        loading = true
        error = nil
        page = nil
        defer { loading = false }
        do {
            let result = try await InnerTube.shared.search(q, params: filters.params)
            guard q == submitted else { return }
            page = result
            app.library.adsBlockedTotal += result.adsBlocked
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let token = page?.continuation, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let more = try? await InnerTube.shared.searchMore(token) else {
            page?.continuation = nil
            return
        }
        app.library.adsBlockedTotal += more.adsBlocked
        // Append plain results to the main grid, keep shelves as they come.
        var current = page ?? FeedPage()
        let known = Set(current.items.map(\.id))
        for var section in more.sections {
            section.items.removeAll { known.contains($0.id) }
            guard !section.items.isEmpty else { continue }
            if section.title == nil, let last = current.sections.lastIndex(where: { $0.title == nil }) {
                current.sections[last].items += section.items
            } else {
                section.id += "-\(current.sections.count)"
                current.sections.append(section)
            }
        }
        current.continuation = more.continuation
        page = current
    }
}

private struct FilterBar: View {
    @Binding var filters: SearchFilters

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    menu("Sort", value: sortTitle, isOn: filters.sort != .relevance) {
                        Picker("Sort by", selection: $filters.sort) {
                            Text("Relevance").tag(SearchFilters.Sort.relevance)
                            Text("Upload date").tag(SearchFilters.Sort.date)
                            Text("View count").tag(SearchFilters.Sort.views)
                            Text("Rating").tag(SearchFilters.Sort.rating)
                        }
                    }
                    menu("Type", value: typeTitle, isOn: filters.kind != .any) {
                        Picker("Type", selection: $filters.kind) {
                            Text("Everything").tag(SearchFilters.Kind.any)
                            Text("Videos").tag(SearchFilters.Kind.video)
                            Text("Channels").tag(SearchFilters.Kind.channel)
                            Text("Playlists").tag(SearchFilters.Kind.playlist)
                        }
                    }
                    menu("Uploaded", value: dateTitle, isOn: filters.uploaded != .any) {
                        Picker("Upload date", selection: $filters.uploaded) {
                            Text("Any time").tag(SearchFilters.Uploaded.any)
                            Text("Last hour").tag(SearchFilters.Uploaded.hour)
                            Text("Today").tag(SearchFilters.Uploaded.today)
                            Text("This week").tag(SearchFilters.Uploaded.week)
                            Text("This month").tag(SearchFilters.Uploaded.month)
                            Text("This year").tag(SearchFilters.Uploaded.year)
                        }
                    }
                    menu("Length", value: lengthTitle, isOn: filters.length != .any) {
                        Picker("Length", selection: $filters.length) {
                            Text("Any length").tag(SearchFilters.Length.any)
                            Text("Under 4 minutes").tag(SearchFilters.Length.short)
                            Text("4–20 minutes").tag(SearchFilters.Length.medium)
                            Text("Over 20 minutes").tag(SearchFilters.Length.long)
                        }
                    }
                    GlassChip(title: "Live", systemImage: "dot.radiowaves.left.and.right", isOn: filters.live) { filters.live.toggle() }
                    GlassChip(title: "4K", systemImage: "4k.tv", isOn: filters.fourK) { filters.fourK.toggle() }
                    if !filters.isDefault {
                        Button("Reset") { filters = SearchFilters() }.buttonStyle(.glass)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func menu<Content: View>(_ title: String, value: String?, isOn: Bool, @ViewBuilder content: () -> Content) -> some View {
        Menu { content() } label: {
            HStack(spacing: 6) {
                Text(value ?? title)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .glassEffect(isOn ? .regular.tint(Color.lumenAccent).interactive() : .regular.interactive(), in: .capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
    }

    private var sortTitle: String? {
        switch filters.sort {
        case .relevance: return nil
        case .date: return "Newest"
        case .views: return "Most viewed"
        case .rating: return "Top rated"
        }
    }

    private var typeTitle: String? {
        switch filters.kind {
        case .any: return nil
        case .video: return "Videos"
        case .channel: return "Channels"
        case .playlist: return "Playlists"
        }
    }

    private var dateTitle: String? {
        switch filters.uploaded {
        case .any: return nil
        case .hour: return "Last hour"
        case .today: return "Today"
        case .week: return "This week"
        case .month: return "This month"
        case .year: return "This year"
        }
    }

    private var lengthTitle: String? {
        switch filters.length {
        case .any: return nil
        case .short: return "Short"
        case .medium: return "Medium"
        case .long: return "Long"
        }
    }
}

/// Chips that wrap onto new lines.
struct FlowChips: View {
    let items: [String]
    var systemImage: String?
    let action: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 10) {
            ForEach(items, id: \.self) { item in
                Button { action(item) } label: {
                    HStack(spacing: 6) {
                        if let systemImage { Image(systemName: systemImage).foregroundStyle(.secondary) }
                        Text(item)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.glass)
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
