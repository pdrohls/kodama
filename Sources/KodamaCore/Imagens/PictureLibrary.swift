import Foundation

/// A biblioteca de imagens: uma pasta comum no Mac, com `imagens` (os arquivos) e `dados` (um JSON por imagem).
public actor PictureLibrary {
    public enum Failure: LocalizedError {
        case notAnImage, notFound
        public var errorDescription: String? {
            switch self {
            case .notAnImage: "Este arquivo não é uma imagem que o Kodama consegue abrir."
            case .notFound: "Não encontrei esta imagem."
            }
        }
    }

    public struct Edit: Codable, Sendable {
        public var title: String?
        public var description: String?
        public var note: String?
        public var tags: [String]?
        public var favorite: Bool?
        public init(title: String? = nil, description: String? = nil, note: String? = nil, tags: [String]? = nil, favorite: Bool? = nil) {
            self.title = title
            self.description = description
            self.note = note
            self.tags = tags
            self.favorite = favorite
        }
    }

    public nonisolated let folder: URL
    nonisolated let cache: URL
    private let assistant: Assistant
    private let describes: Bool
    private var items: [String: Picture] = [:]
    private var prints: [String: [Float]] = [:]
    /// Muda a cada alteração, para as telas saberem quando atualizar.
    public private(set) var revision = 1
    private var analysis: Task<Void, Never>?
    private var failed: Set<String> = []
    private var onChange: (@Sendable () -> Void)?
    static let trashDays = 30.0

    public init(folder: URL, cache: URL = URL.cachesDirectory.appending(path: "Kodama/imagens"), assistant: Assistant = Assistant(), describes: Bool = true) {
        self.folder = folder
        self.cache = cache
        self.assistant = assistant
        self.describes = describes
        for url in [folder.appending(path: "imagens"), folder.appending(path: "dados"), cache] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder.appending(path: "dados"), includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let picture = Self.decode(data) { items[picture.id] = picture }
        }
    }

    public func observe(_ action: @escaping @Sendable () -> Void) { onChange = action }

    // MARK: Ler

    public var pictures: [Picture] {
        items.values.filter { $0.deleted == nil }.sorted { ($0.added, $0.id) > ($1.added, $1.id) }
    }

    var everything: [Picture] { Array(items.values) }
    public func picture(_ id: String) -> Picture? { items[id] }
    public var themes: [String] { Theme.all(with: pictures.flatMap(\.tags)) }
    public var pendingCount: Int { items.values.count { $0.deleted == nil && !$0.analyzed && !failed.contains($0.id) } }

    public nonisolated func imageURL(_ picture: Picture) -> URL { folder.appending(path: "imagens/\(picture.file)") }
    nonisolated func recordURL(_ id: String) -> URL { folder.appending(path: "dados/\(id).json") }

    /// Miniatura em arquivo, criada na primeira vez.
    public nonisolated func thumbnail(_ picture: Picture, side: Int) async -> URL? {
        for ext in ["jpg", "png"] {
            let ready = cache.appending(path: "\(picture.id)-\(side).\(ext)")
            if FileManager.default.fileExists(atPath: ready.path) { return ready }
        }
        guard let data = try? Data(contentsOf: imageURL(picture)), let small = ImageTools.thumbnail(data, side: side) else { return nil }
        let url = cache.appending(path: "\(picture.id)-\(side).\(small.ext)")
        try? small.data.write(to: url, options: .atomic)
        return url
    }

    public func search(_ query: String) async -> [Picture] {
        let all = pictures
        let order = await assistant.quickSearch(query, in: all.map(\.searchable)).map(\.id)
        return order.compactMap { items[$0] }.filter { $0.deleted == nil }
    }

    /// Parecidas na aparência, com um empurrão para quem tem o mesmo conjunto, tema ou cor.
    public func similar(to id: String, limit: Int = 24) async -> [Picture] {
        guard let picture = items[id], let base = await featurePrint(picture) else { return [] }
        var scored: [(Picture, Float)] = []
        for other in pictures where other.id != id {
            guard let vector = await featurePrint(other) else { continue }
            var score = zip(base, vector).reduce(Float(0)) { $0 + $1.0 * $1.1 }
            if let group = picture.group, group == other.group { score += 0.3 }
            let tags = Set(picture.tags).intersection(other.tags).count
            score += min(Float(tags) * 0.12, 0.24)
            if !Set(picture.objects.map(Text.fold)).isDisjoint(with: other.objects.map(Text.fold)) { score += 0.12 }
            if let color = picture.colors.first, color == other.colors.first { score += 0.06 }
            scored.append((other, score))
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    private func featurePrint(_ picture: Picture) async -> [Float]? {
        if let ready = prints[picture.id] { return ready }
        let file = cache.appending(path: "\(picture.id).semelhanca")
        if let data = try? Data(contentsOf: file), !data.isEmpty {
            let vector = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            prints[picture.id] = vector
            return vector
        }
        let url = imageURL(picture)
        let vector = await Task.detached { (try? Data(contentsOf: url)).flatMap(ImageTools.featurePrint) }.value
        if let vector {
            prints[picture.id] = vector
            try? vector.withUnsafeBytes { Data($0) }.write(to: file, options: .atomic)
        }
        return vector
    }

    // MARK: Mudar

    /// Devolve a imagem que já existia se o arquivo for o mesmo.
    @discardableResult
    public func add(_ data: Data, note: String = "", source: URL? = nil, group: String? = nil) async throws -> Picture {
        let hash = ImageTools.sha256(data)
        if var same = items.values.first(where: { $0.hash == hash }) {
            if same.deleted != nil { same.deleted = nil; try store(same) }
            return same
        }
        guard let (ready, colors) = await Task.detached(operation: {
            ImageTools.prepare(data).map { ($0, ImageTools.colors(of: $0.data)) }
        }).value else { throw Failure.notAnImage }
        // Outra cópia pode ter entrado enquanto esta era preparada.
        if let same = items.values.first(where: { $0.hash == hash && $0.deleted == nil }) { return same }
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
        var picture = Picture(id: id, file: "\(id).\(ready.ext)", width: ready.width, height: ready.height)
        picture.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        picture.source = source
        picture.group = group
        picture.colors = colors
        picture.hash = hash
        try ready.data.write(to: imageURL(picture), options: .atomic)
        try store(picture)
        analyzePending()
        return picture
    }

    @discardableResult
    public func edit(_ id: String, _ edit: Edit) throws -> Picture {
        guard var picture = items[id] else { throw Failure.notFound }
        if let title = edit.title { picture.title = Text.clean(title) }
        if let description = edit.description { picture.description = description.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let note = edit.note { picture.note = note.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let tags = edit.tags {
            var clean: [String] = []
            for tag in tags.compactMap({ Theme.normalize($0, known: themes) }) where !clean.contains(tag) { clean.append(tag) }
            picture.tags = clean
        }
        if let favorite = edit.favorite { picture.favorite = favorite }
        try store(picture)
        return picture
    }

    public func setGroup(_ ids: [String], together: Bool) throws {
        let group = together && ids.count > 1 ? String(UUID().uuidString.prefix(8)).lowercased() : nil
        for id in ids {
            guard var picture = items[id] else { continue }
            picture.group = group
            try store(picture)
        }
    }

    /// Vai para a lixeira do Kodama, de onde dá para voltar por 30 dias.
    public func setDeleted(_ deleted: Bool, _ id: String) throws {
        guard var picture = items[id] else { throw Failure.notFound }
        picture.deleted = deleted ? .now : nil
        try store(picture)
    }

    private func store(_ picture: Picture) throws {
        var picture = picture
        picture.modified = .now
        try Self.encode(picture).write(to: recordURL(picture.id), options: .atomic)
        items[picture.id] = picture
        changed()
    }

    private func changed() {
        revision += 1
        onChange?()
    }

    // MARK: Sincronização

    static func encode(_ picture: Picture) throws -> Data {
        let encoder = JSONEncoder()
        // Milissegundos inteiros: o mesmo registro gera sempre os mesmos bytes, e a sincronização compara por eles.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Int64((date.timeIntervalSince1970 * 1000).rounded()))
        }
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(picture)
    }

    static func decode(_ data: Data) -> Picture? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let picture = try? decoder.decode(Picture.self, from: data),
              // Os nomes viram caminhos de arquivo; só passa o que o próprio Kodama criaria.
              picture.id.range(of: "^[a-z0-9]{8,40}$", options: .regularExpression) != nil,
              picture.file.range(of: "^\(picture.id)\\.(jpg|png|gif|webp)$", options: .regularExpression) != nil else { return nil }
        return picture
    }

    /// Recebe uma imagem que veio de outro Mac, sem mudar a data de modificação.
    func receive(_ picture: Picture, record: Data, image: Data?) throws {
        if let image { try image.write(to: imageURL(picture), options: .atomic) }
        try record.write(to: recordURL(picture.id), options: .atomic)
        items[picture.id] = picture
        changed()
    }

    nonisolated static func isExpired(_ picture: Picture, now: Date = .now) -> Bool {
        picture.deleted.map { now.timeIntervalSince($0) > trashDays * 86400 } ?? false
    }

    /// Apaga de vez o que passou dos 30 dias na lixeira.
    func purge(_ picture: Picture) {
        guard Self.isExpired(picture) else { return }
        try? FileManager.default.removeItem(at: imageURL(picture))
        try? FileManager.default.removeItem(at: recordURL(picture.id))
        items[picture.id] = nil
        changed()
    }

    // MARK: IA

    /// Uma por vez, para não ocupar o Mac. O que ficar sem ler é tentado de novo na próxima vez que o app abrir.
    public func analyzePending() {
        guard describes, analysis == nil else { return }
        analysis = Task {
            while let next = pictures.last(where: { !$0.analyzed && !failed.contains($0.id) }) {
                let url = imageURL(next)
                let image = await Task.detached { (try? Data(contentsOf: url)).flatMap(ImageTools.forModel) }.value
                guard let image, let read = await assistant.describe(image, note: next.note, themes: themes) else {
                    failed.insert(next.id)
                    changed()
                    continue
                }
                guard var picture = items[next.id], picture.deleted == nil else { continue }
                // O que a pessoa preencheu enquanto isso vale mais.
                if picture.title.isEmpty { picture.title = read.title }
                if picture.description.isEmpty { picture.description = read.description }
                if picture.tags.isEmpty { picture.tags = read.tags }
                picture.objects = read.objects
                picture.analyzed = true
                try? store(picture)
            }
            analysis = nil
        }
    }

    public func retryAnalysis(_ id: String? = nil) throws {
        if let id {
            guard var picture = items[id] else { throw Failure.notFound }
            picture.title = ""
            picture.description = ""
            picture.tags = []
            picture.analyzed = false
            try store(picture)
        }
        failed = []
        analyzePending()
    }

    func waitForAnalysis() async { await analysis?.value }
}
