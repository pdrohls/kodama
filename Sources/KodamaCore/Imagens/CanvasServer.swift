import Foundation
import Network

/// Mostra o canvas no navegador deste Mac. Só atende o próprio Mac, e só quem abriu pelo Kodama.
public final class CanvasServer: Sendable {
    public static let defaultPort: UInt16 = 47321
    private let library: PictureLibrary
    private let pages: URL
    private let key: String
    private let port: UInt16
    private let listener: NWListener
    private let queue = DispatchQueue(label: "kodama.canvas")

    /// `key` fica em um cookie do navegador; sem ela, outro site aberto não consegue ler as imagens.
    public init(library: PictureLibrary, pages: URL, key: String, port: UInt16 = CanvasServer.defaultPort) throws {
        self.library = library
        self.pages = pages
        self.key = key
        self.port = port
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        listener = try NWListener(using: parameters)
    }

    /// Espera a porta abrir de verdade; se outro programa estiver usando, dá erro.
    public func start() async throws {
        listener.newConnectionHandler = { [self] connection in
            connection.start(queue: queue)
            Task { await serve(connection) }
        }
        let (states, feed) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { feed.yield($0) }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready: return
            case .failed(let error), .waiting(let error): listener.cancel(); throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
    }

    public func stop() { listener.cancel() }

    public func address(showing id: String? = nil) -> URL {
        URL(string: "http://127.0.0.1:\(port)/abrir?k=\(key)" + (id.map { "&id=\($0)" } ?? ""))!
    }

    // MARK: HTTP

    struct Request: Sendable {
        var method: String, path: String, query: [String: String], headers: [String: String], body: Data
    }

    struct Response: Sendable {
        var status = 200
        var type = "application/json; charset=utf-8"
        var headers: [String: String] = [:]
        var body = Data()
        static func json(_ value: some Encodable, status: Int = 200) -> Response {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            return Response(status: status, body: (try? encoder.encode(value)) ?? Data())
        }
        static func error(_ status: Int, _ message: String) -> Response { json(["erro": message], status: status) }
    }

    private static let bodyLimit = 80_000_000

    private func serve(_ connection: NWConnection) async {
        let response: Response = if let request = await Self.read(connection) { await answer(request) } else { .error(400, "Pedido inválido.") }
        var head = "HTTP/1.1 \(response.status) \(response.status < 400 ? "OK" : "Erro")\r\nContent-Type: \(response.type)\r\nContent-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\n"
        head += "Content-Security-Policy: default-src 'self'; img-src 'self' blob:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'\r\n"
        if response.headers["Cache-Control"] == nil { head += "Cache-Control: no-store\r\n" }
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        connection.send(content: Data((head + "\r\n").utf8) + response.body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    private static func read(_ connection: NWConnection) async -> Request? {
        var buffer = Data()
        var head: (request: Request, length: Int, start: Int)?
        while true {
            if head == nil, let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                guard let parsed = parse(String(decoding: buffer[..<end.lowerBound], as: UTF8.self)) else { return nil }
                let length = Int(parsed.headers["content-length"] ?? "0") ?? -1
                guard (0...bodyLimit).contains(length) else { return nil }
                head = (parsed, length, end.upperBound)
            }
            if var head, buffer.count - head.start >= head.length {
                head.request.body = Data(buffer[head.start..<(head.start + head.length)])
                return head.request
            }
            if head == nil, buffer.count > 64_000 { return nil }
            let chunk: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, error in
                    continuation.resume(returning: error == nil ? data : nil)
                }
            }
            guard let chunk, !chunk.isEmpty else { return nil }
            buffer.append(chunk)
        }
    }

    static func parse(_ text: String) -> Request? {
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, let parts = URLComponents(string: String(first[1])) else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        return Request(method: String(first[0]), path: parts.path, query: query, headers: headers, body: Data())
    }

    // MARK: Rotas

    struct Listing: Encodable { var revisao: Int; var pendentes: Int; var temas: [String]; var imagens: [Picture]? }
    struct Order: Encodable { var ids: [String] }
    struct Added: Encodable { var ids: [String] }
    struct GroupOrder: Decodable { var ids: [String]; var juntas: Bool }
    struct LinkOrder: Decodable { var url: String }

    func answer(_ request: Request) async -> Response {
        // Outro site pode apontar um domínio para 127.0.0.1; o nome pedido denuncia isso.
        guard ["127.0.0.1:\(port)", "localhost:\(port)"].contains(request.headers["host"] ?? "") else { return .error(403, "Endereço recusado.") }
        if request.path == "/abrir", request.method == "GET" {
            guard request.query["k"] == key else { return locked }
            let id = request.query["id"].flatMap { $0.wholeMatch(of: /[a-z0-9]{8,40}/) != nil ? $0 : nil }
            return Response(status: 302, headers: ["Location": "/" + (id.map { "#\($0)" } ?? ""),
                                                   "Set-Cookie": "kodama=\(key); Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict"])
        }
        let cookies = (request.headers["cookie"] ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard cookies.contains("kodama=\(key)") else { return request.path.hasPrefix("/api") ? .error(401, "Abra o canvas pelo Kodama.") : locked }
        // Um formulário de outro site não consegue mandar este cabeçalho.
        if request.method != "GET", request.headers["x-kodama"] != "1" { return .error(403, "Pedido recusado.") }

        let steps = request.path.split(separator: "/").map(String.init)
        do {
            switch (request.method, steps.first ?? "", steps.count) {
            case ("GET", "", 0): return page("index.html", "text/html; charset=utf-8")
            case ("GET", "canvas.css", 1): return page("canvas.css", "text/css; charset=utf-8")
            case ("GET", "canvas.js", 1): return page("canvas.js", "text/javascript; charset=utf-8")
            case ("GET", "logo.svg", 1): return page("logo.svg", "image/svg+xml")
            case ("GET", "mini", 2): return await image(steps[1], side: request.query["t"] == "720" ? 720 : 240)
            case ("GET", "imagem", 2): return await image(steps[1], side: nil, download: request.query["baixar"] != nil)
            case (_, "api", 2...): return try await api(request, Array(steps.dropFirst()))
            default: return .error(404, "Não existe.")
            }
        } catch {
            return .error(error is DecodingError ? 400 : 422, error.localizedDescription)
        }
    }

    private func api(_ request: Request, _ steps: [String]) async throws -> Response {
        switch (request.method, steps[0], steps.count) {
        case ("GET", "imagens", 1):
            let revision = await library.revision
            let same = request.query["revisao"] == String(revision)
            return .json(Listing(revisao: revision, pendentes: await library.pendingCount, temas: await library.themes, imagens: same ? nil : await library.pictures))
        case ("GET", "busca", 1): return .json(Order(ids: await library.search(request.query["q"] ?? "").map(\.id)))
        case ("GET", "parecidas", 2): return .json(Order(ids: await library.similar(to: steps[1]).map(\.id)))
        case ("POST", "imagens", 1):
            return .json(Added(ids: [try await library.add(request.body).id]))
        case ("POST", "link", 1):
            let order = try JSONDecoder().decode(LinkOrder.self, from: request.body)
            guard let url = Link.parse(order.url) else { return .error(400, "Este link não parece válido.") }
            return .json(Added(ids: try await library.add(link: url).map(\.id)))
        case ("POST", "conjunto", 1):
            let order = try JSONDecoder().decode(GroupOrder.self, from: request.body)
            try await library.setGroup(order.ids, together: order.juntas)
        case ("POST", "ler", 1): try await library.retryAnalysis()
        case ("PATCH", "imagens", 2): return .json(try await library.edit(steps[1], try JSONDecoder().decode(PictureLibrary.Edit.self, from: request.body)))
        case ("DELETE", "imagens", 2): try await library.setDeleted(true, steps[1])
        case ("POST", "imagens", 3) where steps[2] == "voltar": try await library.setDeleted(false, steps[1])
        case ("POST", "imagens", 3) where steps[2] == "ler": try await library.retryAnalysis(steps[1])
        default: return .error(404, "Não existe.")
        }
        return .json(["ok": true])
    }

    private var locked: Response {
        Response(status: 403, type: "text/html; charset=utf-8", body: Data("""
            <!doctype html><html lang="pt-BR"><meta charset="utf-8"><title>Kodama</title><body style="font:17px -apple-system;display:grid;\
            place-items:center;height:90vh;background:#000;color:#ccc"><p>Abra o canvas pelo Kodama, na barra de menus.</p>
            """.utf8))
    }

    private func page(_ name: String, _ type: String) -> Response {
        (try? Data(contentsOf: pages.appending(path: name))).map { Response(type: type, body: $0) } ?? .error(404, "Não existe.")
    }

    private func image(_ id: String, side: Int?, download: Bool = false) async -> Response {
        guard let picture = await library.picture(id) else { return .error(404, "Não existe.") }
        let url = if let side { await library.thumbnail(picture, side: side) } else { library.imageURL(picture) as URL? }
        guard let url, let data = try? Data(contentsOf: url) else { return .error(404, "Não existe.") }
        var headers = ["Cache-Control": "private, max-age=31536000, immutable"]
        if download {
            let base = picture.title.isEmpty ? "kodama" : picture.title
            headers["Content-Disposition"] = "attachment; filename*=UTF-8''\(Signature.escape(base.replacingOccurrences(of: "/", with: "-"))).\(url.pathExtension)"
        }
        return Response(type: CloudSync.type(url.lastPathComponent), headers: headers, body: data)
    }
}

extension PictureLibrary {
    /// Um link com várias imagens entra como um conjunto.
    @discardableResult
    public func add(link: URL) async throws -> [Picture] {
        let found = try await PictureLink.fetch(link)
        let group = found.images.count > 1 ? String(UUID().uuidString.prefix(8)).lowercased() : nil
        var result: [Picture] = []
        for image in found.images { result.append(try await add(image, source: link, group: group)) }
        return result
    }
}
