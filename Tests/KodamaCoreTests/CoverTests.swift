import Foundation
import Synchronization
import Testing
@testable import KodamaCore

/// Notion de mentira: guarda os pedidos e devolve respostas no formato da API.
final class FakeNotion: URLProtocol, @unchecked Sendable {
    static let requests = Mutex<[(method: String, path: String, type: String, body: Data)]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: 4096), count > 0 { body.append(buffer, count: count) }
        }
        let path = request.url!.path()
        Self.requests.withLock {
            $0.append((request.httpMethod!, path, request.value(forHTTPHeaderField: "Content-Type") ?? "", body))
        }
        let json = path.contains("pages/")
            ? #"{"in_trash":\#(String(decoding: body, as: UTF8.self).contains("true")),"cover":{"type":"file","file":{"url":"https://files.notion.test/a/previa.jpg?assinatura=1"}}}"#
            : #"{"id":"envio-1","status":"uploaded"}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func `envia o print como capa`() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeNotion.self]
    let client = NotionClient(token: "t", session: URLSession(configuration: configuration))
    var bookmark = Bookmark(id: "p1", name: "A", description: "", tags: [], link: URL(string: "https://a.com")!)
    let cover = try await client.setCover(Data("JPEG".utf8), of: bookmark)

    let requests = FakeNotion.requests.withLock { $0 }.filter { !$0.path.hasSuffix("p2") }
    #expect(requests.map { "\($0.method) \($0.path)" }
        == ["POST /v1/file_uploads", "POST /v1/file_uploads/envio-1/send", "PATCH /v1/pages/p1"])
    #expect(requests[1].type.hasPrefix("multipart/form-data; boundary="))
    let form = String(decoding: requests[1].body, as: UTF8.self)
    #expect(form.contains("name=\"file\"") && form.contains("\r\n\r\nJPEG\r\n--"))
    #expect(String(decoding: requests[2].body, as: UTF8.self).contains("\"file_upload\":{\"id\":\"envio-1\"}"))

    // A assinatura do endereço muda a cada leitura; a chave da imagem não.
    bookmark.cover = cover
    #expect(bookmark.coverKey == "files.notion.test/a/previa.jpg")
}

@Test func `excluir manda para a lixeira e desfazer traz de volta`() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeNotion.self]
    let client = NotionClient(token: "t", session: URLSession(configuration: configuration))
    let bookmark = Bookmark(id: "p2", name: "A", description: "", tags: [], link: URL(string: "https://a.com")!)
    try await client.setTrashed(true, bookmark)
    try await client.setTrashed(false, bookmark)
    let requests = FakeNotion.requests.withLock { $0 }.filter { $0.path.hasSuffix("p2") }
    #expect(requests.map(\.method) == ["PATCH", "PATCH"])
    #expect(requests.map { String(decoding: $0.body, as: UTF8.self) } == [#"{"in_trash":true}"#, #"{"in_trash":false}"#])
}
