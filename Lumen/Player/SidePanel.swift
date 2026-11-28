import SwiftUI

enum SidePanelTab: String, CaseIterable, Identifiable {
    case upNext = "Up next"
    case comments = "Comments"
    case chapters = "Chapters"
    var id: String { rawValue }
}

/// Up next, comments and chapters beside (or under) the video.
struct SidePanel: View {
    @Binding var selection: SidePanelTab
    var scrolls: Bool

    @Environment(AppModel.self) private var app
    @Namespace private var pill

    var body: some View {
        let hasChapters = !(app.player.details?.chapters.isEmpty ?? true)
        let tabs = SidePanelTab.allCases.filter { $0 != .chapters || hasChapters }
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(tabs) { tab in
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { selection = tab }
                    } label: {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(.semibold))
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity)
                            .background {
                                if selection == tab {
                                    Capsule().fill(Color.lumenAccent.opacity(0.85))
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(selection == tab ? Color.white : Color.secondary)
                }
            }
            .padding(4)
            .glassEffect(.regular, in: .capsule)
            .padding(scrolls ? 12 : 0)
            .padding(.bottom, scrolls ? 0 : 14)

            if scrolls {
                ScrollView {
                    content.padding(.horizontal, 14).padding(.bottom, 24).padding(.top, 6)
                }
                .scrollIndicators(.hidden)
                .scrollEdgeEffectStyle(.soft, for: .top)
            } else {
                content
            }
        }
        .background {
            if scrolls {
                RoundedRectangle(cornerRadius: 30, style: .continuous).fill(.black.opacity(0.22))
            }
        }
        .clipShape(.rect(cornerRadius: scrolls ? 30 : 0, style: .continuous))
        .onChange(of: hasChapters) { _, has in
            if !has && selection == .chapters { selection = .upNext }
        }
    }

    @ViewBuilder private var content: some View {
        switch selection {
        case .upNext: UpNextList()
        case .comments:
            CommentsView(token: app.player.details?.commentsToken, videoID: app.player.video?.id ?? "")
        case .chapters: ChapterList()
        }
    }
}

private struct UpNextList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        let player = app.player
        LazyVStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Up next").font(.headline)
                Spacer()
                Toggle(isOn: $settings.autoplay) {
                    Text("Autoplay").font(.subheadline).foregroundStyle(.secondary)
                }
                .fixedSize()
                .tint(Color.lumenAccent)
            }
            if !player.queue.isEmpty {
                ForEach(player.queue) { video in
                    VideoRow(video: video, thumbnailWidth: 150)
                        .overlay(alignment: .topTrailing) {
                            Button { player.removeFromQueue(video.id) } label: {
                                Image(systemName: "xmark.circle.fill").font(.title3).symbolRenderingMode(.hierarchical)
                            }
                            .buttonStyle(.plain)
                        }
                }
                Divider().padding(.vertical, 4)
            }
            if player.details == nil && player.error == nil {
                ForEach(0..<6, id: \.self) { _ in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.5)).frame(width: 150, height: 84)
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary.opacity(0.5)).frame(height: 12)
                            RoundedRectangle(cornerRadius: 4).fill(.quaternary.opacity(0.4)).frame(width: 90, height: 10)
                        }
                    }
                }
            }
            ForEach(player.upNext.filter { !player.queue.contains($0) && !app.library.isHidden($0.id) }) { video in
                VideoRow(video: video, thumbnailWidth: 150)
            }
        }
    }
}

private struct ChapterList: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(player.details?.chapters ?? []) { chapter in
                let current = player.currentChapter?.start == chapter.start
                Button { player.seek(to: chapter.start) } label: {
                    HStack(spacing: 12) {
                        if let thumb = chapter.thumbnail {
                            RemoteImage(url: thumb, maxPixel: 300)
                                .frame(width: 120, height: 68)
                                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(chapter.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            Text(Format.clock(chapter.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if current {
                            Image(systemName: "waveform").foregroundStyle(.tint).symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        }
                    }
                    .padding(8)
                    .background(current ? Color.lumenAccent.opacity(0.18) : .clear, in: .rect(cornerRadius: 16, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CommentsView: View {
    let token: String?
    let videoID: String

    @Environment(AppModel.self) private var app
    @State private var page = CommentPage()
    @State private var loading = false
    @State private var failed = false
    @State private var sortTitle: String?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(page.countText ?? app.player.details?.commentsCountText.map { "\($0) comments" } ?? "Comments")
                    .font(.headline)
                Spacer()
                if !page.sorts.isEmpty {
                    Menu {
                        ForEach(page.sorts, id: \.token) { sort in
                            Button(sort.title) {
                                sortTitle = sort.title
                                Task { await load(sort.token, replace: true) }
                            }
                        }
                    } label: {
                        Label(sortTitle ?? page.sorts.first?.title ?? "Sort", systemImage: "line.3.horizontal.decrease")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glass)
                }
            }
            if token == nil, app.player.details != nil {
                Text("Comments are turned off.").foregroundStyle(.secondary)
            }
            ForEach(page.comments) { comment in
                CommentRow(comment: comment)
                    .onAppear {
                        if comment.id == page.comments.last?.id, let next = page.continuation {
                            Task { await load(next, replace: false) }
                        }
                    }
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if failed {
                ErrorBanner(message: "Comments didn't load.") { Task { await load(token, replace: true) } }
            }
        }
        .task(id: token) {
            page = CommentPage()
            sortTitle = nil
            await load(token, replace: true)
        }
    }

    private func load(_ token: String?, replace: Bool) async {
        guard let token, !loading else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let next = try await InnerTube.shared.comments(token)
            if replace {
                var fresh = next
                if fresh.sorts.isEmpty { fresh.sorts = page.sorts }
                if fresh.countText == nil { fresh.countText = page.countText }
                page = fresh
            } else {
                let known = Set(page.comments.map(\.id))
                page.comments += next.comments.filter { !known.contains($0.id) }
                page.continuation = next.continuation
            }
        } catch {
            failed = true
        }
    }
}

private struct CommentRow: View {
    let comment: Comment
    var isReply = false

    @Environment(AppModel.self) private var app
    @State private var replies: [Comment] = []
    @State private var repliesToken: String?
    @State private var showingReplies = false
    @State private var loadingReplies = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(url: comment.authorAvatar, size: isReply ? 28 : 36, name: comment.author)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if comment.isPinned {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(comment.author)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, comment.isCreator ? 8 : 0).padding(.vertical, comment.isCreator ? 2 : 0)
                        .background(comment.isCreator ? Color.white.opacity(0.18) : .clear, in: .capsule)
                    if comment.isVerified { Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(.secondary) }
                    if let published = comment.published {
                        Text(published).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Text(DescriptionText.attributed(comment.text))
                    .font(.subheadline)
                    .textSelection(.enabled)
                    .tint(Color.lumenAccent)
                    .environment(\.openURL, OpenURLAction { url in app.handle(url) ? .handled : .systemAction })
                HStack(spacing: 16) {
                    if let likes = comment.likes {
                        Label(likes, systemImage: "hand.thumbsup").font(.caption).foregroundStyle(.secondary)
                    }
                    if comment.isHearted {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(.red)
                    }
                    if !isReply, comment.replyCount > 0, comment.repliesToken != nil {
                        Button {
                            withAnimation(.spring(response: 0.35)) { showingReplies.toggle() }
                            if showingReplies && replies.isEmpty { Task { await loadReplies(comment.repliesToken) } }
                        } label: {
                            Label("\(comment.replyCount) \(comment.replyCount == 1 ? "reply" : "replies")",
                                  systemImage: showingReplies ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                    }
                }
                if showingReplies {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(replies) { reply in CommentRow(comment: reply, isReply: true) }
                        if loadingReplies {
                            ProgressView()
                        } else if let more = repliesToken {
                            Button("Show more replies") { Task { await loadReplies(more) } }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.plain)
                                .foregroundStyle(.tint)
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    private func loadReplies(_ token: String?) async {
        guard let token, !loadingReplies else { return }
        loadingReplies = true
        defer { loadingReplies = false }
        if let page = try? await InnerTube.shared.comments(token) {
            replies += page.comments
            repliesToken = page.continuation
        }
    }
}
