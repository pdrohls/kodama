import AppKit
import CryptoKit
import KodamaCore
import Observation
import SwiftUI
import WebKit

/// Prints das páginas. O original fica para sempre na capa da página no Notion; o Mac guarda uma cópia para abrir na hora.
@Observable
final class PreviewStore {
    enum State { case loading, ready(NSImage), unavailable }
    private(set) var states: [String: State] = [:]
    /// Ligado pelo AppModel: quem fala com o Notion e quem recebe a capa nova.
    @ObservationIgnored var client: NotionClient?
    @ObservationIgnored var onNewCover: ((_ id: String, _ cover: URL) -> Void)?
    @ObservationIgnored private var tasks: [String: Task<NSImage?, Never>] = [:]
    @ObservationIgnored private var prefetching: Task<Void, Never>?
    private static let folder = URL.cachesDirectory.appending(path: "Kodama/previas")

    func state(_ bookmark: Bookmark) -> State { states[bookmark.id] ?? .loading }

    /// Chamado quando a capa mudou no Notion.
    func forget(_ id: String) { states[id] = nil }

    @discardableResult
    func load(_ bookmark: Bookmark, retake: Bool = false) async -> NSImage? {
        if let running = tasks[bookmark.id] { return await running.value }
        if !retake, case .ready(let image) = states[bookmark.id] { return image }
        let task = Task { await fetch(bookmark, retake: retake) }
        tasks[bookmark.id] = task
        states[bookmark.id] = .loading
        let image = await task.value
        tasks[bookmark.id] = nil
        states[bookmark.id] = image.map(State.ready) ?? .unavailable
        return image
    }

    private func fetch(_ bookmark: Bookmark, retake: Bool) async -> NSImage? {
        if !retake, let key = bookmark.coverKey {
            if let image = NSImage(contentsOf: Self.file(key)) { return image }
            do {
                if let url = try await client?.currentCover(of: bookmark) {
                    let (data, _) = try await URLSession.shared.data(from: url)
                    if let image = NSImage(data: data) {
                        Self.store(data, key)
                        return image
                    }
                }
            } catch {
                // Sem resposta do Notion não dá para saber se a capa ainda existe: mostra um print, mas não sobrescreve.
                return await PageShot().capture(bookmark.link)
            }
        }

        // Ainda sem capa: usa um print que não chegou a ser enviado, ou tira um agora.
        let pending = Self.file(Link.key(bookmark.link))
        let jpeg: Data
        if !retake, let saved = try? Data(contentsOf: pending) {
            jpeg = saved
        } else if let shot = await PageShot().capture(bookmark.link)?.tiffRepresentation,
                  let data = NSBitmapImageRep(data: shot)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
            jpeg = data
        } else {
            return nil
        }
        if let cover = try? await client?.setCover(jpeg, of: bookmark) {
            var updated = bookmark
            updated.cover = cover
            if let key = updated.coverKey { Self.store(jpeg, key) }
            try? FileManager.default.removeItem(at: pending)
            onNewCover?(bookmark.id, cover)
        } else {
            Self.store(jpeg, Link.key(bookmark.link))
        }
        return NSImage(data: jpeg)
    }

    /// Adianta os primeiros resultados, um por vez, para a prévia já estar pronta.
    func prefetch(_ bookmarks: [Bookmark]) {
        prefetching?.cancel()
        prefetching = Task {
            try? await Task.sleep(for: .milliseconds(700))
            for bookmark in bookmarks {
                guard !Task.isCancelled else { return }
                await load(bookmark)
            }
        }
    }

    private static func store(_ data: Data, _ key: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(key), options: .atomic)
    }

    private static func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".jpg")
    }
}

/// Abre a página numa janela fora da tela, sem cookies nem login, e fotografa.
private final class PageShot: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?

    func capture(_ link: URL) async -> NSImage? {
        var parts = URLComponents(url: link, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        guard let url = parts?.url else { return nil }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // Fora da tela, o WebKit congelaria as animações de entrada no meio.
        configuration.preferences.inactiveSchedulingPolicy = .none
        // Com barra de rolagem fixa, a página perde essa largura: a janela fica maior e a barra sai do recorte do print.
        let visible = NSRect(x: 0, y: 0, width: 1280, height: 800)
        var frame = visible
        if NSScroller.preferredScrollerStyle == .legacy {
            frame.size.width += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        }
        let web = WKWebView(frame: frame, configuration: configuration)
        web.navigationDelegate = self
        // Ajuste interno do WebKit, usado só se existir: sem ele, a janela escondida conta como invisível e a página não anima.
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occlusion) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(web.method(for: occlusion), to: Setter.self)(web, occlusion, false)
        }
        let window = NSWindow(contentRect: frame.offsetBy(dx: -20_000, dy: -20_000), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = web
        window.orderBack(nil)
        defer { web.stopLoading(); web.navigationDelegate = nil; window.close() }

        let timeout = Task {
            try? await Task.sleep(for: .seconds(10))
            // Página lenta: fotografa o que já apareceu.
            if !Task.isCancelled { finish(web.estimatedProgress > 0.5) }
        }
        let loaded = await withCheckedContinuation { continuation in
            self.continuation = continuation
            web.load(URLRequest(url: url, timeoutInterval: 12))
        }
        timeout.cancel()
        guard loaded else { return nil }
        // Tempo para fontes, imagens, telas de carregamento e animações de entrada.
        try? await Task.sleep(for: .seconds(3))
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = visible
        snapshot.snapshotWidth = 720
        return try? await web.takeSnapshot(configuration: snapshot)
    }

    private func finish(_ loaded: Bool) {
        continuation?.resume(returning: loaded)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        ["https", "http", "about", "data", "blob"].contains(action.request.url?.scheme ?? "") ? .allow : .cancel
    }
}

struct PreviewView: View {
    static let size = CGSize(width: 376, height: 276)
    let bookmark: Bookmark
    var previews: PreviewStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Rectangle().fill(.primary.opacity(0.08))
                switch previews.state(bookmark) {
                case .ready(let image):
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                case .loading:
                    ProgressView().controlSize(.small)
                case .unavailable:
                    Text("Não deu para abrir a prévia deste site").font(.small).foregroundStyle(.secondary)
                }
            }
            .frame(width: 360, height: 225)
            .clipShape(.rect(cornerRadius: 20))
            Text(Link.domain(bookmark.link)).font(.small).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 12)
        }
        .padding(8)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .modifier(GlassPanel())
        .padding(PanelView.margin)
        .task { await previews.load(bookmark) }
    }
}
