import AVFoundation
import XCTest
@testable import Lumen

/// Offline checks of Lumen's own logic.
final class LogicTests: XCTestCase {
    func testSearchFilterParams() {
        var f = SearchFilters()
        XCTAssertNil(f.params)
        f.kind = .channel
        XCTAssertEqual(f.params, "EgIQAg==")
        f = SearchFilters()
        f.sort = .views
        f.kind = .video
        XCTAssertEqual(f.params, "CAMSAhAB")
        f = SearchFilters()
        f.live = true
        XCTAssertEqual(f.params, "EgJAAQ==")
    }

    func testClockFormatting() {
        XCTAssertEqual(Format.seconds(fromClock: "1:02:03"), 3723)
        XCTAssertEqual(Format.seconds(fromClock: "4:04"), 244)
        XCTAssertEqual(Format.clock(3723), "1:02:03")
        XCTAssertEqual(Format.clock(65), "1:05")
        XCTAssertEqual(Format.seconds(fromISODuration: "PT1H2M3S"), 3723)
        XCTAssertEqual(Format.seconds(fromISODuration: "PT45S"), 45)
        XCTAssertEqual(Format.count(fromAbbreviated: "1.2K"), 1200)
    }

    func testSIDXParsing() throws {
        // A version-0 sidx box with two references.
        var bytes: [UInt8] = []
        func u32(_ v: UInt32) { bytes += withUnsafeBytes(of: v.bigEndian, Array.init) }
        func u16(_ v: UInt16) { bytes += withUnsafeBytes(of: v.bigEndian, Array.init) }
        u32(56); bytes += Array("sidx".utf8)
        bytes += [0, 0, 0, 0]   // version, flags
        u32(1)                  // reference ID
        u32(1000)               // timescale
        u32(0); u32(0)          // earliest time, first offset
        u16(0); u16(2)          // reserved, count
        u32(5000); u32(5000); u32(0x9000_0000)
        u32(6000); u32(4500); u32(0x9000_0000)
        XCTAssertEqual(bytes.count, 56)
        let segments = try SIDX.parse(Data(bytes), boxStart: 700)
        XCTAssertEqual(segments, [
            MediaSegment(offset: 756, length: 5000, duration: 5),
            MediaSegment(offset: 5756, length: 6000, duration: 4.5),
        ])
        let playlist = HLSPlaylist.media(url: URL(string: "https://example.com/v")!, initRange: 0...699, segments: segments)
        XCTAssertTrue(playlist.contains("#EXT-X-MAP:URI=\"https://example.com/v\",BYTERANGE=\"700@0\""))
        XCTAssertTrue(playlist.contains("#EXT-X-BYTERANGE:6000@5756"))
        XCTAssertTrue(playlist.hasSuffix("#EXT-X-ENDLIST\n"))
    }

    func testCaptionParsing() {
        let vtt = """
        WEBVTT
        Kind: captions

        00:00:01.000 --> 00:00:03.000 align:start position:0%
        hello <c>world</c>

        00:00:03.000 --> 00:00:05.500
        hello world
        how are you
        """
        let cues = Captions.parse(vtt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].text, "hello world")
        XCTAssertEqual(cues[1].text, "how are you")
        XCTAssertEqual(cues[1].end, 5.5)
    }

    func testDescriptionChapters() {
        let chapters = Parser.chapters(fromDescription: "Intro text\n0:00 Start\n1:30 - Middle part\n12:05 The end")
        XCTAssertEqual(chapters.map(\.start), [0, 90, 725])
        XCTAssertEqual(chapters[1].title, "Middle part")
    }

    func testVideoIDFromLinks() {
        XCTAssertEqual(AppModel.videoID(in: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10"), "dQw4w9WgXcQ")
        XCTAssertEqual(AppModel.videoID(in: "https://youtu.be/dQw4w9WgXcQ"), "dQw4w9WgXcQ")
        XCTAssertEqual(AppModel.videoID(in: "https://youtube.com/shorts/oImytUi5y-w"), "oImytUi5y-w")
        XCTAssertNil(AppModel.videoID(in: "lofi hip hop"))
    }
}

/// Live checks against YouTube. They tell us when YouTube changes shape.
final class LiveTests: XCTestCase {
    let video = "dQw4w9WgXcQ"

    func testSearch() async throws {
        let page = try await InnerTube.shared.search("lofi hip hop")
        XCTAssertGreaterThan(page.videos.count, 5, "search returned \(page.items.count) items")
        XCTAssertNotNil(page.continuation)
        let first = try XCTUnwrap(page.videos.first)
        XCTAssertFalse(first.title.isEmpty)
        XCTAssertNotNil(first.channelName)
        let more = try await InnerTube.shared.searchMore(try XCTUnwrap(page.continuation))
        XCTAssertGreaterThan(more.videos.count, 5)
    }

    func testWatchDetails() async throws {
        let details = try await InnerTube.shared.details(video)
        XCTAssertTrue(details.video.title.contains("Never Gonna Give You Up"), details.video.title)
        XCTAssertEqual(details.channel?.id, "UCuAXFkgsw1L7xaCfnd5JJOw")
        XCTAssertGreaterThan(details.related.count, 5)
        XCTAssertFalse(details.description.isEmpty)
        XCTAssertNotNil(details.likesText ?? details.likeCount.map(String.init))
        let token = try XCTUnwrap(details.commentsToken)
        let comments = try await InnerTube.shared.comments(token)
        XCTAssertGreaterThan(comments.comments.count, 5)
        XCTAssertFalse(comments.comments[0].text.isEmpty)
    }

    func testChannelAndPlaylist() async throws {
        let channel = try await InnerTube.shared.channel("UCuAXFkgsw1L7xaCfnd5JJOw")
        XCTAssertEqual(channel.channel.name, "Rick Astley")
        let videosTab = try XCTUnwrap(channel.tabs.first { $0.title == "Videos" })
        let videos = try await InnerTube.shared.channel("UCuAXFkgsw1L7xaCfnd5JJOw", params: videosTab.params)
        XCTAssertGreaterThan(videos.content.videos.count, 10)
        let playlist = try await InnerTube.shared.playlist("PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI")
        XCTAssertGreaterThan(playlist.videos.count, 10)
    }

    func testExploreAndFeeds() async throws {
        let music = try await InnerTube.shared.feed(ExploreTopic.music.browseID)
        XCTAssertGreaterThan(music.videos.count, 10)
        XCTAssertTrue(music.sections.contains { $0.title != nil })
        let rss = await ChannelFeed.latest(channelID: "UCuAXFkgsw1L7xaCfnd5JJOw")
        XCTAssertGreaterThan(rss.count, 3)
        XCTAssertNotNil(rss.first?.publishedDate)
        let suggestions = await InnerTube.shared.suggestions(for: "lofi")
        XCTAssertFalse(suggestions.isEmpty)
    }

    /// The real thing: AVPlayer playing Lumen's synthesized stream.
    @MainActor
    func testNativePlayback() async throws {
        let data: PlayerData
        do {
            data = try await InnerTube.shared.player(video)
        } catch {
            throw XCTSkip("YouTube refused playback from this network: \(error.localizedDescription)")
        }
        let variants = StreamPlan.video(data.formats, allowAV1: false, maxHeight: 720, exact: false)
        XCTAssertFalse(variants.isEmpty, "no H.264 formats among \(data.formats.map(\.itag))")
        let audio = try XCTUnwrap(StreamPlan.audio(data.formats, trackID: nil))
        let bridge = HLSBridge(video: variants, audio: audio)
        let master = try await bridge.playlist(named: "master.m3u8")
        XCTAssertTrue(master.contains("#EXT-X-STREAM-INF"))
        let media = try await bridge.playlist(named: "video-\(variants[0].itag).m3u8")
        XCTAssertTrue(media.contains("#EXT-X-BYTERANGE"))

        // One retry: GitHub's runners sometimes get a slow first response from YouTube.
        var item = AVPlayerItem(asset: bridge.makeAsset())
        var player = AVPlayer(playerItem: item)
        for attempt in 1...2 {
            if attempt > 1 {
                item = AVPlayerItem(asset: bridge.makeAsset())
                player = AVPlayer(playerItem: item)
            }
            player.isMuted = true
            player.play()
            try await waitUntil(seconds: 45) { player.currentTime().seconds > 3 || item.status == .failed }
            if item.status != .failed, player.currentTime().seconds > 3 { break }
            print("playback attempt \(attempt) failed: \(item.errorLog()?.events.map { $0.errorComment ?? "" } ?? [])")
        }
        XCTAssertNotEqual(item.status, .failed, String(describing: item.error))
        XCTAssertGreaterThan(player.currentTime().seconds, 3, "playback didn't advance; log: \(item.errorLog()?.events.map { $0.errorComment ?? "" } ?? [])")
        XCTAssertGreaterThan(item.presentationSize.height, 0)

        // Seek into the middle and keep playing.
        await player.seek(to: CMTime(seconds: 120, preferredTimescale: 600))
        player.play()
        try await waitUntil(seconds: 30) { player.currentTime().seconds > 123 }
        XCTAssertGreaterThan(player.currentTime().seconds, 123)
        player.pause()
    }

    @MainActor
    private func waitUntil(seconds: Double, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(250))
        }
    }
}
