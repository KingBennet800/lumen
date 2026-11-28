import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Downloads, downsizes and caches thumbnails so big iPad grids scroll smoothly.
actor ImagePipeline {
    static let shared = ImagePipeline()

    nonisolated(unsafe) private let cache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 220 * 1024 * 1024
        return cache
    }()
    nonisolated(unsafe) private let colors = NSCache<NSURL, UIColor>()
    private var tasks: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 600 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()
    private let context = CIContext(options: [.workingColorSpace: NSNull()])

    nonisolated func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    func image(for url: URL, maxPixel: CGFloat = 960) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        if let running = tasks[url] { return await running.value }
        let task = Task<UIImage?, Never> {
            guard let data = await self.download(url), let image = UIImage(data: data) else { return nil }
            let scale = min(1, maxPixel / max(image.size.width * image.scale, 1))
            let size = CGSize(width: image.size.width * image.scale * scale, height: image.size.height * image.scale * scale)
            return await image.byPreparingThumbnail(ofSize: size) ?? image
        }
        tasks[url] = task
        let image = await task.value
        tasks[url] = nil
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: url as NSURL, cost: cost)
        }
        return image
    }

    private func download(_ url: URL) async -> Data? {
        if let result = try? await session.data(from: url),
           (result.1 as? HTTPURLResponse)?.statusCode == 200 {
            return result.0
        }
        // Not every video has the big 720p thumbnail.
        let raw = url.absoluteString
        for big in ["hq720.jpg", "maxresdefault.jpg", "sddefault.jpg"] where raw.contains(big) {
            let fallback = URL(string: raw.components(separatedBy: "?")[0].replacingOccurrences(of: big, with: "hqdefault.jpg"))!
            if let result = try? await session.data(from: fallback) { return result.0 }
        }
        return nil
    }

    /// The average color of an image, for tinting backgrounds behind glass.
    func averageColor(for url: URL) async -> UIColor? {
        if let hit = colors.object(forKey: url as NSURL) { return hit }
        guard let image = await self.image(for: url, maxPixel: 320), let ci = CIImage(image: image) else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = ci
        filter.extent = ci.extent
        guard let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        let color = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        colors.setObject(color, forKey: url as NSURL)
        return color
    }
}

struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var maxPixel: CGFloat = 960

    @State private var image: UIImage?

    init(url: URL?, contentMode: ContentMode = .fill, maxPixel: CGFloat = 960) {
        self.url = url
        self.contentMode = contentMode
        self.maxPixel = maxPixel
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cached($0) })
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                } else {
                    Rectangle().fill(.quaternary.opacity(0.6))
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { image = nil; return }
                if let hit = ImagePipeline.shared.cached(url) { image = hit; return }
                let loaded = await ImagePipeline.shared.image(for: url, maxPixel: maxPixel)
                withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            }
    }
}
