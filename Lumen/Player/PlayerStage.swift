import SwiftUI
import UIKit

extension SponsorCategory {
    var color: Color {
        switch self {
        case .sponsor: return Color(red: 0.0, green: 0.83, blue: 0.0)
        case .selfpromo: return Color(red: 1.0, green: 1.0, blue: 0.0)
        case .interaction: return Color(red: 0.8, green: 0.0, blue: 1.0)
        case .intro: return Color(red: 0.0, green: 1.0, blue: 1.0)
        case .outro: return Color(red: 0.01, green: 0.02, blue: 0.93)
        case .preview: return Color(red: 0.0, green: 0.56, blue: 0.84)
        case .filler: return Color(red: 0.45, green: 0.0, blue: 1.0)
        case .musicOfftopic: return Color(red: 1.0, green: 0.6, blue: 0.0)
        }
    }
}

/// The video itself plus everything drawn over it.
struct PlayerStage: View {
    var fullscreen: Bool
    var onSwipeDown: ((CGFloat, Bool) -> Void)?

    @Environment(AppModel.self) private var app
    @State private var flash: SeekFlash?

    struct SeekFlash: Equatable {
        var forward: Bool
        var id = UUID()
    }

    var body: some View {
        let player = app.player
        ZStack {
            // The ID sits on the backdrop only, so the controls keep their own IDs.
            Color.black
                .accessibilityElement()
                .accessibilityIdentifier("player-stage")
            if player.usesEmbed {
                EmbedSurface(player: player.embed)
            } else {
                VideoSurface(surface: player.surface)
            }

            if !player.usesEmbed {
                PlayerGestures(
                    onTap: { player.toggleControls() },
                    onDoubleTap: { x in
                        let forward = x > 0.5
                        player.skip(by: forward ? app.settings.skipInterval : -app.settings.skipInterval)
                        withAnimation(.spring(response: 0.3)) { flash = SeekFlash(forward: forward) }
                    },
                    onLongPress: { pressing in player.setBoost(pressing) },
                    onPinch: { scale in
                        withAnimation(.easeInOut) { player.fillsScreen = scale > 1 }
                    },
                    onVerticalPan: { dy, ended in onSwipeDown?(dy, ended) }
                )
            }

            if player.isBuffering && !player.isPlaying && player.error == nil {
                ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
            }

            if let caption = player.currentCaption {
                CaptionView(text: caption, scale: app.settings.captionSize * (fullscreen ? 1.25 : 1))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, player.showsControls ? (fullscreen ? 120 : 86) : 22)
                    .animation(.easeInOut(duration: 0.25), value: player.showsControls)
                    .allowsHitTesting(false)
            }

            if let flash {
                SeekFlashView(forward: flash.forward, seconds: Int(app.settings.skipInterval))
                    .frame(maxWidth: .infinity, alignment: flash.forward ? .trailing : .leading)
                    .padding(.horizontal, fullscreen ? 120 : 60)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                    .id(flash.id)
                    .allowsHitTesting(false)
                    .task(id: flash.id) {
                        try? await Task.sleep(for: .milliseconds(650))
                        withAnimation(.easeOut) { self.flash = nil }
                    }
            }

            if player.usesEmbed {
                EmbedChrome(fullscreen: fullscreen)
            } else if player.showsControls || player.error != nil {
                PlayerControls(fullscreen: fullscreen)
                    .transition(.opacity)
            }

            if player.boostedRate {
                Label("\(String(format: "%g", max(2, player.rate)))× speed", systemImage: "forward.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.clear.tint(.black.opacity(0.3)), in: .capsule)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 18)
                    .allowsHitTesting(false)
            }

            SegmentPrompts(fullscreen: fullscreen)

            if let error = player.error {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
                    Text(error).font(.callout).multilineTextAlignment(.center).foregroundStyle(.white).frame(maxWidth: 460)
                    Button("Try again") { player.retry() }.buttonStyle(.glassProminent)
                }
                .padding(24)
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
                .environment(\.colorScheme, .dark)
            }
        }
        .clipShape(.rect(cornerRadius: fullscreen ? 0 : 26, style: .continuous))
    }
}

/// Minimal glass chrome over YouTube's embedded player.
private struct EmbedChrome: View {
    var fullscreen: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        HStack(alignment: .top) {
            GlassCircleButton(systemImage: fullscreen ? "arrow.down.right.and.arrow.up.left" : "chevron.down",
                              size: 40, glass: .clear, label: fullscreen ? "Exit full screen" : "Minimize") {
                if fullscreen {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { player.isFullscreen = false }
                } else {
                    player.minimize()
                }
            }
            Spacer()
            Label(player.video?.isLive == true ? "Live · YouTube player" : "YouTube player", systemImage: "play.rectangle.on.rectangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.clear.tint(.black.opacity(0.3)), in: .capsule)
                .allowsHitTesting(false)
        }
        .padding(fullscreen ? 24 : 12)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .environment(\.colorScheme, .dark)
    }
}

private struct SeekFlashView: View {
    var forward: Bool
    var seconds: Int

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: forward ? "goforward" : "gobackward").font(.system(size: 30, weight: .semibold))
            Text("\(seconds) seconds").font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white)
        .frame(width: 120, height: 120)
        .glassEffect(.clear.tint(.black.opacity(0.25)), in: .circle)
    }
}

struct CaptionView: View {
    var text: String
    var scale: Double

    var body: some View {
        Text(text)
            .font(.system(size: 20 * scale, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.black.opacity(0.62), in: .rect(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 40)
    }
}

/// "Skipped sponsor · Undo" and "Skip intro" prompts.
private struct SegmentPrompts: View {
    var fullscreen: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        VStack(alignment: .trailing, spacing: 10) {
            if let notice = player.skipNotice {
                HStack(spacing: 10) {
                    Circle().fill(notice.segment.category.color).frame(width: 10, height: 10)
                    Text("Skipped \(notice.segment.category.title.lowercased())")
                        .font(.subheadline.weight(.semibold))
                    Button("Undo") { player.undoSkip() }
                        .font(.subheadline.weight(.bold))
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassEffect(.regular.tint(.black.opacity(0.2)).interactive(), in: .capsule)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let segment = player.pendingSegment {
                Button { player.skipPending() } label: {
                    HStack(spacing: 8) {
                        Text("Skip \(segment.category.title.lowercased())")
                        Image(systemName: "forward.end.fill")
                    }
                    .font(.subheadline.weight(.bold))
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, fullscreen ? 32 : 18)
        .padding(.bottom, player.showsControls ? (fullscreen ? 130 : 96) : 24)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.showsControls)
        .environment(\.colorScheme, .dark)
    }
}

/// Taps, double taps, hold-to-speed-up, pinch-to-fill and swipe-down,
/// done in UIKit so they never fight each other.
struct PlayerGestures: UIViewRepresentable {
    var onTap: () -> Void
    var onDoubleTap: (CGFloat) -> Void
    var onLongPress: (Bool) -> Void
    var onPinch: (CGFloat) -> Void
    var onVerticalPan: (CGFloat, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let c = context.coordinator
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        single.require(toFail: double)
        let long = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.longPress(_:)))
        long.minimumPressDuration = 0.45
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.delegate = c
        for g in [double, single, long, pinch, pan] as [UIGestureRecognizer] { view.addGestureRecognizer(g) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerGestures?

        @objc func tap(_ g: UITapGestureRecognizer) { parent?.onTap() }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let view = g.view, view.bounds.width > 0 else { return }
            parent?.onDoubleTap(g.location(in: view).x / view.bounds.width)
        }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began: parent?.onLongPress(true)
            case .ended, .cancelled, .failed: parent?.onLongPress(false)
            default: break
            }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            if g.state == .ended { parent?.onPinch(g.scale) }
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let dy = g.translation(in: g.view).y
            switch g.state {
            case .changed: parent?.onVerticalPan(dy, false)
            case .ended, .cancelled: parent?.onVerticalPan(dy, true)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return v.y > 0 && abs(v.y) > abs(v.x) * 1.4
        }
    }
}
