import SwiftUI

enum VideoGrid {
    static let columns = [GridItem(.adaptive(minimum: 290, maximum: 480), spacing: 26, alignment: .top)]
}

struct Thumbnail: View {
    let video: Video
    var progress: Double?
    var cornerRadius: CGFloat = 20
    var large = false

    var body: some View {
        RemoteImage(url: large ? video.largeThumbnailURL : video.thumbnailURL, maxPixel: large ? 1600 : 720)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomTrailing) { badge.padding(8) }
            .overlay(alignment: .bottom) {
                if let progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.35))
                            Rectangle().fill(.tint).frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 4)
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
            }
    }

    @ViewBuilder private var badge: some View {
        if video.isLive {
            Label("LIVE", systemImage: "dot.radiowaves.left.and.right")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.red, in: .capsule)
        } else if video.isUpcoming {
            Text("SOON").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .glassEffect(.clear.tint(.black.opacity(0.35)), in: .capsule)
        } else if let duration = video.durationText {
            Text(duration)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .glassEffect(.clear.tint(.black.opacity(0.4)), in: .capsule)
        }
    }
}

struct VideoCard: View {
    let video: Video
    var showsAvatar = true
    var large = false

    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.player.play(video) } label: {
            VStack(alignment: .leading, spacing: 12) {
                Thumbnail(video: video, progress: app.library.progress(for: video.id), cornerRadius: large ? 28 : 20, large: large)
                HStack(alignment: .top, spacing: 12) {
                    if showsAvatar, video.channelAvatar != nil {
                        Avatar(url: video.channelAvatar, size: large ? 44 : 36, name: video.channelName ?? "")
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(video.title)
                            .font(large ? .title3.weight(.semibold) : .headline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(.primary)
                        if let channel = video.channelName {
                            Text(channel).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if !video.statsLine.isEmpty {
                            Text(video.statsLine).font(.footnote).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .contextMenu { VideoMenu(video: video) } preview: {
            Thumbnail(video: video, large: true).frame(width: 480)
        }
        .accessibilityIdentifier("video-\(video.id)")
    }
}

/// A compact row for "Up next", history and playlists.
struct VideoRow: View {
    let video: Video
    var index: Int?
    var thumbnailWidth: CGFloat = 168
    var isCurrent = false

    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.player.play(video) } label: {
            HStack(alignment: .top, spacing: 12) {
                if let index {
                    Text("\(index)").font(.footnote.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22).padding(.top, 30)
                }
                Thumbnail(video: video, progress: app.library.progress(for: video.id), cornerRadius: 14)
                    .frame(width: thumbnailWidth)
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                    if let channel = video.channelName {
                        Text(channel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if !video.statsLine.isEmpty {
                        Text(video.statsLine).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .contextMenu { VideoMenu(video: video) }
    }
}

struct VideoMenu: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.player.play(video) } label: { Label("Play", systemImage: "play.fill") }
        Button { app.player.enqueue(video) } label: { Label("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") }
        Button { app.library.toggleWatchLater(video) } label: {
            app.library.isInWatchLater(video.id)
                ? Label("Remove from Watch Later", systemImage: "clock.badge.xmark")
                : Label("Watch Later", systemImage: "clock.badge.plus")
        }
        if let channelID = video.channelID {
            Button { app.open(.channel(channelID)) } label: {
                Label("Go to \(video.channelName ?? "channel")", systemImage: "person.crop.square")
            }
        }
        ShareLink(item: video.watchURL) { Label("Share", systemImage: "square.and.arrow.up") }
        Button { UIPasteboard.general.url = video.watchURL } label: { Label("Copy link", systemImage: "link") }
        Divider()
        Button(role: .destructive) { app.library.hide(video.id) } label: { Label("Not interested", systemImage: "eye.slash") }
    }
}

struct ChannelCard: View {
    let channel: ChannelSummary
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.open(.channel(channel.id)) } label: {
            VStack(spacing: 10) {
                Avatar(url: channel.avatar, size: 96, name: channel.name)
                    .overlay { Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1) }
                Text(channel.name).font(.headline).lineLimit(1)
                if let subs = channel.subscribersText ?? channel.handle {
                    Text(subs).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .padding(.horizontal, 12)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistCard: View {
    let playlist: PlaylistSummary
    @Environment(AppModel.self) private var app

    var body: some View {
        Button {
            if playlist.isMix, let first = playlist.firstVideoID {
                app.player.play(Video(id: first, title: playlist.title))
            } else {
                app.open(.playlist(playlist.id))
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.quaternary.opacity(0.4))
                        .padding(.horizontal, 16).offset(y: -10)
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.quaternary.opacity(0.6))
                        .padding(.horizontal, 8).offset(y: -5)
                    RemoteImage(url: playlist.thumbnail)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 20, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            Label(playlist.videoCountText ?? "Playlist", systemImage: playlist.isMix ? "dot.radiowaves.forward" : "list.bullet")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .glassEffect(.clear.tint(.black.opacity(0.4)), in: .capsule)
                                .padding(8)
                        }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                VStack(alignment: .leading, spacing: 3) {
                    Text(playlist.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    if let channel = playlist.channelName {
                        Text(channel).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
    }
}

struct ShortCard: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.player.play(video) } label: {
            RemoteImage(url: video.thumbnail ?? URL(string: "https://i.ytimg.com/vi/\(video.id)/oardefault.jpg"))
                .aspectRatio(9 / 16, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        if let views = video.viewsText { Text(views).font(.caption2).opacity(0.8) }
                    }
                    .foregroundStyle(.white)
                    .shadow(radius: 6)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(.rect(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .contextMenu { VideoMenu(video: video) }
    }
}

/// Any feed item in its grid form.
struct FeedItemCard: View {
    let item: FeedItem
    var body: some View {
        switch item {
        case .video(let v): VideoCard(video: v)
        case .channel(let c): ChannelCard(channel: c)
        case .playlist(let p): PlaylistCard(playlist: p)
        }
    }
}

/// A titled horizontal shelf that pages by card.
struct Shelf<Item: Identifiable, Card: View>: View {
    let title: String
    var subtitle: String?
    let items: [Item]
    var minCardWidth: CGFloat = 300
    @ViewBuilder var card: (Item) -> Card

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title, subtitle: subtitle).padding(.horizontal, 28)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 22) {
                    ForEach(items) { item in
                        card(item)
                            .containerRelativeFrame(.horizontal) { length, _ in
                                let columns = max(2, floor((length - 56) / minCardWidth))
                                return (length - 56 - (columns - 1) * 22) / columns
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 28)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }
}

/// Renders one parsed feed section: Shorts as a tall shelf, titled
/// sections as shelves, untitled ones as a grid.
struct FeedSectionView: View {
    let section: FeedSection
    var asGrid = false

    @Environment(AppModel.self) private var app

    var body: some View {
        let items = section.items.filter { item in
            guard let v = item.asVideo else { return true }
            return !app.library.isHidden(v.id) && !(app.settings.hideShorts && v.isShort)
        }
        if items.isEmpty {
            EmptyView()
        } else if section.isShorts {
            Shelf(title: section.title ?? "Shorts", items: items, minCardWidth: 190) { item in
                if let v = item.asVideo { ShortCard(video: v) }
            }
        } else if let title = section.title, !asGrid {
            Shelf(title: title, items: items) { item in FeedItemCard(item: item) }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                if let title = section.title { SectionHeader(title) }
                LazyVGrid(columns: VideoGrid.columns, spacing: 34) {
                    ForEach(items) { item in FeedItemCard(item: item) }
                }
            }
            .padding(.horizontal, 28)
        }
    }
}
