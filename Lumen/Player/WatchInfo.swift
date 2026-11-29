import SwiftUI

/// Title, channel, actions and description under the video.
struct WatchInfo: View {
    @Environment(AppModel.self) private var app
    @State private var expanded = false

    var body: some View {
        let player = app.player
        if let video = player.video {
            VStack(alignment: .leading, spacing: 16) {
                Text(video.title.isEmpty ? " " : video.title)
                    .font(.title2.weight(.bold))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("watch-title")

                HStack(spacing: 10) {
                    Text([player.details?.fullViewsText ?? video.viewsText, player.details?.dateText ?? video.publishedText]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    AdFreeBadge()
                }

                ChannelBar(video: video)
                ActionBar(video: video)

                if !(player.details?.chapters.isEmpty ?? true) {
                    ChapterStrip()
                }

                if let description = player.details?.description, !description.isEmpty {
                    DescriptionCard(text: description, expanded: $expanded)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: player.details?.video.id)
            .task(id: video.id) {
                expanded = false
                await app.loadRating(for: video.id)
            }
        }
    }
}

private struct AdFreeBadge: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Label("Ad-free", systemImage: "checkmark.shield.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.green)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .glassEffect(.regular.tint(.green.opacity(0.12)), in: .capsule)
            .help("Lumen plays videos without ads and skips sponsor segments.")
    }
}

private struct ChannelBar: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        let channel = app.player.details?.channel
            ?? video.channelID.map { ChannelSummary(id: $0, name: video.channelName ?? "", avatar: video.channelAvatar) }
        HStack(spacing: 12) {
            Button {
                if let id = channel?.id { app.open(.channel(id)) }
            } label: {
                HStack(spacing: 12) {
                    Avatar(url: channel?.avatar, size: 46, name: channel?.name ?? "")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(channel?.name ?? video.channelName ?? "").font(.headline).lineLimit(1)
                        if let subs = channel?.subscribersText {
                            Text(subs).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            if let channel {
                SubscribeButton(channel: channel)
            }
        }
    }
}

struct SubscribeButton: View {
    let channel: ChannelSummary
    @Environment(AppModel.self) private var app

    var body: some View {
        let following = app.library.isFollowing(channel.id)
        Group {
            if following {
                Button { Task { await app.toggleSubscription(channel) } } label: {
                    Label("Subscribed", systemImage: "checkmark").padding(.horizontal, 4)
                }
                .buttonStyle(.glass)
            } else {
                Button { Task { await app.toggleSubscription(channel) } } label: {
                    Label("Subscribe", systemImage: "plus").padding(.horizontal, 4)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .controlSize(.large)
        .font(.subheadline.weight(.semibold))
        .sensoryFeedback(.success, trigger: following)
    }
}

private struct ActionBar: View {
    let video: Video
    @Environment(AppModel.self) private var app
    @Namespace private var glass

    var body: some View {
        let player = app.player
        let rating = app.rating(for: video.id)
        let likes = player.details?.likeCount.map(Format.compact) ?? player.details?.likesText ?? player.votes.map { Format.compact($0.likes) }
        let dislikes = player.votes.map { Format.compact($0.dislikes) }
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 10) {
                    HStack(spacing: 0) {
                        Button { Task { await app.rate(video.id, rating == "like" ? "none" : "like") } } label: {
                            Label(likes ?? "Like", systemImage: rating == "like" ? "hand.thumbsup.fill" : "hand.thumbsup")
                                .padding(.horizontal, 16).padding(.vertical, 11)
                        }
                        Divider().frame(height: 22).overlay(.white.opacity(0.3))
                        Button { Task { await app.rate(video.id, rating == "dislike" ? "none" : "dislike") } } label: {
                            Label(dislikes ?? "Dislike", systemImage: rating == "dislike" ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                .padding(.horizontal, 16).padding(.vertical, 11)
                        }
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("rate", in: glass)

                    action(app.library.isInWatchLater(video.id) ? "Saved" : "Watch Later",
                           app.library.isInWatchLater(video.id) ? "clock.fill" : "clock") {
                        app.library.toggleWatchLater(video)
                    }

                    ShareLink(item: video.watchURL, subject: Text(video.title)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .padding(.horizontal, 16).padding(.vertical, 11)
                            .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)

                    if app.auth.isSignedIn {
                        Menu {
                            if app.playlists.isEmpty {
                                Text("No playlists yet")
                            }
                            ForEach(app.playlists) { list in
                                Button(list.title) { Task { await app.add(video, to: list) } }
                            }
                        } label: {
                            Label("Save", systemImage: "text.badge.plus")
                                .padding(.horizontal, 16).padding(.vertical, 11)
                                .glassEffect(.regular.interactive(), in: .capsule)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .task { await app.loadPlaylistsIfNeeded() }
                    }

                    if !player.segments.isEmpty {
                        let total = player.segments.reduce(0) { $0 + $1.end - $1.start }
                        Label("\(player.segments.count) \(player.segments.count == 1 ? "segment" : "segments") · \(Format.clock(total))", systemImage: "forward.end.alt.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 11)
                            .glassEffect(.regular.tint(.green.opacity(0.15)), in: .capsule)
                            .help("SponsorBlock segments in this video")
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .contentTransition(.symbolEffect(.replace))
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

private struct ChapterStrip: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        let chapters = player.details?.chapters ?? []
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(chapters) { chapter in
                    let current = player.currentChapter?.start == chapter.start
                    Button { player.seek(to: chapter.start) } label: {
                        HStack(spacing: 10) {
                            if let thumb = chapter.thumbnail {
                                RemoteImage(url: thumb, maxPixel: 240)
                                    .frame(width: 84, height: 47)
                                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chapter.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                Text(Format.clock(chapter.start)).font(.caption.monospacedDigit()).foregroundStyle(current ? Color.lumenAccent : Color.secondary)
                            }
                            .frame(width: 150, alignment: .leading)
                        }
                        .padding(8)
                        .glassEffect(current ? .regular.tint(Color.lumenAccent.opacity(0.3)).interactive() : .regular.interactive(),
                                     in: .rect(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }
}

private struct DescriptionCard: View {
    let text: String
    @Binding var expanded: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(DescriptionText.attributed(text))
                .font(.callout)
                .lineLimit(expanded ? nil : 4)
                .textSelection(.enabled)
                .tint(Color.lumenAccent)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(expanded ? "Show less" : "Show more") {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { expanded.toggle() }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .glassPanel(cornerRadius: 24)
        .environment(\.openURL, OpenURLAction { url in
            app.handle(url) ? .handled : .systemAction
        })
    }
}

enum DescriptionText {
    /// Links, timestamps and hashtags made tappable.
    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        let ns = text as NSString
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let url = match.url, let range = Range(match.range, in: text),
                      let lower = AttributedString.Index(range.lowerBound, within: result),
                      let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
                result[lower..<upper].link = url
            }
        }
        for match in text.matches(of: #/\b(?:\d{1,2}:)?\d{1,2}:\d{2}\b/#) {
            guard let seconds = Format.seconds(fromClock: String(match.output)),
                  let lower = AttributedString.Index(match.range.lowerBound, within: result),
                  let upper = AttributedString.Index(match.range.upperBound, within: result),
                  result[lower..<upper].link == nil else { continue }
            result[lower..<upper].link = URL(string: "lumen://seek?t=\(seconds)")
        }
        return result
    }
}
