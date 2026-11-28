import AVFoundation
import CoreMedia
import UniformTypeIdentifiers
import VideoToolbox

/// YouTube serves high-quality video and audio as separate fragmented MP4
/// files (DASH). AVPlayer can't combine those itself, so Lumen describes
/// them to AVPlayer as an HLS stream: each file's `sidx` index becomes a
/// list of byte ranges, and a master playlist ties video and audio
/// together. AVPlayer then fetches the media straight from YouTube, with
/// adaptive quality, AirPlay, Picture in Picture and background audio.
struct MediaSegment: Hashable, Sendable {
    var offset: Int
    var length: Int
    var duration: Double
}

enum SIDX {
    enum ParseError: Error { case notSIDX, truncated }

    /// Parses a `sidx` box that starts at byte `boxStart` of its file.
    static func parse(_ data: Data, boxStart: Int) throws -> [MediaSegment] {
        let bytes = [UInt8](data)
        var cursor = 0
        func read(_ count: Int) throws -> UInt64 {
            guard cursor + count <= bytes.count else { throw ParseError.truncated }
            var value: UInt64 = 0
            for i in 0..<count { value = value << 8 | UInt64(bytes[cursor + i]) }
            cursor += count
            return value
        }
        var size = try read(4)
        let type = try read(4)
        guard type == 0x7369_6478 else { throw ParseError.notSIDX } // "sidx"
        if size == 1 { size = try read(8) }
        let version = try read(1)
        _ = try read(3) // flags
        _ = try read(4) // reference ID
        let timescale = Double(try read(4))
        _ = try read(version == 0 ? 4 : 8) // earliest presentation time
        let firstOffset = try read(version == 0 ? 4 : 8)
        _ = try read(2) // reserved
        let count = Int(try read(2))
        guard timescale > 0 else { throw ParseError.truncated }

        var offset = boxStart + Int(size) + Int(firstOffset)
        var segments: [MediaSegment] = []
        segments.reserveCapacity(count)
        for _ in 0..<count {
            let reference = try read(4)
            let duration = Double(try read(4)) / timescale
            _ = try read(4) // SAP info
            let length = Int(reference & 0x7FFF_FFFF)
            segments.append(MediaSegment(offset: offset, length: length, duration: duration))
            offset += length
        }
        return segments
    }
}

enum HLSPlaylist {
    static func media(url: URL, initRange: ClosedRange<Int>, segments: [MediaSegment]) -> String {
        let target = Int((segments.map(\.duration).max() ?? 6).rounded(.up))
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(max(target, 1))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\"\(url.absoluteString)\",BYTERANGE=\"\(initRange.count)@\(initRange.lowerBound)\"",
        ]
        lines.reserveCapacity(lines.count + segments.count * 3 + 1)
        let uri = url.absoluteString
        for s in segments {
            lines.append(String(format: "#EXTINF:%.6f,", s.duration))
            lines.append("#EXT-X-BYTERANGE:\(s.length)@\(s.offset)")
            lines.append(uri)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    static func master(video: [(format: StreamFormat, uri: String)], audio: (format: StreamFormat, uri: String)) -> String {
        let a = audio.format
        let language = a.audioTrackID?.split(separator: ".").first.map(String.init) ?? "und"
        let name = (a.audioTrackName ?? "Default").replacingOccurrences(of: "\"", with: "'")
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"\(name)\",LANGUAGE=\"\(language)\",DEFAULT=YES,AUTOSELECT=YES,URI=\"\(audio.uri)\"",
        ]
        for (v, uri) in video {
            var attributes = [
                "BANDWIDTH=\(v.bitrate + a.bitrate)",
                "AVERAGE-BANDWIDTH=\((v.averageBitrate ?? v.bitrate) + (a.averageBitrate ?? a.bitrate))",
                "CODECS=\"\(v.codecs),\(a.codecs)\"",
            ]
            if let w = v.width, let h = v.height { attributes.append("RESOLUTION=\(w)x\(h)") }
            if let fps = v.fps { attributes.append("FRAME-RATE=\(String(format: "%.3f", Double(fps)))") }
            attributes.append("AUDIO=\"audio\"")
            lines.append("#EXT-X-STREAM-INF:" + attributes.joined(separator: ","))
            lines.append(uri)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Which of YouTube's formats Lumen hands to AVPlayer.
enum StreamPlan {
    static var supportsAV1: Bool { VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) }

    /// Video variants, best first; `maxHeight` nil means every quality.
    static func video(_ formats: [StreamFormat], allowAV1: Bool, maxHeight: Int?, exact: Bool) -> [StreamFormat] {
        let usable = formats.filter { $0.isVideo && $0.canSynthesizeHLS && !$0.isHDR && ($0.isAVC || $0.isAV1) }
        let useAV1 = allowAV1 && supportsAV1 && usable.contains { $0.isAV1 }
        var family = usable.filter { useAV1 ? $0.isAV1 : $0.isAVC }
        if family.isEmpty { family = usable.filter(\.isAVC) }
        // One format per height and frame rate: the highest bitrate.
        var best: [String: StreamFormat] = [:]
        for f in family {
            let key = "\(f.height ?? 0)@\(f.fps ?? 30)"
            if let current = best[key], current.bitrate >= f.bitrate { continue }
            best[key] = f
        }
        var variants = best.values.sorted { ($0.height ?? 0, $0.fps ?? 0) > ($1.height ?? 0, $1.fps ?? 0) }
        if let maxHeight {
            let capped = variants.filter { ($0.height ?? 0) <= maxHeight }
            variants = capped.isEmpty ? Array(variants.suffix(1)) : capped
            if exact { variants = Array(variants.prefix(1)) }
        }
        return variants
    }

    static func audio(_ formats: [StreamFormat], trackID: String?) -> StreamFormat? {
        let usable = formats.filter { $0.isAudio && $0.isAAC && $0.canSynthesizeHLS && !$0.isDrc }
        let pool = usable.filter { f in
            if let trackID { return f.audioTrackID == trackID }
            return f.isDefaultAudio
        }
        return (pool.isEmpty ? usable : pool).max { $0.bitrate < $1.bitrate }
    }

    static func qualities(_ formats: [StreamFormat], allowAV1: Bool) -> [Int] {
        Array(Set(video(formats, allowAV1: allowAV1, maxHeight: nil, exact: false).compactMap(\.height))).sorted(by: >)
    }
}

/// Serves the synthesized playlists to AVPlayer through a custom URL scheme.
final class HLSBridge: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let scheme = "lumen-hls"

    let video: [StreamFormat]
    let audio: StreamFormat
    let queue = DispatchQueue(label: "lumen.hls")
    private let token = UUID().uuidString.lowercased()
    private let session: URLSession
    private var cache: [String: String] = [:]
    private let lock = NSLock()

    init(video: [StreamFormat], audio: StreamFormat) {
        self.video = video
        self.audio = audio
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
    }

    var masterURL: URL { URL(string: "\(Self.scheme)://\(token)/master.m3u8")! }

    func makeAsset() -> AVURLAsset {
        let asset = AVURLAsset(url: masterURL)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, url.scheme == Self.scheme else { return false }
        let name = url.lastPathComponent
        Task {
            do {
                let data = Data(try await self.playlist(named: name).utf8)
                if let info = loadingRequest.contentInformationRequest {
                    info.contentType = UTType.m3uPlaylist.identifier
                    info.contentLength = Int64(data.count)
                    info.isByteRangeAccessSupported = false
                }
                loadingRequest.dataRequest?.respond(with: data)
                loadingRequest.finishLoading()
            } catch {
                loadingRequest.finishLoading(with: error)
            }
        }
        return true
    }

    private func cached(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return cache[name]
    }

    private func store(_ text: String, as name: String) {
        lock.lock(); cache[name] = text; lock.unlock()
    }

    func playlist(named name: String) async throws -> String {
        if let hit = cached(name) { return hit }
        let text: String
        if name == "master.m3u8" {
            text = HLSPlaylist.master(
                video: video.map { (format: $0, uri: "\(Self.scheme)://\(token)/video-\($0.itag).m3u8") },
                audio: (format: audio, uri: "\(Self.scheme)://\(token)/audio-\(audio.itag).m3u8")
            )
        } else {
            let all = video + [audio]
            guard let format = all.first(where: { name == "video-\($0.itag).m3u8" || name == "audio-\($0.itag).m3u8" }),
                  let initRange = format.initRange, let indexRange = format.indexRange else {
                throw LumenError.message("Unknown stream \(name)")
            }
            var request = URLRequest(url: format.url)
            request.setValue("bytes=\(indexRange.lowerBound)-\(indexRange.upperBound)", forHTTPHeaderField: "Range")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw LumenError.http(http.statusCode)
            }
            let segments = try SIDX.parse(data, boxStart: indexRange.lowerBound)
            text = HLSPlaylist.media(url: format.url, initRange: initRange, segments: segments)
        }
        store(text, as: name)
        return text
    }
}
