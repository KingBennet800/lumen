import SwiftUI
import WebKit

/// YouTube's official embedded player, used for live streams (which have no
/// stream Lumen can hand to AVPlayer) and as a fallback when YouTube refuses
/// to give Lumen a stream. Ad and tracking requests are blocked with a
/// WebKit content rule list, the same mechanism Safari content blockers use.
@MainActor
final class EmbedPlayer {
    let webView: WKWebView
    private var blocker: Task<Void, Never>?

    private static let origin = "https://io.github.kingbennet800.lumen"
    private static let rules = """
    [
      {"trigger": {"url-filter": ".*doubleclick\\\\.net"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*googlesyndication\\\\.com"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*googleadservices\\\\.com"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*google-analytics\\\\.com"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*/pagead/"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*/api/stats/ads"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*/ptracking"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*/get_midroll_"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": ".*/youtubei/v1/log_event"}, "action": {"type": "block"}}
    ]
    """

    init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        let controller = webView.configuration.userContentController
        blocker = Task {
            if let list = try? await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "lumen-ad-rules", encodedContentRuleList: Self.rules) {
                controller.add(list)
            }
        }
    }

    func load(_ videoID: String) {
        let page = """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}
        iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style></head><body>
        <iframe id="player" src="https://www.youtube-nocookie.com/embed/\(videoID)?autoplay=1&playsinline=1&rel=0&enablejsapi=1&origin=\(Self.origin)"
          allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen
          referrerpolicy="strict-origin-when-cross-origin"></iframe>
        </body></html>
        """
        Task {
            await blocker?.value
            webView.loadHTMLString(page, baseURL: URL(string: Self.origin))
        }
    }

    func stop() {
        webView.loadHTMLString("<html><body style='background:#000'></body></html>", baseURL: nil)
    }

    /// Sends a player command ("playVideo", "pauseVideo") to the embed.
    func command(_ name: String) {
        let js = "document.getElementById('player')?.contentWindow?.postMessage(JSON.stringify({event:'command',func:'\(name)',args:[]}),'*')"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }
}

/// Shows the single embed web view wherever the player is (full or mini).
struct EmbedSurface: UIViewRepresentable {
    let player: EmbedPlayer

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        attach(to: container)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if player.webView.superview == nil { attach(to: container) }
    }

    private func attach(to container: UIView) {
        player.webView.removeFromSuperview()
        player.webView.frame = container.bounds
        player.webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(player.webView)
    }
}
