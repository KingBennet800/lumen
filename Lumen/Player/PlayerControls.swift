import SwiftUI

struct PlayerControls: View {
    var fullscreen: Bool
    @Environment(AppModel.self) private var app
    @Namespace private var glass

    var body: some View {
        let player = app.player
        ZStack {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .clear, location: 0.3),
                .init(color: .clear, location: 0.6),
                .init(color: .black.opacity(0.65), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if player.error == nil { transport }
                Spacer(minLength: 0)
                if player.error == nil { bottomBar }
            }
            .padding(.horizontal, fullscreen ? 30 : 16)
            .padding(.vertical, fullscreen ? 24 : 14)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        let player = app.player
        return HStack(spacing: 12) {
            GlassCircleButton(systemImage: fullscreen ? "arrow.down.right.and.arrow.up.left" : "chevron.down",
                              size: 44, glass: .clear, label: fullscreen ? "Exit full screen" : "Minimize") {
                if fullscreen {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { player.isFullscreen = false }
                } else {
                    player.minimize()
                }
            }
            .accessibilityIdentifier("minimize-button")
            if fullscreen, let video = player.video {
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title).font(.headline).lineLimit(1)
                    if let channel = video.channelName { Text(channel).font(.caption).opacity(0.75) }
                }
                .shadow(radius: 4)
            }
            Spacer(minLength: 0)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    CaptionsMenu()
                    PlaybackMenu()
                    AirPlayButton()
                        .frame(width: 44, height: 44)
                        .glassEffect(.clear.interactive(), in: .circle)
                    if player.isPiPPossible {
                        GlassCircleButton(systemImage: "pip.enter", size: 44, glass: .clear, label: "Picture in Picture") {
                            player.togglePictureInPicture()
                        }
                    }
                }
            }
        }
    }

    private var transport: some View {
        let player = app.player
        let interval = Int(app.settings.skipInterval)
        return GlassEffectContainer(spacing: 36) {
            HStack(spacing: fullscreen ? 56 : 36) {
                GlassCircleButton(systemImage: "gobackward.\(interval)", size: fullscreen ? 66 : 56, glass: .clear, label: "Back \(interval) seconds") {
                    player.skip(by: -app.settings.skipInterval)
                }
                .glassEffectID("back", in: glass)
                GlassCircleButton(systemImage: player.isPlaying ? "pause.fill" : "play.fill", size: fullscreen ? 92 : 78,
                                  glass: .clear.tint(.white.opacity(0.08)), label: player.isPlaying ? "Pause" : "Play") {
                    player.togglePlay()
                }
                .glassEffectID("play", in: glass)
                .accessibilityIdentifier("play-pause")
                GlassCircleButton(systemImage: "goforward.\(interval)", size: fullscreen ? 66 : 56, glass: .clear, label: "Forward \(interval) seconds") {
                    player.skip(by: app.settings.skipInterval)
                }
                .glassEffectID("forward", in: glass)
            }
        }
    }

    private var bottomBar: some View {
        let player = app.player
        return VStack(alignment: .leading, spacing: 6) {
            if let chapter = player.currentChapter {
                Text(chapter.title).font(.subheadline.weight(.semibold)).lineLimit(1).shadow(radius: 4)
            }
            if player.video?.isLive == true && player.duration == 0 {
                HStack {
                    Label("LIVE", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.heavy))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.red, in: .capsule)
                    Spacer()
                    fullscreenButton
                }
            } else {
                Scrubber()
                HStack(spacing: 12) {
                    Text("\(Format.clock(player.currentTime)) / \(Format.clock(player.duration))")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                    if player.rate != 1 {
                        Text("\(String(format: "%g", player.rate))×").font(.footnote.weight(.bold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .glassEffect(.clear, in: .capsule)
                    }
                    Spacer()
                    Text(player.currentQualityLabel).font(.caption.weight(.semibold)).opacity(0.8)
                    if !player.upNext.isEmpty {
                        GlassCircleButton(systemImage: "forward.end.fill", size: 38, glass: .clear, label: "Next video") {
                            player.playNext()
                        }
                    }
                    fullscreenButton
                }
            }
        }
    }

    private var fullscreenButton: some View {
        let player = app.player
        return GlassCircleButton(systemImage: player.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                 size: 38, glass: .clear, label: player.isFullscreen ? "Exit full screen" : "Full screen") {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { player.isFullscreen.toggle() }
        }
    }
}

private struct CaptionsMenu: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        Menu {
            Button { player.selectCaptions(nil) } label: {
                if player.captionID == nil { Label("Off", systemImage: "checkmark") } else { Text("Off") }
            }
            if !player.captionTracks.isEmpty {
                Section("Languages") {
                    ForEach(player.captionTracks) { track in
                        Button { player.selectCaptions(track) } label: {
                            if player.captionID == track.id && !player.captionTranslated {
                                Label(track.name, systemImage: "checkmark")
                            } else {
                                Text(track.name)
                            }
                        }
                    }
                }
                if let source = player.captionTracks.first(where: { !$0.isAuto }) ?? player.captionTracks.first {
                    Button { player.selectCaptions(source, translate: true) } label: {
                        let name = Locale.current.localizedString(forLanguageCode: app.settings.captionLanguage) ?? app.settings.captionLanguage
                        if player.captionTranslated { Label("Translated to \(name)", systemImage: "checkmark") } else { Label("Translate to \(name)", systemImage: "translate") }
                    }
                }
            } else {
                Text("No captions for this video")
            }
        } label: {
            Image(systemName: player.captionID == nil ? "captions.bubble" : "captions.bubble.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .glassEffect(.clear.interactive(), in: .circle)
        .accessibilityLabel("Captions")
    }
}

private struct PlaybackMenu: View {
    @Environment(AppModel.self) private var app
    private let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    var body: some View {
        let player = app.player
        Menu {
            Picker(selection: Binding(get: { player.selectedQuality }, set: { player.setQuality($0) })) {
                Text("Auto").tag(0)
                ForEach(player.qualities, id: \.self) { h in
                    Text(h >= 2160 ? "4K (\(h)p)" : h >= 1440 ? "\(h)p HD" : "\(h)p").tag(h)
                }
            } label: {
                Label("Quality", systemImage: "sparkles.tv")
                Text(player.currentQualityLabel)
            }
            .pickerStyle(.menu)

            Picker(selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach(speeds, id: \.self) { s in Text(s == 1 ? "Normal" : "\(String(format: "%g", s))×").tag(s) }
            } label: {
                Label("Speed", systemImage: "gauge.with.dots.needle.67percent")
                Text(player.rate == 1 ? "Normal" : "\(String(format: "%g", player.rate))×")
            }
            .pickerStyle(.menu)

            if player.audioTracks.count > 1 {
                Picker(selection: Binding(get: { player.audioTrackID ?? "" }, set: { player.setAudioTrack($0) })) {
                    ForEach(player.audioTracks) { t in Text(t.name).tag(t.id) }
                } label: {
                    Label("Audio track", systemImage: "waveform")
                }
                .pickerStyle(.menu)
            }

            Toggle(isOn: Binding(get: { player.fillsScreen }, set: { player.fillsScreen = $0 })) {
                Label("Zoom to fill", systemImage: "rectangle.expand.vertical")
            }
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .glassEffect(.clear.interactive(), in: .circle)
        .accessibilityLabel("Playback settings")
    }
}

/// Seek bar with buffered range, chapters and SponsorBlock segments.
struct Scrubber: View {
    @Environment(AppModel.self) private var app
    @State private var dragTime: Double?

    var body: some View {
        let player = app.player
        let duration = max(player.duration, 1)
        let shown = dragTime ?? player.currentTime
        let dragging = dragTime != nil
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = CGFloat(min(max(shown / duration, 0), 1)) * width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.white.opacity(0.32))
                    .frame(width: CGFloat(min(player.buffered / duration, 1)) * width)
                ForEach(player.segments) { s in
                    Rectangle()
                        .fill(s.category.color.opacity(0.9))
                        .frame(width: max(2, CGFloat((s.end - s.start) / duration) * width))
                        .offset(x: CGFloat(s.start / duration) * width)
                }
                Capsule().fill(Color.lumenAccent).frame(width: x)
                ForEach((player.details?.chapters ?? []).dropFirst()) { c in
                    Rectangle().fill(.black.opacity(0.55)).frame(width: 2).offset(x: CGFloat(c.start / duration) * width - 1)
                }
            }
            .frame(height: dragging ? 10 : 5)
            .clipShape(.capsule)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(.white)
                    .frame(width: dragging ? 22 : 13, height: dragging ? 22 : 13)
                    .shadow(color: .black.opacity(0.35), radius: 4)
                    .offset(x: x - (dragging ? 11 : 6.5))
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let dragTime {
                    let chapter = player.details?.chapters.last { $0.start <= dragTime }
                    VStack(spacing: 2) {
                        if let chapter { Text(chapter.title).font(.caption.weight(.semibold)).lineLimit(1) }
                        Text(Format.clock(dragTime)).font(.headline.monospacedDigit())
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .fixedSize()
                    .position(x: min(max(x, 80), width - 80), y: -30)
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        withAnimation(.easeOut(duration: 0.12)) { dragTime = Double(fraction) * duration }
                        player.pokeControls()
                    }
                    .onEnded { _ in
                        if let dragTime { player.seek(to: dragTime) }
                        withAnimation(.easeOut(duration: 0.2)) { dragTime = nil }
                    }
            )
        }
        .frame(height: 28)
        .sensoryFeedback(.selection, trigger: player.currentChapter?.start)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Format.clock(shown)) of \(Format.clock(duration))")
        .accessibilityAdjustableAction { direction in
            player.skip(by: direction == .increment ? 10 : -10)
        }
    }
}
