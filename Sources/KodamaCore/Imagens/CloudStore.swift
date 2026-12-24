import CryptoKit
import Foundation

/// Onde a cópia na nuvem fica. Separado para os testes usarem uma nuvem de mentira.
protocol RemoteStore: Sendable {
    func list() async throws -> [String: RemoteFile]
    func get(_ key: String) async throws -> Data
    func put(_ key: String, _ data: Data, type: String) async throws
    func delete(_ key: String) async throws
}

struct RemoteFile: Sendable, Equatable { var md5: String; var size: Int }

public enum CloudError: LocalizedError, Equatable {
    case refused, noBucket, offline, full, other(Int)
    public var errorDescription: String? {
        switch self {
        case .refused: "O R2 não aceitou as chaves. Confira se elas têm permissão de leitura e gravação neste bucket."
        case .noBucket: "Não encontrei este bucket no R2."
        case .offline: "Sem conexão com o R2. O Kodama tenta de novo depois."
        case .full: "O espaço grátis do R2 está quase cheio, então parei de enviar para não gerar cobrança. As imagens novas continuam neste Mac."
        case .other(let code): "O R2 respondeu com o erro \(code)."
        }
    }
}

public struct CloudAccount: Codable, Sendable, Equatable {
    public var account: String
    public var bucket: String
    public var key: String
    public var secret: String

    /// `account` aceita o ID da conta ou o endereço S3 inteiro que o painel do R2 mostra.
    public init?(account: String, bucket: String, key: String, secret: String) {
        let clean = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let id = clean(account).firstMatch(of: /[0-9a-fA-F]{32}/), !clean(key).isEmpty, !clean(secret).isEmpty,
              clean(bucket).wholeMatch(of: /[a-z0-9][a-z0-9-]{1,61}[a-z0-9]/) != nil else { return nil }
        self.account = String(id.output).lowercased()
        self.bucket = clean(bucket)
        self.key = clean(key)
        self.secret = clean(secret)
    }
}

/// O mínimo da API S3 que o R2 oferece, assinado neste Mac.
struct R2Store: RemoteStore {
    var account: CloudAccount
    var session = URLSession.shared
    private var host: String { "\(account.account).r2.cloudflarestorage.com" }

    init(_ account: CloudAccount, session: URLSession = .shared) {
        self.account = account
        self.session = session
    }

    func list() async throws -> [String: RemoteFile] {
        var result: [String: RemoteFile] = [:]
        var token: String?
        repeat {
            var query = ["list-type": "2", "max-keys": "1000"]
            if let token { query["continuation-token"] = token }
            let page = ListParser.parse(try await send("GET", "", query: query))
            result.merge(page.files) { $1 }
            token = page.next
        } while token != nil
        return result
    }

    func get(_ key: String) async throws -> Data { try await send("GET", key) }
    func put(_ key: String, _ data: Data, type: String) async throws { _ = try await send("PUT", key, body: data, type: type) }
    func delete(_ key: String) async throws { _ = try await send("DELETE", key) }

    private func send(_ method: String, _ key: String, query: [String: String] = [:], body: Data = Data(), type: String? = nil) async throws -> Data {
        let path = "/\(account.bucket)" + (key.isEmpty ? "" : "/\(key)")
        let canonicalQuery = Signature.query(query)
        guard let url = URL(string: "https://\(host)\(Signature.path(path))" + (canonicalQuery.isEmpty ? "" : "?\(canonicalQuery)")) else { throw CloudError.other(0) }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = method
        if method == "PUT" { request.httpBody = body }
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        let headers = Signature.headers(method: method, host: host, path: path, query: query, payload: body, key: account.key, secret: account.secret, region: "auto")
        for (name, value) in headers where name != "host" { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw CloudError.offline }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 403: throw CloudError.refused
        case 404 where key.isEmpty: throw CloudError.noBucket
        case let code: throw CloudError.other(code)
        }
    }
}

/// Assinatura AWS versão 4, a mesma que o R2 usa.
enum Signature {
    private static let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    static func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: safe) ?? text }
    static func path(_ path: String) -> String { path.split(separator: "/", omittingEmptySubsequences: false).map { escape(String($0)) }.joined(separator: "/") }
    static func query(_ query: [String: String]) -> String {
        query.map { (escape($0.key), escape($0.value)) }.sorted { $0.0 < $1.0 }.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
    }

    static func headers(method: String, host: String, path: String, query: [String: String] = [:], extra: [String: String] = [:], payload: Data,
                        key: String, secret: String, region: String, date: Date = .now) -> [String: String] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stamp = format.string(from: date), day = String(stamp.prefix(8))
        let hash = ImageTools.sha256(payload)
        var headers = extra
        headers["host"] = host
        headers["x-amz-date"] = stamp
        headers["x-amz-content-sha256"] = hash
        let names = headers.keys.sorted()
        let signed = names.joined(separator: ";")
        let canonical = [method, Self.path(path), Self.query(query), names.map { "\($0):\(headers[$0]!)\n" }.joined(), signed, hash].joined(separator: "\n")
        let scope = "\(day)/\(region)/s3/aws4_request"
        let text = ["AWS4-HMAC-SHA256", stamp, scope, ImageTools.sha256(Data(canonical.utf8))].joined(separator: "\n")
        func hmac(_ key: Data, _ text: String) -> Data { Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key))) }
        let signing = [day, region, "s3", "aws4_request"].reduce(Data("AWS4\(secret)".utf8)) { hmac($0, $1) }
        let signature = hmac(signing, text).map { String(format: "%02x", $0) }.joined()
        headers["authorization"] = "AWS4-HMAC-SHA256 Credential=\(key)/\(scope),SignedHeaders=\(signed),Signature=\(signature)"
        return headers
    }
}

final class ListParser: NSObject, XMLParserDelegate {
    private var files: [String: RemoteFile] = [:]
    private var next: String?
    private var text = "", key = "", md5 = "", size = 0

    static func parse(_ data: Data) -> (files: [String: RemoteFile], next: String?) {
        let reader = ListParser(), parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return (reader.files, reader.next)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) { text = "" }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "Key": key = text
        case "ETag": md5 = text.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        case "Size": size = Int(text) ?? 0
        case "Contents": files[key] = RemoteFile(md5: md5, size: size)
        case "NextContinuationToken": next = text
        default: break
        }
        text = ""
    }
}

/// Deixa a pasta deste Mac e a nuvem iguais. Nunca conclui que algo foi apagado só porque sumiu de um dos lados:
/// excluir é uma marcação dentro da própria imagem, então perder a pasta não apaga a nuvem.
public actor CloudSync {
    public struct Report: Sendable, Equatable { public var sent = 0, received = 0, used = 0, files = 0 }

    /// O R2 dá 10 GB por conta, somando todos os buckets. Parar antes evita cobrança.
    public static let limit = 8_000_000_000

    private let library: PictureLibrary
    private let store: any RemoteStore
    private let limit: Int
    private let stateFile: URL
    /// MD5 do registro na última vez que os dois lados estavam iguais.
    private var base: [String: String]

    public init(library: PictureLibrary, account: CloudAccount) {
        self.init(library: library, store: R2Store(account), state: URL.applicationSupportDirectory.appending(path: "Kodama/r2-\(account.bucket).json"))
    }

    init(library: PictureLibrary, store: any RemoteStore, state: URL, limit: Int = CloudSync.limit) {
        self.library = library
        self.store = store
        self.limit = limit
        stateFile = state
        base = (try? Data(contentsOf: state)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    /// Só confere se as chaves abrem o bucket.
    public static func check(_ account: CloudAccount) async throws { _ = try await R2Store(account).list() }

    public func run() async throws -> Report {
        var report = Report()
        defer { try? JSONEncoder().encode(base).write(to: stateFile, options: .atomic) }
        let remote = try await store.list()
        report.used = remote.values.reduce(0) { $0 + $1.size }
        report.files = remote.count
        var full = false

        var local: [String: Picture] = [:]
        for picture in await library.everything { local[picture.id] = picture }

        for (id, picture) in local {
            try Task.checkCancellation()
            let recordKey = "dados/\(id).json", imageKey = "imagens/\(picture.file)"
            if PictureLibrary.isExpired(picture) {
                if remote[imageKey] != nil { try await store.delete(imageKey) }
                if remote[recordKey] != nil { try await store.delete(recordKey) }
                await library.purge(picture)
                base[id] = nil
                continue
            }
            let record = try PictureLibrary.encode(picture), mine = ImageTools.md5(record), theirs = remote[recordKey]?.md5
            if mine == theirs, remote[imageKey] != nil { base[id] = mine; continue }

            if let theirs, mine != theirs {
                let theyChanged = theirs != base[id], iChanged = mine != base[id]
                if theyChanged {
                    let data = try await store.get(recordKey)
                    if let other = PictureLibrary.decode(data), !iChanged || other.modified > picture.modified {
                        // A pessoa pode ter mexido enquanto baixava; nesse caso fica para a próxima rodada.
                        guard await library.picture(id) == picture else { continue }
                        try await library.receive(other, record: data, image: nil)
                        base[id] = try ImageTools.md5(PictureLibrary.encode(other)) == theirs ? theirs : ImageTools.md5(data)
                        report.received += 1
                        continue
                    }
                }
            }
            if remote[imageKey] == nil {
                guard let image = try? Data(contentsOf: library.imageURL(picture)) else { continue }
                if report.used + image.count > limit { full = true; continue }
                try await store.put(imageKey, image, type: Self.type(picture.file))
                report.used += image.count
                report.files += 1
            }
            // A imagem sobe antes do registro, para o outro Mac nunca ver um registro sem imagem.
            try await store.put(recordKey, record, type: "application/json")
            base[id] = mine
            report.sent += 1
        }

        for key in remote.keys.sorted() where key.hasPrefix("dados/") && key.hasSuffix(".json") {
            try Task.checkCancellation()
            let id = String(key.dropFirst(6).dropLast(5))
            guard local[id] == nil else { continue }
            let data = try await store.get(key)
            guard let picture = PictureLibrary.decode(data), picture.id == id else { continue }
            let imageKey = "imagens/\(picture.file)"
            if PictureLibrary.isExpired(picture) {
                if remote[imageKey] != nil { try await store.delete(imageKey) }
                try await store.delete(key)
                continue
            }
            guard remote[imageKey] != nil else { continue }
            try await library.receive(picture, record: data, image: try await store.get(imageKey))
            base[id] = remote[key]?.md5
            report.received += 1
        }
        await library.analyzePending()
        if full { throw CloudError.full }
        return report
    }

    static func type(_ file: String) -> String {
        switch (file as NSString).pathExtension.lowercased() {
        case "jpg": "image/jpeg"
        case "png": "image/png"
        case "gif": "image/gif"
        case "webp": "image/webp"
        default: "application/octet-stream"
        }
    }
}
