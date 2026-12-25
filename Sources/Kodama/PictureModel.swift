import AppKit
import KodamaCore
import Observation

/// O macOS também tem um tipo chamado Picture; no app, vale sempre o do Kodama.
typealias Picture = KodamaCore.Picture

/// Tudo o que a barra de menus faz com imagens: guardar, procurar, abrir o canvas e manter a cópia na nuvem.
@Observable
final class PictureModel {
    enum Status: Equatable { case idle, working(String), saved([Picture]), grouped([Picture]), removed(Picture), failed(String) }
    enum Cloud: Equatable { case off, checking, syncing, ready(CloudSync.Report, Date), failed(String) }

    private(set) var pictures: [Picture] = []
    private(set) var results: [Picture]?
    private(set) var pending = 0
    private(set) var thumbnails: [String: NSImage] = [:]
    private(set) var status = Status.idle
    private(set) var cloud = Cloud.off
    var showsCloudForm = false
    var cloudAddress = ""

    let library: PictureLibrary
    private let port: UInt16
    private var server: CanvasServer?
    private var sync: CloudSync?
    private var syncTask: Task<Void, Never>?
    private var wantsSync = false
    private var searchTask: Task<Void, Never>?
    private var query = ""

    var hasCloud: Bool { sync != nil }
    var shown: [Picture] { results ?? pictures }

    init(folder: URL = URL.picturesDirectory.appending(path: "Kodama"), port: UInt16 = CanvasServer.defaultPort) {
        library = PictureLibrary(folder: folder)
        self.port = port
    }

    func start(usesCloud: Bool = true) {
        let changed: @Sendable () -> Void = { [weak self] in Task { @MainActor in await self?.reload(changed: true) } }
        Task {
            await library.observe(changed)
            await reload(changed: false)
            await library.analyzePending()
            _ = try? await canvas()
            if usesCloud, let account = await CloudKeys.load() {
                sync = CloudSync(library: library, account: account)
                scheduleSync(after: .zero)
            }
        }
    }

    func panelOpened() {
        if case .working = status {} else { status = .idle }
        // O modelo pode ter ficado disponível só agora.
        Task { try? await library.retryAnalysis() }
        if case .ready(_, let date) = cloud, Date.now.timeIntervalSince(date) < 300 { return }
        scheduleSync(after: .zero)
    }

    private func reload(changed: Bool) async {
        pictures = await library.pictures
        pending = await library.pendingCount
        if results != nil { results = await library.search(query) }
        if changed { scheduleSync(after: .seconds(4)) }
    }

    // MARK: Procurar

    func search(_ text: String) {
        searchTask?.cancel()
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2, Link.parse(query) == nil else { results = nil; return }
        searchTask = Task { [query] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let found = await library.search(query)
            if !Task.isCancelled { results = found }
        }
    }

    // MARK: Guardar

    func save(link: URL) {
        status = .working("Buscando as imagens do link")
        Task {
            do { status = .saved(try await library.add(link: link)) } catch { status = .failed(error.localizedDescription) }
        }
    }

    func save(_ content: ImageContent) {
        switch content {
        case .link(let url): save(link: url)
        case .files(let urls): save(urls.count) { try Data(contentsOf: urls[$0]) }
        case .data(let data): save(1) { _ in data }
        }
    }

    private func save(_ count: Int, _ read: @escaping (Int) throws -> Data) {
        Task {
            var saved: [Picture] = [], problem: String?
            for index in 0..<count {
                status = .working(count > 1 ? "Salvando \(index + 1) de \(count)" : "Salvando")
                do {
                    let picture = try await library.add(try read(index))
                    if !saved.contains(where: { $0.id == picture.id }) { saved.append(picture) }
                } catch { problem = error.localizedDescription }
            }
            status = saved.isEmpty ? .failed(problem ?? "Nada para salvar.") : .saved(saved)
        }
    }

    func group(_ pictures: [Picture], together: Bool) {
        Task {
            do {
                try await library.setGroup(pictures.map(\.id), together: together)
                status = together ? .grouped(pictures) : .idle
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    func toggleFavorite(_ picture: Picture) {
        Task { _ = try? await library.edit(picture.id, .init(favorite: !picture.favorite)) }
    }

    func setDeleted(_ deleted: Bool, _ picture: Picture) {
        Task {
            do {
                try await library.setDeleted(deleted, picture.id)
                status = deleted ? .removed(picture) : .idle
            } catch { status = .failed(error.localizedDescription) }
        }
    }

    func loadThumbnail(_ picture: Picture) async {
        guard thumbnails[picture.id] == nil, let url = await library.thumbnail(picture, side: 240) else { return }
        thumbnails[picture.id] = NSImage(contentsOf: url)
    }

    func copy(_ picture: Picture) {
        guard let image = NSImage(contentsOf: library.imageURL(picture)) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    // MARK: Canvas

    /// Se a porta estiver ocupada, tenta as seguintes.
    private func canvas() async throws -> CanvasServer {
        if let server { return server }
        let key = UserDefaults.standard.string(forKey: "canvas") ?? {
            let new = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
            UserDefaults.standard.set(new, forKey: "canvas")
            return new
        }()
        var pages = Bundle.main.resourceURL?.appending(path: "Canvas")
        #if DEBUG
        pages = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "Resources/Canvas")
        #endif
        var last: any Error = CocoaError(.fileNoSuchFile)
        for offset in 0..<4 {
            do {
                let new = try CanvasServer(library: library, pages: pages ?? URL(filePath: "/"), key: key, port: port + UInt16(offset))
                try await new.start()
                server = new
                return new
            } catch { last = error }
        }
        throw last
    }

    func canvasAddress(showing picture: Picture? = nil) async throws -> URL { try await canvas().address(showing: picture?.id) }

    func openCanvas(showing picture: Picture? = nil) {
        Task {
            do { NSWorkspace.shared.open(try await canvasAddress(showing: picture)) } catch {
                status = .failed("Não consegui abrir o canvas. \(error.localizedDescription)")
            }
        }
    }

    // MARK: Nuvem

    func connectCloud(account: String, bucket: String, key: String, secret: String) {
        guard let account = CloudAccount(account: account, bucket: bucket, key: key, secret: secret) else {
            cloud = .failed("Confira os campos. O endereço precisa conter o ID da sua conta Cloudflare.")
            return
        }
        cloud = .checking
        Task {
            do {
                try await CloudSync.check(account)
                guard CloudKeys.save(account) else {
                    cloud = .failed("Não consegui guardar as chaves nas Chaves do macOS.")
                    return
                }
                sync = CloudSync(library: library, account: account)
                showsCloudForm = false
                scheduleSync(after: .zero)
            } catch { cloud = .failed(error.localizedDescription) }
        }
    }

    func disconnectCloud() {
        syncTask?.cancel()
        CloudKeys.delete()
        sync = nil
        cloud = .off
    }

    /// Uma sincronização por vez; o que mudar no meio entra na seguinte.
    func scheduleSync(after delay: Duration) {
        guard let sync else { return }
        guard syncTask == nil else { wantsSync = true; return }
        syncTask = Task {
            try? await Task.sleep(for: delay)
            wantsSync = false
            if !Task.isCancelled {
                cloud = .syncing
                do {
                    let report = try await sync.run()
                    if self.sync != nil { cloud = .ready(report, .now) }
                } catch { if self.sync != nil { cloud = .failed(error.localizedDescription) } }
            }
            syncTask = nil
            if wantsSync { scheduleSync(after: .seconds(4)) }
        }
    }

    #if DEBUG
    func showDemo(_ status: Status) { self.status = status }
    #endif
}

/// O que dá para tirar de uma cópia ou de algo arrastado.
enum ImageContent {
    case files([URL]), data(Data), link(URL)

    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .URL, .init("public.jpeg"), .init("com.compuserve.gif"), .init("org.webmproject.webp")]

    /// `acceptsLink`: ao soltar, um link também vale. Ao colar, o campo de texto cuida dele.
    init?(_ board: NSPasteboard, acceptsLink: Bool) {
        let files = (board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"],
        ]) as? [URL]) ?? []
        if !files.isEmpty { self = .files(files); return }
        // Um arquivo que não é imagem traz o próprio ícone como imagem; não é isso que a pessoa quer salvar.
        if board.types?.contains(.fileURL) == true { return nil }
        let text = board.string(forType: .string).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        // Textos copiados de editores trazem uma imagem do texto junto.
        if text.map({ $0.isEmpty || KodamaCore.Link.parse($0) != nil }) ?? true {
            for type in ["com.compuserve.gif", "org.webmproject.webp", "public.jpeg", "public.png", "public.tiff"] {
                if let data = board.data(forType: .init(type)) { self = .data(data); return }
            }
        }
        if acceptsLink, let url = (board.string(forType: .URL) ?? text).flatMap(KodamaCore.Link.parse) { self = .link(url); return }
        return nil
    }
}

/// Recebe imagens arrastadas. Os cliques passam direto para o que está embaixo.
final class DropView: NSView {
    var onDrop: ((ImageContent) -> Void)?
    var onHover: ((Bool) -> Void)?
    var passesClicks = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes(ImageContent.types)
    }
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { passesClicks ? nil : super.hitTest(point) }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil, ImageContent(sender.draggingPasteboard, acceptsLink: true) != nil else { return [] }
        onHover?(true)
        return .copy
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onHover?(false) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onHover?(false)
        guard let content = ImageContent(sender.draggingPasteboard, acceptsLink: true) else { return false }
        onDrop?(content)
        return true
    }
}
