import SwiftUI

/// A slowly drifting mesh of the current video's colors. Liquid Glass
/// refracts whatever is behind it, so a colorful backdrop is what makes
/// the glass come alive.
struct AmbientBackground: View {
    var tint: Color
    var enabled: Bool = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !enabled)) { timeline in
            MeshGradient(width: 3, height: 3, points: points(at: timeline.date), colors: colors)
                .background(base)
        }
        .animation(.easeInOut(duration: 1.2), value: tint)
        .ignoresSafeArea()
    }

    private var base: Color {
        scheme == .dark ? Color(red: 0.035, green: 0.035, blue: 0.05) : Color(red: 0.96, green: 0.96, blue: 0.975)
    }

    private var colors: [Color] {
        let strength = scheme == .dark ? 0.55 : 0.32
        let violet = tint.mix(with: .purple, by: 0.35)
        let blue = tint.mix(with: .blue, by: 0.4)
        return [
            tint.opacity(strength), base, violet.opacity(strength * 0.8),
            base, tint.opacity(strength * 0.45), base,
            blue.opacity(strength * 0.7), base, tint.opacity(strength * 0.6),
        ]
    }

    private func points(at date: Date) -> [SIMD2<Float>] {
        let t = date.timeIntervalSinceReferenceDate
        func wave(_ speed: Double, _ amount: Double, cosine: Bool = false) -> Float {
            Float(amount * (cosine ? cos(t * speed) : sin(t * speed)))
        }
        return [
            SIMD2(0, 0), SIMD2(0.5 + wave(0.21, 0.08), 0), SIMD2(1, 0),
            SIMD2(0, 0.5 + wave(0.17, 0.1, cosine: true)),
            SIMD2(0.5 + wave(0.13, 0.12), 0.5 + wave(0.19, 0.1, cosine: true)),
            SIMD2(1, 0.5 + wave(0.15, 0.1)),
            SIMD2(0, 1), SIMD2(0.5 + wave(0.23, 0.08, cosine: true), 1), SIMD2(1, 1),
        ]
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.weight(.bold))
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        trailing = EmptyView()
    }
}

/// A capsule filter chip that turns prominent when selected.
struct GlassChip: View {
    let title: String
    var systemImage: String?
    var isOn: Bool
    let action: () -> Void

    var body: some View {
        if isOn {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 4)
        }
    }
}

/// A round glass button for player controls and toolbars.
struct GlassCircleButton: View {
    let systemImage: String
    var size: CGFloat = 44
    var glass: Glass = .regular
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .glassEffect(glass.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

struct EmptyStateView: View {
    let title: String
    let systemImage: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 96, height: 96)
                .glassEffect(.regular, in: .circle)
            Text(title).font(.title3.weight(.semibold))
            if let message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.callout).lineLimit(3)
            Spacer(minLength: 0)
            if let retry {
                Button("Try again", action: retry).buttonStyle(.glass)
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

struct LoadingGrid: View {
    var count = 8
    var body: some View {
        LazyVGrid(columns: VideoGrid.columns, spacing: 24) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.quaternary.opacity(0.5))
                        .aspectRatio(16 / 9, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)).frame(height: 14)
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.4)).frame(width: 140, height: 12)
                }
            }
        }
        .redacted(reason: .placeholder)
    }
}

struct Avatar: View {
    let url: URL?
    var size: CGFloat = 36
    var name: String = ""

    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            if url == nil, let initial = name.first {
                Text(String(initial)).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.secondary)
            }
            RemoteImage(url: url, maxPixel: size * 3).clipShape(.circle)
        }
        .frame(width: size, height: size)
    }
}

extension View {
    /// Card-like glass panel used across Lumen.
    func glassPanel(cornerRadius: CGFloat = 26) -> some View {
        padding(18).glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
    }
}
