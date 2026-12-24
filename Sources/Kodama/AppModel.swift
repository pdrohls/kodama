import AppKit
import KodamaCore
import Observation
import ServiceManagement

@Observable
final class AppModel {
    enum Connection: Equatable { case none, connecting, ready, failed(String) }
    enum Batch: Equatable { case idle, running(done: Int, total: Int), finished(updated: Int, missing: Int), failed(String) }
    enum Removal: Equatable { case idle, removed(Bookmark), failed(String) }
    enum Saving: Equatable { case idle, saving, saved(Bookmark), failed(String) }

    enum Mode: String { case links, images }

    /// O campo serve para links ou para imagens; fica no último que a pessoa usou.
    var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "modo") ?? "") ?? .links {
        didSet {
            guard mode != oldValue else { return }
            #if DEBUG
            if !Demo.isActive { UserDefaults.standard.set(mode.rawValue, forKey: "modo") }
            #else
            UserDefaults.standard.set(mode.rawValue, forKey: "modo")
            #endif
            hovered = nil
            focusRequest += 1
            inputChanged()
        }
    }
    let pictures: PictureModel
    /// Link colado no modo de imagens.
    var pictureLink: URL? { mode == .images ? Link.parse(input) : nil }

    // Campo principal: link salva, texto procura.
    var input = "" { didSet { if input != oldValue { inputChanged() } } }
    private(set) var link: URL?

    // Salvar
    var title = ""
    var note = ""
    private(set) var suggestion: Suggestion?
    private(set) var removedTags: Set<String> = []
    private(set) var duplicate: Bookmark?
    private(set) var saving = Saving.idle

    // Procurar
    private(set) var results: [Bookmark] = []
    private(set) var hasSearched = false
    private(set) var isThinking = false
    private(set) var removal = Removal.idle

    // Ajustes
    var showsSettings = false
    var tokenDraft = ""
    private(set) var connection = Connection.none
    private(set) var library: [Bookmark] = []
    private(set) var iconUpdate = Batch.idle
    private(set) var previewUpdate = Batch.idle
    private(set) var focusRequest = 0
    /// Resultado sob o mouse, para mostrar a prévia.
    var hovered: Bookmark?
    let icons = IconStore()
    let previews = PreviewStore()
    private(set) var localModel: LocalModel?
    private(set) var opensAtLogin = false

    private let assistant = Assistant()
    private var token: String? { didSet { previews.client = token.map { NotionClient(token: $0) } } }
    private var source: NotionClient.Source?
    private var suggestionTask: Task<Suggestion, Never>?
    private var pageTask: Task<PageInfo, Never>?
    private var searchTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var refreshedAt = Date.distantPast
    private var triedOllama = false
    private var removalTask: Task<Bool, Never>?
    /// Excluídos nesta sessão: uma leitura do Notion que já estava em andamento não pode trazê-los de volta.
    private var removedIDs: Set<String> = []

    /// true enquanto as Chaves do macOS não respondem, para não pedir a conexão de novo à toa.
    private var isReadingToken = false
    var onNeedsConnection: (() -> Void)?
    var isConnected: Bool { token != nil || isReadingToken }
    var visibleTags: [String] { (suggestion?.tags ?? []).filter { !removedTags.contains($0) } }
    static let openLimit = 5

    init() {
        #if DEBUG
        pictures = Demo.isActive ? PictureModel(folder: Demo.pictures, port: 47331) : PictureModel()
        #else
        pictures = PictureModel()
        #endif
    }

    // MARK: Início

    func start() {
        previews.onNewCover = { [weak self] id, cover in
            guard let self, let index = library.firstIndex(where: { $0.id == id }) else { return }
            library[index].cover = cover
            if let shown = results.firstIndex(where: { $0.id == id }) { results[shown].cover = cover }
            if let source { LibraryCache.save(source: source, bookmarks: library) }
        }
        #if DEBUG
        if Demo.apply(to: self) { return }
        #endif
        pictures.start()
        if let cache = LibraryCache.load() {
            library = cache.bookmarks
            source = cache.source
        }
        isReadingToken = true
        Task {
            let saved = await TokenStore.load()
            isReadingToken = false
            if token == nil { token = saved }
            if token != nil { connection = .ready; refresh() } else { onNeedsConnection?() }
        }
    }

    func panelOpened() {
        focusRequest += 1
        findModel()
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if case .saved = saving { clear() }
        removal = .idle
        pictures.panelOpened()
        if Date.now.timeIntervalSince(refreshedAt) > 300 { refresh() }
    }

    /// Procura um modelo local; se o Ollama estiver instalado mas fechado, abre sem mostrar janela.
    private func findModel() {
        Task {
            localModel = await LocalModel.find()
            guard localModel == nil, !triedOllama,
                  let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") else { return }
            triedOllama = true
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
            try? await Task.sleep(for: .seconds(4))
            localModel = await LocalModel.find()
        }
    }

    func clear() {
        input = ""
        hovered = nil
        if saving != .saving { saving = .idle }
    }

    // MARK: Entrada

    private func inputChanged() {
        searchTask?.cancel()
        isThinking = false
        removal = .idle
        pictures.search(mode == .images ? input : "")
        let newLink = mode == .links ? Link.parse(input) : nil
        if newLink == nil || newLink != link {
            suggestionTask?.cancel()
            suggestionTask = nil
            pageTask?.cancel()
            pageTask = nil
            suggestion = nil
            title = ""
            note = ""
            removedTags = []
            duplicate = nil
        }
        if saving != .saving { saving = .idle }
        if let newLink {
            results = []
            hasSearched = false
            if newLink != link { read(newLink) }
        } else if mode == .links {
            search()
        } else {
            results = []
            hasSearched = false
        }
        link = newLink
    }

    private func read(_ url: URL) {
        duplicate = library.first { Link.key($0.link) == Link.key(url) }
        let pageTask = Task {
            // Espera a digitação parar antes de abrir a página.
            try? await Task.sleep(for: .milliseconds(300))
            return Task.isCancelled ? PageInfo(url: url) : await PageReader().read(url)
        }
        self.pageTask = pageTask
        let task = Task { [assistant, library, source] in
            let page = await pageTask.value
            guard !Task.isCancelled else { return Suggestion(name: page.shortName, description: page.description, tags: [], icon: page.icon) }
            return await assistant.suggest(for: page, tags: source?.tags ?? [], library: library)
        }
        suggestionTask = task
        Task {
            let value = await task.value
            if !task.isCancelled, link == url { suggestion = value }
        }
    }

    func save(_ content: ImageContent) {
        mode = .images
        input = ""
        pictures.save(content)
    }

    func submit() {
        if mode == .images {
            if let pictureLink { input = ""; pictures.save(link: pictureLink) }
            return
        }
        if link != nil { save() } else { search(immediately: true) }
    }

    // MARK: Salvar

    func toggle(tag: String) {
        if removedTags.remove(tag) == nil { removedTags.insert(tag) }
    }

    func save() {
        guard let link, let token, saving != .saving, let pending = suggestionTask, let page = pageTask else { return }
        if case .saved = saving { return }
        saving = .saving
        // A partir daqui o salvamento não depende mais do campo: dá para limpar ou fechar o painel.
        suggestionTask = nil
        pageTask = nil
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let removed = removedTags
        let known = source?.tags ?? []
        Task { [assistant, library] in
            var final: Suggestion
            if note.isEmpty {
                final = await pending.value
            } else {
                // Com anotação, a IA escreve de novo juntando o que a pessoa disse com o que a página informa.
                pending.cancel()
                final = await assistant.suggest(for: await page.value, note: note, tags: known, library: library)
            }
            if !title.isEmpty { final.name = title }
            final.tags.removeAll { removed.contains($0) }
            do {
                let client = NotionClient(token: token)
                let source = if let source { source } else { try await client.source() }
                let bookmark = try await client.save(final, link: link, in: source)
                self.source = source
                self.library.insert(bookmark, at: 0)
                LibraryCache.save(source: source, bookmarks: self.library)
                previews.prefetch([bookmark])
                saving = self.link == link ? .saved(bookmark) : .idle
            } catch {
                // Se a pessoa já limpou o campo, devolve o link para ela não perder nada.
                if input.isEmpty { input = link.absoluteString }
                if self.link == link {
                    self.title = title
                    self.note = note
                    if suggestionTask == nil { suggestionTask = pending; pageTask = page }
                }
                saving = .failed(self.link == link ? error.localizedDescription
                                 : "Não salvei \(link.absoluteString). \(error.localizedDescription)")
            }
        }
    }

    // MARK: Procurar

    private func search(immediately: Bool = false) {
        searchTask?.cancel()
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            results = []
            hasSearched = false
            isThinking = false
            return
        }
        searchTask = Task { [assistant, library] in
            if !immediately { try? await Task.sleep(for: .milliseconds(180)) }
            guard !Task.isCancelled else { return }
            let quick = await assistant.quickSearch(query, in: library)
            guard !Task.isCancelled else { return }
            results = quick.filter { !removedIDs.contains($0.id) }
            hasSearched = true
            previews.prefetch(Array(quick.prefix(4)))
            guard localModel != nil else { return }
            if !immediately { try? await Task.sleep(for: .milliseconds(600)) }
            guard !Task.isCancelled else { return }
            isThinking = true
            let smart = await assistant.smartSearch(query, in: library)
            guard !Task.isCancelled else { return }
            isThinking = false
            if let smart, !smart.isEmpty { results = smart.filter { !removedIDs.contains($0.id) } }
        }
    }

    func open(_ bookmark: Bookmark) { NSWorkspace.shared.open(bookmark.link) }

    func openAll() {
        for bookmark in results.prefix(Self.openLimit) { open(bookmark) }
    }

    // MARK: Excluir

    /// Some da lista na hora e vai para a lixeira do Notion. Se o Notion recusar, o link volta.
    func remove(_ bookmark: Bookmark) {
        guard let token, let index = library.firstIndex(where: { $0.id == bookmark.id }) else { return }
        let place = results.firstIndex { $0.id == bookmark.id }
        hovered = nil
        removedIDs.insert(bookmark.id)
        library.remove(at: index)
        results.removeAll { $0.id == bookmark.id }
        removal = .removed(bookmark)
        saveCache()
        removalTask = Task {
            do {
                try await NotionClient(token: token).setTrashed(true, bookmark)
                return true
            } catch {
                putBack(bookmark, library: index, results: place)
                removal = .failed("Não excluí “\(bookmark.name)”. \(error.localizedDescription)")
                return false
            }
        }
    }

    func undoRemoval() {
        guard case .removed(let bookmark) = removal, let token, let task = removalTask else { return }
        removal = .idle
        Task {
            // Espera a exclusão terminar, para os dois pedidos não chegarem trocados.
            guard await task.value else { return }
            do {
                try await NotionClient(token: token).setTrashed(false, bookmark)
                putBack(bookmark, library: 0, results: 0)
            } catch {
                removal = .failed("Não consegui desfazer. “\(bookmark.name)” está na lixeira do Notion.")
            }
        }
    }

    private func putBack(_ bookmark: Bookmark, library index: Int, results place: Int?) {
        removedIDs.remove(bookmark.id)
        if !library.contains(where: { $0.id == bookmark.id }) { library.insert(bookmark, at: min(index, library.count)) }
        if let place, hasSearched, !results.contains(where: { $0.id == bookmark.id }) {
            results.insert(bookmark, at: min(place, results.count))
        }
        saveCache()
    }

    private func saveCache() {
        if let source { LibraryCache.save(source: source, bookmarks: library) }
    }

    // MARK: Conexão

    func connect() {
        let draft = tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty, connection != .connecting else { return }
        connection = .connecting
        Task {
            do {
                let client = NotionClient(token: draft)
                let source = try await client.source()
                let bookmarks = try await client.bookmarks(in: source)
                guard TokenStore.save(draft) else {
                    connection = .failed("Não consegui guardar a chave nas Chaves do macOS.")
                    return
                }
                token = draft
                tokenDraft = ""
                self.source = source
                library = bookmarks
                refreshedAt = .now
                LibraryCache.save(source: source, bookmarks: bookmarks)
                connection = .ready
                showsSettings = false
                focusRequest += 1
            } catch {
                connection = .failed(error.localizedDescription)
            }
        }
    }

    func disconnect() {
        TokenStore.delete()
        LibraryCache.delete()
        token = nil
        source = nil
        library = []
        connection = .none
        showsSettings = false
        clear()
    }

    private func refresh() {
        guard let token, refreshTask == nil else { return }
        refreshTask = Task {
            defer { refreshTask = nil }
            do {
                let client = NotionClient(token: token)
                let source = try await client.source(id: self.source?.id)
                let bookmarks = try await client.bookmarks(in: source).filter { !removedIDs.contains($0.id) }
                guard self.token == token else { return }
                self.source = source
                // Preserva o que foi salvo enquanto a lista era baixada.
                let ids = Set(bookmarks.map(\.id))
                let justSaved: [Bookmark] = if case .saved(let new) = saving, !ids.contains(new.id) { [new] } else { [] }
                let oldCovers = Dictionary(library.map { ($0.id, $0.coverKey) }, uniquingKeysWith: { first, _ in first })
                for bookmark in bookmarks where oldCovers[bookmark.id] != bookmark.coverKey { previews.forget(bookmark.id) }
                library = justSaved + bookmarks
                refreshedAt = .now
                connection = .ready
                LibraryCache.save(source: source, bookmarks: library)
            } catch NotionError.offline {
                // Sem internet, a busca continua com a cópia local.
            } catch {
                connection = .failed(error.localizedDescription)
            }
        }
    }

    /// Busca o favicon dos links que ainda não têm e coloca como ícone da página no Notion, quatro por vez.
    func findMissingIcons() {
        if case .running = iconUpdate { return }
        guard let token else { return }
        let client = NotionClient(token: token)
        let pages = library.filter { $0.icon == nil }
        iconUpdate = .running(done: 0, total: pages.count)
        Task {
            var updated = 0, missing = 0, done = 0
            do {
                try await withThrowingTaskGroup(of: (String, URL?).self) { group in
                    var queue = pages.makeIterator()
                    func addNext() {
                        guard let bookmark = queue.next() else { return }
                        group.addTask {
                            guard let icon = await PageReader().read(bookmark.link).icon else { return (bookmark.id, nil) }
                            do {
                                try await client.setIcon(icon, of: bookmark)
                                return (bookmark.id, icon)
                            } catch NotionError.other, NotionError.notShared {
                                return (bookmark.id, nil)  // Só esta página recusou; segue com as outras.
                            }
                        }
                    }
                    for _ in 0..<4 { addNext() }
                    while let (id, icon) = try await group.next() {
                        done += 1
                        if let icon {
                            updated += 1
                            if let index = library.firstIndex(where: { $0.id == id }) { library[index].icon = icon }
                        } else {
                            missing += 1
                        }
                        iconUpdate = .running(done: done, total: pages.count)
                        addNext()
                    }
                }
                iconUpdate = .finished(updated: updated, missing: missing)
            } catch {
                iconUpdate = .failed(error.localizedDescription)
            }
            if self.token == token, let source { LibraryCache.save(source: source, bookmarks: library) }
        }
    }

    /// Tira e guarda no Notion o print de cada link que ainda não tem capa, dois por vez. Dá para parar e continuar depois.
    func savePreviews() {
        if case .running = previewUpdate { return }
        let pages = library.filter { $0.cover == nil }
        guard !pages.isEmpty else {
            previewUpdate = .finished(updated: library.count, missing: 0)
            return
        }
        previewUpdate = .running(done: 0, total: pages.count)
        Task {
            var queue = pages.makeIterator()
            var done = 0
            let workers = (0..<2).map { _ in
                Task {
                    while token != nil, let bookmark = queue.next() {
                        await previews.load(bookmark, retake: false)
                        done += 1
                        previewUpdate = .running(done: done, total: pages.count)
                    }
                }
            }
            for worker in workers { await worker.value }
            let missing = library.count { $0.cover == nil }
            previewUpdate = .finished(updated: library.count - missing, missing: missing)
        }
    }

    func retakePreview(_ bookmark: Bookmark) {
        Task { await previews.load(bookmark, retake: true) }
    }

    func setOpensAtLogin(_ enabled: Bool) {
        try? enabled ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    #if DEBUG
    func loadDemo(library: [Bookmark], tags: [String]) {
        self.library = library
        source = .init(id: "demo", tags: tags)
        token = "demo"
        previews.client = nil
        connection = .ready
        refreshedAt = .distantFuture
        localModel = .ollama("gemma")
    }
    func showDemoRemoved(_ bookmark: Bookmark) {
        results.removeAll { $0.id == bookmark.id }
        removal = .removed(bookmark)
    }
    func showDemoSaved(_ bookmark: Bookmark) { saving = .saved(bookmark) }
    #endif
}

/// Cópia local da lista, para a busca abrir instantânea e funcionar offline.
enum LibraryCache {
    struct Content: Codable { var source: NotionClient.Source; var bookmarks: [Bookmark] }
    private static let file = URL.applicationSupportDirectory.appending(path: "Kodama/library.json")

    static func load() -> Content? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Content.self, from: $0) }
    }

    static func save(source: NotionClient.Source, bookmarks: [Bookmark]) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(Content(source: source, bookmarks: bookmarks)).write(to: file, options: .atomic)
    }

    static func delete() { try? FileManager.default.removeItem(at: file) }
}
