import AVFoundation
import AVKit
import MediaPlayer
import Observation
import SwiftUI
import UIKit

struct SkipNotice: Identifiable, Equatable {
    var segment: SponsorSegment
    var id: String { segment.id }
}

@MainActor @Observable
final class PlayerModel {
    enum Presentation { case hidden, mini, full }

    var presentation: Presentation = .hidden
    var isFullscreen = false
    var showsControls = true
    var fillsScreen = false {
        didSet { surface.playerLayer.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect }
    }

    private(set) var video: Video?
    private(set) var details: VideoDetails?
    private(set) var data: PlayerData?
    private(set) var votes: VoteCounts?
    private(set) var queue: [Video] = []

    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var buffered: Double = 0
    private(set) var rate: Double = 1
    private(set) var boostedRate = false
    private(set) var error: String?

    private(set) var segments: [SponsorSegment] = []
    private(set) var pendingSegment: SponsorSegment?
    var skipNotice: SkipNotice?

    private(set) var captionTracks: [CaptionTrack] = []
    private(set) var captionID: String?
    private(set) var captionTranslated = false
    private(set) var currentCaption: String?
    private var cues: [CaptionCue] = []

    private(set) var qualities: [Int] = []
    private(set) var selectedQuality = 0
    private(set) var resolution: CGSize = .zero
    private(set) var audioTracks: [AudioTrack] = []
    private(set) var audioTrackID: String?

    private(set) var isPiPActive = false
    private(set) var isPiPPossible = false
    var ambient: Color = AccentChoice.raspberry.color

    let player = AVPlayer()
    let surface = PlayerSurfaceView()
    /// YouTube's own embed, for live streams and as a fallback.
    let embed = EmbedPlayer()
    private(set) var usesEmbed = false

    private let settings: AppSettings
    private let library: LibraryStore
    private var bridge: HLSBridge?
    private var timeObserver: Any?
    private var itemObservations: [NSKeyValueObservation] = []
    private var playerObservations: [NSKeyValueObservation] = []
    private var loadTask: Task<Void, Never>?
    private var pendingSeek: Double?
    private var skipped: Set<String> = []
    private var lastHistorySave = Date.distantPast
    private var lastNowPlaying = Date.distantPast
    private var artwork: MPMediaItemArtwork?
    private var pip: AVPictureInPictureController?
    private let pipDelegate = PiPDelegate()
    private var wasPlayingOnResign = false
    private var hideControlsTask: Task<Void, Never>?

    init(settings: AppSettings, library: LibraryStore) {
        self.settings = settings
        self.library = library
        rate = settings.speed
        player.allowsExternalPlayback = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        player.defaultRate = Float(settings.speed)
        surface.playerLayer.player = player
        configureAudioSession()
        observePlayer()
        setUpRemoteCommands()
        setUpPictureInPicture()
        observeLifecycle()
    }

    var hasVideo: Bool { video != nil }

    var upNext: [Video] {
        let related = (details?.related ?? []).compactMap(\.asVideo).filter { !$0.isShort && $0.id != video?.id }
        return queue + related.filter { r in !queue.contains { $0.id == r.id } }
    }

    var currentChapter: Chapter? {
        details?.chapters.last { $0.start <= currentTime + 0.5 }
    }

    var currentQualityLabel: String {
        guard resolution.height > 0 else { return selectedQuality == 0 ? "Auto" : "\(selectedQuality)p" }
        let h = Int(min(resolution.width, resolution.height).rounded())
        let label = h >= 2160 ? "4K" : h >= 1440 ? "1440p" : "\(h)p"
        return selectedQuality == 0 ? "Auto · \(label)" : label
    }

    // MARK: Loading

    func play(_ video: Video, presentation: Presentation? = .full) {
        if self.video?.id == video.id {
            if let presentation { self.presentation = presentation }
            if !isPlaying { player.play() }
            return
        }
        saveHistory()
        loadTask?.cancel()
        self.video = video
        details = nil
        data = nil
        votes = nil
        error = nil
        segments = []
        skipped = []
        pendingSegment = nil
        skipNotice = nil
        captionTracks = []
        captionID = nil
        cues = []
        currentCaption = nil
        qualities = []
        audioTracks = []
        audioTrackID = nil
        selectedQuality = 0
        resolution = .zero
        artwork = nil
        currentTime = 0
        buffered = 0
        duration = Double(video.lengthSeconds ?? 0)
        isBuffering = true
        player.replaceCurrentItem(with: nil)
        bridge = nil
        if usesEmbed {
            embed.stop()
            usesEmbed = false
        }
        queue.removeAll { $0.id == video.id }
        if let presentation {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { self.presentation = presentation }
        }
        tint(from: video.largeThumbnailURL)
        loadTask = Task { [weak self] in await self?.load(video) }
    }

    func enqueue(_ video: Video) {
        guard self.video != nil else { play(video); return }
        queue.removeAll { $0.id == video.id }
        queue.insert(video, at: 0)
    }

    private func load(_ video: Video) async {
        let id = video.id
        let detailsTask = Task { try? await InnerTube.shared.details(id) }
        let wantsSegments = settings.sponsorBlock
        let segmentsTask = Task { () -> [SponsorSegment] in
            guard wantsSegments else { return [] }
            return await SponsorBlock.segments(for: id)
        }
        let wantsVotes = settings.dislikes
        let votesTask = Task { () -> VoteCounts? in
            guard wantsVotes else { return nil }
            return await Dislikes.votes(for: id)
        }

        do {
            let data = try await InnerTube.shared.player(id)
            guard !Task.isCancelled, self.video?.id == id else { return }
            self.data = data
            if data.duration > 0 { duration = data.duration }
            var info = Video(id: id, title: data.title, channelName: data.channelName, channelID: data.channelID)
            info.isLive = data.isLive
            self.video = self.video?.merged(with: info)
            if self.video?.title.isEmpty ?? true { self.video?.title = data.title }
            captionTracks = data.captions
            audioTracks = data.audioTracks
            audioTrackID = audioTracks.first(where: \.isDefault)?.id
            qualities = StreamPlan.qualities(data.formats, allowAV1: settings.allowAV1)
            let resume = settings.resume && !data.isLive ? library.resumePosition(for: id) : nil
            if data.isLive && data.hlsURL == nil {
                startEmbed(id)
            } else {
                try start(data, at: resume, autoplay: true)
                if settings.captions { chooseDefaultCaptions() }
                library.adsBlockedTotal += 1
            }
        } catch {
            guard !Task.isCancelled, self.video?.id == id else { return }
            // YouTube wouldn't give Lumen a stream; its own player usually still works.
            startEmbed(id)
        }

        if let details = await detailsTask.value, self.video?.id == id {
            self.details = details
            if let current = self.video { self.video = current.merged(with: details.video) }
            library.adsBlockedTotal += details.adsBlocked
        }
        let found = await segmentsTask.value
        if self.video?.id == id { segments = found }
        let counts = await votesTask.value
        if self.video?.id == id { votes = counts }
        updateNowPlaying(force: true)
    }

    private func start(_ data: PlayerData, at position: Double?, autoplay: Bool) throws {
        let item: AVPlayerItem
        if data.isLive, let hls = data.hlsURL {
            bridge = nil
            item = AVPlayerItem(url: hls)
        } else {
            let cap = selectedQuality != 0 ? selectedQuality : (settings.quality != 0 ? settings.quality : nil)
            var variants = StreamPlan.video(data.formats, allowAV1: settings.allowAV1, maxHeight: cap, exact: selectedQuality != 0)
            // AVPlayer starts on the first variant: start at 1080p or below.
            if let start = variants.firstIndex(where: { ($0.height ?? 0) <= 1080 }), start > 0 {
                variants.insert(variants.remove(at: start), at: 0)
            }
            if !variants.isEmpty, let audio = StreamPlan.audio(data.formats, trackID: audioTrackID) {
                let bridge = HLSBridge(video: variants, audio: audio)
                self.bridge = bridge
                item = AVPlayerItem(asset: bridge.makeAsset())
            } else if let hls = data.hlsURL {
                bridge = nil
                item = AVPlayerItem(url: hls)
            } else if let progressive = data.progressive.max(by: { ($0.height ?? 0) < ($1.height ?? 0) }) {
                bridge = nil
                item = AVPlayerItem(url: progressive.url)
            } else {
                throw LumenError.unplayable("YouTube sent no stream Lumen can play.")
            }
        }
        item.preferredForwardBufferDuration = 30
        item.audioTimePitchAlgorithm = .spectral
        pendingSeek = position
        observe(item)
        player.replaceCurrentItem(with: item)
        player.defaultRate = Float(rate)
        if autoplay { player.play() }
    }

    private func startEmbed(_ id: String) {
        player.replaceCurrentItem(with: nil)
        bridge = nil
        error = nil
        usesEmbed = true
        isBuffering = false
        isPlaying = true
        embed.load(id)
    }

    /// Rebuilds the stream (new quality or audio language) without losing your place.
    private func restart() {
        guard let data else { return }
        let position = currentTime
        let playing = isPlaying || isBuffering
        try? start(data, at: position, autoplay: playing)
    }

    func setQuality(_ height: Int) {
        selectedQuality = height
        restart()
    }

    func setAudioTrack(_ id: String) {
        audioTrackID = id
        restart()
    }

    func retry() {
        guard let video else { return }
        let v = video
        self.video = nil
        play(v, presentation: nil)
    }

    // MARK: Transport

    func togglePlay() {
        if usesEmbed {
            embed.command(isPlaying ? "pauseVideo" : "playVideo")
            isPlaying.toggle()
            return
        }
        if isPlaying {
            player.pause()
            saveHistory()
        } else {
            if duration > 0, currentTime >= duration - 0.5 { seek(to: 0) }
            player.play()
        }
        pokeControls()
    }

    func seek(to time: Double, precise: Bool = true) {
        let target = max(0, duration > 0 ? min(time, duration - 0.25) : time)
        currentTime = target
        let tolerance = precise ? CMTime.zero : CMTime(seconds: 1, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance)
        updateCaption()
        updateNowPlaying(force: true)
    }

    func skip(by seconds: Double) {
        seek(to: currentTime + seconds)
        pokeControls()
    }

    func setRate(_ value: Double) {
        rate = value
        settings.speed = value
        player.defaultRate = Float(value)
        if isPlaying { player.rate = Float(value) }
        updateNowPlaying(force: true)
    }

    /// Hold-to-speed-up, like a fast-forward button.
    func setBoost(_ on: Bool) {
        boostedRate = on
        if on {
            player.rate = Float(max(2, rate))
        } else if isPlaying {
            player.rate = Float(rate)
        }
    }

    func minimize() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
            isFullscreen = false
            presentation = .mini
        }
    }

    func expand() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { presentation = .full }
    }

    func close() {
        saveHistory()
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        bridge = nil
        if usesEmbed {
            embed.stop()
            usesEmbed = false
        }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
            presentation = .hidden
            isFullscreen = false
        }
        video = nil
        details = nil
        data = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func playNext() {
        if let next = queue.first {
            queue.removeFirst()
            play(next, presentation: nil)
        } else if let id = details?.nextVideoID {
            let known = upNext.first { $0.id == id }
            play(known ?? Video(id: id, title: ""), presentation: nil)
        } else if let first = upNext.first {
            play(first, presentation: nil)
        }
    }

    func removeFromQueue(_ id: String) { queue.removeAll { $0.id == id } }

    /// Shows the controls and hides them again after a few idle seconds.
    func pokeControls() {
        withAnimation(.easeOut(duration: 0.2)) { showsControls = true }
        hideControlsTask?.cancel()
        hideControlsTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard let self, !Task.isCancelled, self.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.35)) { self.showsControls = false }
        }
    }

    func toggleControls() {
        if showsControls {
            hideControlsTask?.cancel()
            withAnimation(.easeInOut(duration: 0.25)) { showsControls = false }
        } else {
            pokeControls()
        }
    }

    // MARK: SponsorBlock

    func skipPending() {
        guard let segment = pendingSegment else { return }
        skipped.insert(segment.id)
        pendingSegment = nil
        seek(to: segment.end)
        library.segmentsSkippedTotal += 1
    }

    func undoSkip() {
        guard let notice = skipNotice else { return }
        skipNotice = nil
        seek(to: notice.segment.start)
    }

    private func checkSegments() {
        guard settings.sponsorBlock, !segments.isEmpty else { pendingSegment = nil; return }
        guard let segment = segments.first(where: { currentTime >= $0.start && currentTime < $0.end - 0.4 }) else {
            if pendingSegment != nil { pendingSegment = nil }
            return
        }
        switch settings.action(for: segment.category) {
        case .skip:
            guard !skipped.contains(segment.id), isPlaying else { return }
            skipped.insert(segment.id)
            seek(to: segment.end)
            library.segmentsSkippedTotal += 1
            let notice = SkipNotice(segment: segment)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { skipNotice = notice }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.skipNotice == notice else { return }
                withAnimation(.easeOut) { self.skipNotice = nil }
            }
        case .ask:
            if !skipped.contains(segment.id), pendingSegment != segment {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { pendingSegment = segment }
            }
        case .off:
            pendingSegment = nil
        }
    }

    // MARK: Captions

    func selectCaptions(_ track: CaptionTrack?, translate: Bool = false) {
        captionID = track?.id
        captionTranslated = translate
        cues = []
        currentCaption = nil
        guard let track else {
            settings.captions = false
            return
        }
        settings.captions = true
        let language = translate ? settings.captionLanguage : nil
        let videoID = video?.id
        Task { [weak self] in
            let loaded = await Captions.load(track, translateTo: language)
            guard let self, self.video?.id == videoID, self.captionID == track.id else { return }
            self.cues = loaded
            self.updateCaption()
        }
    }

    private func chooseDefaultCaptions() {
        let lang = settings.captionLanguage
        let manual = captionTracks.filter { !$0.isAuto }
        if let match = manual.first(where: { $0.languageCode.hasPrefix(lang) })
            ?? captionTracks.first(where: { $0.languageCode.hasPrefix(lang) }) {
            selectCaptions(match)
        } else if let any = manual.first ?? captionTracks.first {
            selectCaptions(any, translate: true)
        }
    }

    private func updateCaption() {
        guard !cues.isEmpty else {
            if currentCaption != nil { currentCaption = nil }
            return
        }
        let t = currentTime
        // Binary search for the last cue starting at or before now.
        var low = 0, high = cues.count - 1, found = -1
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= t { found = mid; low = mid + 1 } else { high = mid - 1 }
        }
        let text = found >= 0 && cues[found].end >= t ? cues[found].text : nil
        if text != currentCaption { currentCaption = text }
    }

    // MARK: Observation

    private func observePlayer() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        playerObservations.append(player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in self?.statusChanged(status) }
        })
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, (note.object as? AVPlayerItem) === self.player.currentItem else { return }
                self.ended()
            }
        }
    }

    private func observe(_ item: AVPlayerItem) {
        itemObservations = [
            item.observe(\.status, options: [.new]) { [weak self] item, _ in
                let status = item.status
                let message = item.error?.localizedDescription
                Task { @MainActor in self?.itemStatusChanged(status, message: message) }
            },
            item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
                let size = item.presentationSize
                Task { @MainActor in self?.resolution = size }
            },
        ]
    }

    private func statusChanged(_ status: AVPlayer.TimeControlStatus) {
        guard !usesEmbed else { return }
        isPlaying = status == .playing
        isBuffering = status == .waitingToPlayAtSpecifiedRate
        if isPlaying { pokeControls() } else { withAnimation { showsControls = true } }
        updateNowPlaying(force: true)
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, message: String?) {
        switch status {
        case .readyToPlay:
            if let pendingSeek {
                self.pendingSeek = nil
                seek(to: pendingSeek)
            }
            if let item = player.currentItem, item.duration.isNumeric, item.duration.seconds > 0 {
                duration = item.duration.seconds
            }
        case .failed:
            isBuffering = false
            // Fall back to the single-file stream if the synthesized one fails.
            if bridge != nil, let data, let progressive = data.progressive.max(by: { ($0.height ?? 0) < ($1.height ?? 0) }) {
                bridge = nil
                let item = AVPlayerItem(url: progressive.url)
                pendingSeek = currentTime
                observe(item)
                player.replaceCurrentItem(with: item)
                player.play()
            } else {
                error = message ?? "Playback failed."
            }
        default:
            break
        }
    }

    private func tick(_ time: CMTime) {
        guard time.isNumeric else { return }
        currentTime = time.seconds
        if let range = player.currentItem?.loadedTimeRanges.last?.timeRangeValue {
            buffered = (range.start + range.duration).seconds
        }
        checkSegments()
        updateCaption()
        if Date().timeIntervalSince(lastHistorySave) > 10, isPlaying { saveHistory() }
        updateNowPlaying()
    }

    private func ended() {
        saveHistory(finished: true)
        if settings.autoplay, !(video?.isLive ?? false) {
            playNext()
        }
    }

    private func saveHistory(finished: Bool = false) {
        guard let video, duration > 0 else { return }
        lastHistorySave = Date()
        library.record(video, position: finished ? duration : currentTime, duration: duration)
    }

    private func tint(from url: URL) {
        Task { [weak self] in
            guard let color = await ImagePipeline.shared.averageColor(for: url) else { return }
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            // Keep it vivid enough to read as color behind the glass.
            let tuned = UIColor(hue: h, saturation: min(1, max(s, 0.45) * 1.15), brightness: max(b, 0.55), alpha: 1)
            self?.ambient = Color(uiColor: tuned)
            if let image = ImagePipeline.shared.cached(url) {
                self?.artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self?.updateNowPlaying(force: true)
            }
        }
    }

    // MARK: System integration

    private func configureAudioSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func updateNowPlaying(force: Bool = false) {
        guard let video else { return }
        guard force || Date().timeIntervalSince(lastNowPlaying) > 5 else { return }
        lastNowPlaying = Date()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: video.title,
            MPMediaItemPropertyArtist: video.channelName ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(player.rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: video.isLive,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.player.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.togglePlay() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(by: 10) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(by: -10) }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.playNext() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            MainActor.assumeIsolated { self?.seek(to: position) }
            return .success
        }
    }

    private func setUpPictureInPicture() {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: surface.playerLayer) else { return }
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pipDelegate.onChange = { [weak self] active in
            MainActor.assumeIsolated { self?.isPiPActive = active }
        }
        pipDelegate.onRestore = { [weak self] in
            MainActor.assumeIsolated {
                self?.surface.playerLayer.player = self?.player
                self?.expand()
            }
        }
        controller.delegate = pipDelegate
        playerObservations.append(controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let possible = c.isPictureInPicturePossible
            Task { @MainActor in self?.isPiPPossible = possible }
        })
        pip = controller
    }

    func togglePictureInPicture() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    private func observeLifecycle() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.wasPlayingOnResign = self.isPlaying
                self.saveHistory()
                self.library.saveNow()
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.backgroundPlayback, self.wasPlayingOnResign,
                      !self.isPiPActive, !self.pipDelegate.isStarting else { return }
                // Detaching the video lets the sound keep going in the background.
                self.surface.playerLayer.player = nil
                self.player.play()
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.surface.playerLayer.player = self.player
            }
        }
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            MainActor.assumeIsolated {
                if ended, AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume) { self?.player.play() }
            }
        }
    }
}

private final class PiPDelegate: NSObject, AVPictureInPictureControllerDelegate {
    var onChange: ((Bool) -> Void)?
    var onRestore: (() -> Void)?
    var isStarting = false

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isStarting = true
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        isStarting = false
        onChange?(true)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        isStarting = false
        onChange?(false)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onChange?(false)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        onRestore?()
        completionHandler(true)
    }
}

/// The one view that shows video. It moves between the mini and full
/// players so Picture in Picture keeps a single, stable layer.
final class PlayerSurfaceView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

struct VideoSurface: UIViewRepresentable {
    let surface: PlayerSurfaceView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if surface.superview == nil { attach(to: container) }
    }

    private func attach(to container: UIView) {
        surface.removeFromSuperview()
        surface.frame = container.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(surface)
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
