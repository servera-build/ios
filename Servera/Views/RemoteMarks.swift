import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import WebKit

/// The marks of templates the app does not bundle: an installation newer than the app can have
/// templates the app has never seen. Each mark is the installation's own icon.svg (ADR 0040),
/// fetched once, drawn into an image in an offscreen web view (iOS has no SVG decoder of its own for
/// files it downloads), and kept on disk, so a new template shows its mark without an app update.
@MainActor
@Observable
final class RemoteMarks {
    struct Mark { let key: String; let color: String?; let full: Bool }

    private(set) var images: [String: UIImage] = [:]
    /// Bumped once the list of templates is in, so views that asked redraw.
    private var catalogVersion = 0
    @ObservationIgnored private let installation: Installation
    @ObservationIgnored private var catalog: [String: Mark]?
    @ObservationIgnored private var catalogTask: Task<Void, Never>?
    @ObservationIgnored private var pending: Set<String> = []

    init(installation: Installation) {
        self.installation = installation
    }

    /// How a template's mark is drawn, once the installation's list of templates is known (asking
    /// for it the first time loads that list).
    func mark(_ icon: String) -> Mark? {
        if catalog == nil, catalogTask == nil { Task { await loadCatalog(); catalogVersion += 1 } }
        _ = catalogVersion
        return catalog?[icon]
    }

    /// The image for a mark, or nil while it is on its way (asking for it starts that).
    func image(_ icon: String) -> UIImage? {
        if let image = images[icon] { return image }
        guard !pending.contains(icon) else { return nil }
        pending.insert(icon)
        Task { await load(icon) }
        return nil
    }

    private func load(_ icon: String) async {
        if let cached = UIImage(contentsOfFile: file(icon).path) {
            await loadCatalog()
            images[icon] = cached
            return
        }
        await loadCatalog()
        guard let mark = catalog?[icon],
              let svg = try? await installation.client().data(at: "/api/v1/stacks/\(mark.key)/icon.svg"),
              let image = await SVGRasterizer.image(svg: svg, side: 128) else { return }
        try? FileManager.default.createDirectory(at: file(icon).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? image.pngData()?.write(to: file(icon))
        images[icon] = image
    }

    private func loadCatalog() async {
        if catalog != nil { return }
        if let catalogTask { return await catalogTask.value }
        let task = Task { @MainActor in
            struct Stack: Decodable { struct M: Decodable { let color: String?; let full: Bool? }; let key: String; let icon: String; let mark: M? }
            let stacks: [Stack] = (try? await installation.client().get("/stacks")) ?? []
            catalog = Dictionary(stacks.map { ($0.icon, Mark(key: $0.key, color: $0.mark?.color, full: $0.mark?.full ?? false)) },
                                 uniquingKeysWith: { a, _ in a })
        }
        catalogTask = task
        await task.value
    }

    private func file(_ icon: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let safe = icon.replacingOccurrences(of: "/", with: "_")
        return caches.appending(path: "marks/\(installation.id.uuidString)/\(safe).png")
    }
}

/// Draws an SVG into an image with a transparent ground, in an offscreen web view.
@MainActor
enum SVGRasterizer {
    static func image(svg: Data, side: CGFloat) async -> UIImage? {
        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = true
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: side, height: side), configuration: config)
        #if os(iOS)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        #else
        view.setValue(false, forKey: "drawsBackground")
        #endif
        let html = """
        <html><head><meta name="viewport" content="width=\(Int(side)),initial-scale=1"></head>
        <body style="margin:0;background:transparent">
        <img src="data:image/svg+xml;base64,\(svg.base64EncodedString())" style="width:\(Int(side))px;height:\(Int(side))px;object-fit:contain">
        </body></html>
        """
        let loader = Loader()
        view.navigationDelegate = loader
        view.loadHTMLString(html, baseURL: nil)
        guard await loader.finished() else { return nil }
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = view.bounds
        snapshot.afterScreenUpdates = true
        return try? await view.takeSnapshot(configuration: snapshot)
    }

    private final class Loader: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Bool, Never>?
        private var done: Bool?

        func finished() async -> Bool {
            if let done { return done }
            return await withCheckedContinuation { continuation = $0 }
        }

        private func end(_ ok: Bool) {
            guard done == nil else { return }
            done = ok
            continuation?.resume(returning: ok)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { end(true) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { end(false) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { end(false) }
    }
}
