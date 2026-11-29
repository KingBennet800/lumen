import SwiftUI

/// Floats above the whole app: the full player, or the mini player you
/// can drag to any corner while you keep browsing.
struct PlayerOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        GeometryReader { geo in
            ZStack {
                switch app.player.presentation {
                case .full:
                    FullPlayer(size: geo.size)
                        .transition(.move(edge: .bottom))
                case .mini:
                    MiniPlayer(container: geo.size)
                        .transition(.scale(scale: 0.5, anchor: .bottomTrailing).combined(with: .opacity))
                case .hidden:
                    EmptyView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

struct FullPlayer: View {
    let size: CGSize
    @Environment(AppModel.self) private var app
    @State private var drag: CGFloat = 0
    @State private var panel = SidePanelTab.upNext

    var body: some View {
        let player = app.player
        let landscape = size.width > size.height * 1.05
        ZStack(alignment: .top) {
            PlayerBackdrop(video: player.video, tint: player.ambient, enabled: app.settings.ambient)

            if player.isFullscreen {
                PlayerStage(fullscreen: true, onSwipeDown: swipe)
                    .ignoresSafeArea()
            } else if landscape {
                HStack(alignment: .top, spacing: 22) {
                    VStack(spacing: 0) {
                        PlayerStage(fullscreen: false, onSwipeDown: swipe)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
                        ScrollView {
                            WatchInfo().padding(.top, 20).padding(.bottom, 40)
                        }
                        .scrollIndicators(.hidden)
                        .scrollEdgeEffectStyle(.soft, for: .top)
                    }
                    SidePanel(selection: $panel, scrolls: true)
                        .frame(width: min(440, size.width * 0.34))
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
            } else {
                VStack(spacing: 0) {
                    PlayerStage(fullscreen: false, onSwipeDown: swipe)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            WatchInfo()
                            SidePanel(selection: $panel, scrolls: false)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 20)
                    }
                    .scrollIndicators(.hidden)
                    .scrollEdgeEffectStyle(.soft, for: .top)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .offset(y: max(0, drag))
        .scaleEffect(1 - min(max(drag, 0), 400) / 4000, anchor: .top)
        .background(PlayerKeyboardShortcuts())
        .statusBarHidden(player.isFullscreen)
        .persistentSystemOverlays(player.isFullscreen ? .hidden : .automatic)
        .onAppear { player.pokeControls() }
    }

    private func swipe(_ dy: CGFloat, _ ended: Bool) {
        if ended {
            if dy > 140 {
                if app.player.isFullscreen {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { app.player.isFullscreen = false; drag = 0 }
                } else {
                    app.player.minimize()
                    drag = 0
                }
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { drag = 0 }
            }
        } else {
            drag = dy
        }
    }
}

/// The video's thumbnail, blurred and glowing behind the whole watch page.
struct PlayerBackdrop: View {
    var video: Video?
    var tint: Color
    var enabled: Bool

    var body: some View {
        ZStack {
            Color.black
            if enabled, let video {
                RemoteImage(url: video.largeThumbnailURL, maxPixel: 640)
                    .blur(radius: 90, opaque: true)
                    .saturation(1.5)
                    .opacity(0.75)
                    .scaleEffect(1.3)
                    .transition(.opacity)
                    .id(video.id)
            }
            LinearGradient(colors: [tint.opacity(enabled ? 0.25 : 0), .black.opacity(0.55), .black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.8), value: video?.id)
        .ignoresSafeArea()
    }
}

struct MiniPlayer: View {
    let container: CGSize
    @Environment(AppModel.self) private var app
    @AppStorage("miniCorner") private var corner = 3
    @State private var drag: CGSize = .zero

    var body: some View {
        let player = app.player
        let width = min(390, max(300, container.width * 0.32))
        let height = width * 9 / 16 + 16 + 64
        VStack(spacing: 0) {
            ZStack {
                if player.usesEmbed {
                    EmbedSurface(player: player.embed)
                } else {
                    VideoSurface(surface: player.surface)
                }
                if player.isBuffering && !player.isPlaying { ProgressView().tint(.white) }
                if let progress = progressFraction {
                    GeometryReader { geo in
                        Capsule().fill(Color.lumenAccent)
                            .frame(width: geo.size.width * progress, height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .padding([.horizontal, .top], 8)
            .contentShape(.rect)
            .onTapGesture { player.expand() }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.video?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(player.video?.channelName ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .contentShape(.rect)
                .onTapGesture { player.expand() }
                Spacer(minLength: 4)
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        GlassCircleButton(systemImage: player.isPlaying ? "pause.fill" : "play.fill", size: 40, label: player.isPlaying ? "Pause" : "Play") {
                            player.togglePlay()
                        }
                        GlassCircleButton(systemImage: "forward.end.fill", size: 40, label: "Next video") { player.playNext() }
                        GlassCircleButton(systemImage: "xmark", size: 34, label: "Close player") { player.close() }
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 64)
        }
        .frame(width: width)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .shadow(color: .black.opacity(0.3), radius: 26, y: 12)
        .position(point(for: corner, width: width, height: height))
        .offset(drag)
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { drag = $0.translation }
                .onEnded { value in
                    let start = point(for: corner, width: width, height: height)
                    let end = CGPoint(x: start.x + value.predictedEndTranslation.width, y: start.y + value.predictedEndTranslation.height)
                    let right = end.x > container.width / 2
                    let bottom = end.y > container.height / 2
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
                        corner = (bottom ? 2 : 0) + (right ? 1 : 0)
                        drag = .zero
                    }
                }
        )
        .accessibilityIdentifier("mini-player")
    }

    private var progressFraction: Double? {
        let p = app.player
        guard p.duration > 0 else { return nil }
        return min(max(p.currentTime / p.duration, 0), 1)
    }

    /// 0 top-left, 1 top-right, 2 bottom-left, 3 bottom-right.
    private func point(for corner: Int, width: CGFloat, height: CGFloat) -> CGPoint {
        let margin: CGFloat = 22
        let x = corner % 2 == 1 ? container.width - width / 2 - margin : width / 2 + margin
        let y = corner >= 2 ? container.height - height / 2 - margin : height / 2 + margin + 60
        return CGPoint(x: x, y: y)
    }
}

/// Hardware keyboard control while the player is open.
private struct PlayerKeyboardShortcuts: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let p = app.player
        ZStack {
            Button("Play or pause") { p.togglePlay() }.keyboardShortcut(.space, modifiers: [])
            Button("Play or pause") { p.togglePlay() }.keyboardShortcut("k", modifiers: [])
            Button("Back") { p.skip(by: -app.settings.skipInterval) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Forward") { p.skip(by: app.settings.skipInterval) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Back") { p.skip(by: -app.settings.skipInterval) }.keyboardShortcut("j", modifiers: [])
            Button("Forward") { p.skip(by: app.settings.skipInterval) }.keyboardShortcut("l", modifiers: [])
            Button("Full screen") {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { p.isFullscreen.toggle() }
            }.keyboardShortcut("f", modifiers: [])
            Button("Minimize") {
                if p.isFullscreen {
                    withAnimation { p.isFullscreen = false }
                } else {
                    p.minimize()
                }
            }.keyboardShortcut(.escape, modifiers: [])
            Button("Captions") {
                if p.captionID == nil, let first = p.captionTracks.first { p.selectCaptions(first) } else { p.selectCaptions(nil) }
            }.keyboardShortcut("c", modifiers: [])
            Button("Next video") { p.playNext() }.keyboardShortcut("n", modifiers: .shift)
            Button("Faster") { p.setRate(min(3, p.rate + 0.25)) }.keyboardShortcut(".", modifiers: .shift)
            Button("Slower") { p.setRate(max(0.25, p.rate - 0.25)) }.keyboardShortcut(",", modifiers: .shift)
            Button("Picture in Picture") { p.togglePictureInPicture() }.keyboardShortcut("p", modifiers: [])
        }
        .buttonStyle(.plain)
        .frame(width: 1, height: 1)
        .opacity(0.001)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }
}
