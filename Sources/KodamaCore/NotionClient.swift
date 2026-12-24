import Foundation

public enum NotionError: LocalizedError, Equatable {
    case invalidToken, notShared, offline, missingProperty(String), other(String)

    public var errorDescription: String? {
        switch self {
        case .invalidToken: "O Notion não aceitou a chave. Confira se copiou inteira."
        case .notShared: "A chave funciona, mas não encontrei a base de links. Libere a página dela na aba de acesso da conexão."
        case .offline: "Sem conexão com o Notion. Tente de novo."
        case .missingProperty(let name): "Falta a propriedade “\(name)” na sua base, ou ela é de outro tipo."
        case .other(let message): "O Notion recusou: \(message)"
        }
    }
}

public struct NotionClient: Sendable {
    public struct Source: Codable, Sendable {
        public var id: String
        public var tags: [String]
        public init(id: String, tags: [String]) { self.id = id; self.tags = tags }
    }

    /// Propriedades que a base precisa ter, com o tipo de cada uma.
    static let schema = [("Nome", "title"), ("Description", "rich_text"), ("Tags", "multi_select"), ("URL", "url"), ("Ano", "select")]
    /// Tags com grafia antiga que têm uma versão correta na mesma base.
    static let misspelled = ["Ilustration": "Illustration", "Portifolio": "Portfolio"]

    let token: String
    let session: URLSession

    public init(token: String, session: URLSession = .shared) {
        self.token = token
        self.session = session
    }

    /// Encontra a base de links. Com um id já conhecido, vai direto nela; senão, procura entre as que a chave enxerga.
    public func source(id: String? = nil) async throws -> Source {
        if let id { return try Self.source(from: try await call("GET", "data_sources/\(id)")) }
        var closest: NotionError?
        var cursor: String?
        repeat {
            var body: [String: Any] = ["filter": ["property": "object", "value": "data_source"], "page_size": 100]
            if let cursor { body["start_cursor"] = cursor }
            let page = try await call("POST", "search", body)
            for candidate in page["results"] as? [[String: Any]] ?? [] {
                do { return try Self.source(from: candidate) }
                catch let error as NotionError {
                    // Uma base com campo URL provavelmente é a certa, só que incompleta: vale dizer o que falta.
                    if Self.type(of: "URL", in: candidate) == "url" { closest = error }
                }
            }
            cursor = page["has_more"] as? Bool == true ? page["next_cursor"] as? String : nil
        } while cursor != nil
        throw closest ?? .notShared
    }

    private static func type(of property: String, in source: [String: Any]) -> String? {
        (source["properties"] as? [String: [String: Any]])?[property]?["type"] as? String
    }

    static func source(from json: [String: Any]) throws -> Source {
        guard let id = json["id"] as? String else { throw NotionError.notShared }
        for (name, type) in schema where Self.type(of: name, in: json) != type { throw NotionError.missingProperty(name) }
        let tags = (json["properties"] as? [String: [String: Any]])?["Tags"]?["multi_select"] as? [String: Any]
        let names = (tags?["options"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return Source(id: id, tags: names.filter { name in Self.misspelled[name].map { !names.contains($0) } ?? true })
    }

    public func bookmarks(in source: Source) async throws -> [Bookmark] {
        var all: [Bookmark] = []
        var cursor: String?
        repeat {
            var body: [String: Any] = ["page_size": 100]
            if let cursor { body["start_cursor"] = cursor }
            let page = try await call("POST", "data_sources/\(source.id)/query", body)
            all += (page["results"] as? [[String: Any]] ?? []).compactMap(Self.bookmark)
            cursor = page["has_more"] as? Bool == true ? page["next_cursor"] as? String : nil
        } while cursor != nil
        return all
    }

    public func save(_ suggestion: Suggestion, link: URL, in source: Source, date: Date = .now) async throws -> Bookmark {
        var body = Self.pageBody(suggestion, link: link, sourceID: source.id, date: date)
        let page: [String: Any]
        do {
            page = try await call("POST", "pages", body)
        } catch NotionError.other where suggestion.icon != nil {
            // Alguns sites têm ícone em formato que o Notion não aceita; o link importa mais.
            body["icon"] = ["type": "emoji", "emoji": "🔖"]
            page = try await call("POST", "pages", body)
        }
        guard let bookmark = Self.bookmark(page) else { throw NotionError.other("resposta inesperada ao salvar") }
        return bookmark
    }

    /// Troca só o ícone da página; o resto do conteúdo não é tocado.
    public func setIcon(_ icon: URL, of bookmark: Bookmark) async throws {
        _ = try await call("PATCH", "pages/\(bookmark.id)", ["icon": ["type": "external", "external": ["url": icon.absoluteString]]])
    }

    /// Manda a página para a lixeira do Notion, ou traz de volta. Nada é apagado de vez por aqui.
    public func setTrashed(_ trashed: Bool, _ bookmark: Bookmark) async throws {
        let page = try await call("PATCH", "pages/\(bookmark.id)", ["in_trash": trashed])
        guard page["in_trash"] as? Bool == trashed else { throw NotionError.other("a página não mudou de lugar") }
    }

    /// Lê a página de novo para obter um endereço de capa que ainda não expirou.
    public func currentCover(of bookmark: Bookmark) async throws -> URL? {
        Self.fileURL(try await call("GET", "pages/\(bookmark.id)")["cover"])
    }

    /// Envia a imagem para o Notion e a coloca como capa. Devolve o endereço novo.
    public func setCover(_ jpeg: Data, of bookmark: Bookmark) async throws -> URL? {
        let upload = try await call("POST", "file_uploads", [
            "mode": "single_part", "filename": "previa.jpg", "content_type": "image/jpeg",
        ])
        guard let id = upload["id"] as? String else { throw NotionError.other("envio da imagem não iniciado") }
        let boundary = "kodama-\(UUID().uuidString)"
        var form = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"previa.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        form.append(jpeg)
        form.append(Data("\r\n--\(boundary)--\r\n".utf8))
        _ = try await send("POST", "file_uploads/\(id)/send", form, type: "multipart/form-data; boundary=\(boundary)")
        let page = try await call("PATCH", "pages/\(bookmark.id)", [
            "cover": ["type": "file_upload", "file_upload": ["id": id]],
        ])
        return Self.fileURL(page["cover"])
    }

    private static func fileURL(_ value: Any?) -> URL? {
        let info = value as? [String: Any]
        let file = (info?["external"] ?? info?["file"]) as? [String: Any]
        return (file?["url"] as? String).flatMap(URL.init(string:))
    }

    static func pageBody(_ suggestion: Suggestion, link: URL, sourceID: String, date: Date) -> [String: Any] {
        func text(_ value: String) -> [[String: Any]] {
            value.isEmpty ? [] : [["type": "text", "text": ["content": String(value.prefix(1900))]]]
        }
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        let icon: [String: Any] = suggestion.icon.map { ["type": "external", "external": ["url": $0.absoluteString]] }
            ?? ["type": "emoji", "emoji": "🔖"]
        return [
            "parent": ["type": "data_source_id", "data_source_id": sourceID],
            "icon": icon,
            "properties": [
                "Nome": ["title": text(suggestion.name)],
                "Description": ["rich_text": text(suggestion.description)],
                "Tags": ["multi_select": suggestion.tags.map { ["name": $0] }],
                "URL": ["url": link.absoluteString],
                "Ano": ["select": ["name": String(year)]],
            ],
        ]
    }

    static func bookmark(_ page: [String: Any]) -> Bookmark? {
        guard let id = page["id"] as? String,
              let properties = page["properties"] as? [String: [String: Any]],
              let address = properties["URL"]?["url"] as? String,
              let link = Link.parse(address) else { return nil }
        func text(_ value: Any?) -> String {
            (value as? [[String: Any]] ?? []).compactMap { $0["plain_text"] as? String }.joined()
        }
        let tags = (properties["Tags"]?["multi_select"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let name = text(properties["Nome"]?["title"])
        return Bookmark(
            id: id, name: name.isEmpty ? Link.domain(link) : name,
            description: text(properties["Description"]?["rich_text"]),
            tags: tags, link: link, notionURL: (page["url"] as? String).flatMap(URL.init(string:)),
            icon: fileURL(page["icon"]), cover: fileURL(page["cover"]))
    }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        try await send(method, path, try body.map { try JSONSerialization.data(withJSONObject: $0) }, type: "application/json")
    }

    private func send(_ method: String, _ path: String, _ body: Data?, type: String) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://api.notion.com/v1/\(path)")!, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2025-09-03", forHTTPHeaderField: "Notion-Version")
        if let body {
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        for attempt in 0..<3 {
            let data: Data, response: URLResponse
            do { (data, response) = try await session.data(for: request) }
            catch is CancellationError { throw CancellationError() }
            catch { throw NotionError.offline }
            let http = response as? HTTPURLResponse
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            switch http?.statusCode ?? 0 {
            case 200..<300: return json
            case 401: throw NotionError.invalidToken
            case 403, 404: throw NotionError.notShared
            case 429 where attempt < 2:
                let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1
                try await Task.sleep(for: .seconds(min(wait, 10)))
            default: throw NotionError.other(json["message"] as? String ?? "erro \(http?.statusCode ?? 0)")
            }
        }
        throw NotionError.offline
    }
}
