import SwiftUI

struct ChannelView: View {
    let channelID: String
    @Environment(AppModel.self) private var app
    @State private var page: ChannelPage?
    @State private var tab: ChannelTab?
    @State private var content: FeedPage?
    @State private var error: String?
    @State private var loadingMore = false
    @State private var showAbout = false
    @Namespace private var glass

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if let page {
                    header(page)
                    tabBar(page)
                    if let content {
                        ForEach(content.sections) { section in
                            FeedSectionView(section: section, asGrid: section.title == nil)
                        }
                        if content.continuation != nil {
                            ProgressView().frame(maxWidth: .infinity).padding()
                                .onAppear { Task { await loadMore() } }
                        }
                    } else {
                        LoadingGrid().padding(.horizontal, 28)
                    }
                } else if let error {
                    ErrorBanner(message: error) { Task { await load() } }.padding(28)
                } else {
                    ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(.top, 140)
                }
            }
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle(page?.channel.name ?? "")
        .toolbarTitleDisplayMode(.inline)
        .lumenBackground()
        .task(id: channelID) { await load() }
        .sheet(isPresented: $showAbout) {
            if let page {
                NavigationStack {
                    ScrollView {
                        Text(page.description ?? "").padding(24).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    .navigationTitle("About \(page.channel.name)")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAbout = false } } }
                }
            }
        }
    }

    private func header(_ page: ChannelPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let banner = page.banner {
                RemoteImage(url: banner, maxPixel: 2000)
                    .frame(height: 220)
                    .clipped()
                    .backgroundExtensionEffect()
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    }
            }
            HStack(alignment: .center, spacing: 22) {
                Avatar(url: page.channel.avatar, size: 120, name: page.channel.name)
                    .overlay { Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
                VStack(alignment: .leading, spacing: 6) {
                    Text(page.channel.name).font(.largeTitle.weight(.bold)).lineLimit(1)
                    Text([page.channel.handle, page.channel.subscribersText, page.channel.videoCountText].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let description = page.description, !description.isEmpty {
                        Button { showAbout = true } label: {
                            HStack(spacing: 4) {
                                Text(description.replacingOccurrences(of: "\n", with: " ")).lineLimit(2).multilineTextAlignment(.leading)
                                Image(systemName: "chevron.right").font(.caption.weight(.bold))
                            }
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 640, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
                SubscribeButton(channel: page.channel)
            }
            .padding(.horizontal, 28)
            .padding(.top, page.banner == nil ? 20 : -40)
        }
    }

    private func tabBar(_ page: ChannelPage) -> some View {
        let tabs = page.tabs.filter { ["Videos", "Shorts", "Live", "Playlists", "Podcasts", "Releases", "Courses"].contains($0.title) }
        return ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(tabs) { t in
                        let on = (tab ?? tabs.first) == t
                        Button {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { tab = t }
                            Task { await loadTab(t) }
                        } label: {
                            Text(t.title).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .glassEffect(on ? .regular.tint(Color.lumenAccent).interactive() : .regular.interactive(), in: .capsule)
                                .glassEffectID(t.id, in: glass)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func load() async {
        error = nil
        do {
            // Open on the Videos tab: it's what you almost always want.
            var first = try await InnerTube.shared.channel(channelID)
            if let videos = first.tabs.first(where: { $0.title == "Videos" }) {
                first.content = (try? await InnerTube.shared.channel(channelID, params: videos.params).content) ?? first.content
                tab = videos
            }
            page = first
            content = first.content
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func loadTab(_ t: ChannelTab) async {
        content = nil
        if let result = try? await InnerTube.shared.channel(channelID, params: t.params), tab == t {
            content = result.content
        }
    }

    private func loadMore() async {
        guard let token = content?.continuation, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard var more = try? await InnerTube.shared.browseMore(token) else {
            content?.continuation = nil
            return
        }
        // Continuation items don't repeat the channel, so fill it in.
        for s in more.sections.indices {
            for i in more.sections[s].items.indices {
                if case .video(var v) = more.sections[s].items[i] {
                    v.channelName = v.channelName ?? page?.channel.name
                    v.channelID = v.channelID ?? channelID
                    v.channelAvatar = v.channelAvatar ?? page?.channel.avatar
                    more.sections[s].items[i] = .video(v)
                }
            }
        }
        var current = content ?? FeedPage()
        let incoming = more.sections.flatMap(\.items)
        if let last = current.sections.indices.last {
            current.sections[last].items += incoming
        } else {
            current.sections = more.sections
        }
        current.continuation = more.continuation
        content = current
    }
}

struct PlaylistView: View {
    let playlistID: String
    @Environment(AppModel.self) private var app
    @State private var page: PlaylistPage?
    @State private var error: String?
    @State private var loadingMore = false

    var body: some View {
        ScrollView {
            if let page {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .bottom, spacing: 26) {
                        if let first = page.videos.first {
                            Thumbnail(video: first, cornerRadius: 26, large: true)
                                .frame(width: 420)
                                .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            Text(page.title).font(.largeTitle.weight(.bold)).lineLimit(3)
                            Text([page.author, page.videoCountText].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                            if let d = page.description, !d.isEmpty {
                                Text(d).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                            }
                            HStack(spacing: 12) {
                                Button { play(page.videos) } label: { Label("Play all", systemImage: "play.fill").padding(.horizontal, 6) }
                                    .buttonStyle(.glassProminent)
                                Button { play(page.videos.shuffled()) } label: { Label("Shuffle", systemImage: "shuffle").padding(.horizontal, 6) }
                                    .buttonStyle(.glass)
                            }
                            .controlSize(.large)
                            .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 20)

                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(page.videos.enumerated()), id: \.element.id) { i, video in
                            VideoRow(video: video, index: i + 1, thumbnailWidth: 200)
                                .onAppear {
                                    if i == page.videos.count - 1 { Task { await loadMore() } }
                                }
                        }
                    }
                    .padding(22)
                    .glassEffect(.regular, in: .rect(cornerRadius: 30))
                    .padding(.horizontal, 28)
                }
                .padding(.bottom, 120)
            } else if let error {
                ErrorBanner(message: error) { Task { await load() } }.padding(28)
            } else {
                ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(.top, 140)
            }
        }
        .navigationTitle(page?.title ?? "")
        .toolbarTitleDisplayMode(.inline)
        .lumenBackground()
        .task(id: playlistID) { await load() }
    }

    private func play(_ videos: [Video]) {
        guard let first = videos.first else { return }
        app.player.play(first)
        for v in videos.dropFirst().prefix(50).reversed() { app.player.enqueue(v) }
    }

    private func load() async {
        error = nil
        do {
            var result = try await InnerTube.shared.playlist(playlistID)
            if result.videos.isEmpty, app.auth.isSignedIn, let mine = try? await app.api.playlistVideos(playlistID) {
                result.videos = mine
            }
            page = result
        } catch {
            if app.auth.isSignedIn, let mine = try? await app.api.playlistVideos(playlistID) {
                page = PlaylistPage(id: playlistID, title: app.playlists.first { $0.id == playlistID }?.title ?? "Playlist", videos: mine)
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    private func loadMore() async {
        guard let token = page?.continuation, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let more = try? await InnerTube.shared.browseMore(token) else {
            page?.continuation = nil
            return
        }
        let known = Set(page?.videos.map(\.id) ?? [])
        page?.videos += more.videos.filter { !known.contains($0.id) }
        page?.continuation = more.continuation
    }
}
