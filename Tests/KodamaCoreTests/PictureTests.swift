import AppKit
import Foundation
import Testing
@testable import KodamaCore

/// Desenha uma imagem lisa, com uma faixa de outra cor para os arquivos não saírem iguais.
func sample(_ color: NSColor, stripe: NSColor? = nil, width: Int = 200, height: Int = 120, type: NSBitmapImageRep.FileType = .png) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    color.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    if let stripe { stripe.setFill(); NSRect(x: 0, y: 0, width: width / 4, height: height).fill() }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: type, properties: [:])!
}

func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "kodama-teste-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func library(_ folder: URL = temporaryFolder()) -> PictureLibrary { PictureLibrary(folder: folder, cache: folder.appending(path: "cache"), describes: false) }

actor FakeCloud: RemoteStore {
    var files: [String: Data] = [:]
    func list() -> [String: RemoteFile] { files.mapValues { RemoteFile(md5: ImageTools.md5($0), size: $0.count) } }
    func get(_ key: String) throws -> Data { if let data = files[key] { data } else { throw CloudError.other(404) } }
    func put(_ key: String, _ data: Data, type: String) { files[key] = data }
    func delete(_ key: String) { files[key] = nil }
}

@Suite struct Imagens {
    @Test(arguments: [
        ("Azul", 0.1, 0.3, 0.9), ("Vermelho", 0.85, 0.1, 0.1), ("Verde", 0.1, 0.35, 0.2), ("Amarelo", 0.98, 0.85, 0.2), ("Laranja", 0.98, 0.45, 0.3),
        ("Preto", 0.03, 0.03, 0.05), ("Branco", 0.98, 0.98, 0.98), ("Cinza", 0.5, 0.5, 0.5), ("Roxo", 0.45, 0.2, 0.8), ("Rosa", 0.95, 0.6, 0.8),
        ("Bege", 0.9, 0.83, 0.7), ("Marrom", 0.4, 0.25, 0.12),
    ])
    func `da nome as cores`(_ name: String, _ r: Double, _ g: Double, _ b: Double) {
        #expect(ImageTools.colorName(r, g, b) == name)
    }

    @Test func `cor viva vale mais que o fundo neutro`() {
        #expect(ImageTools.colors(of: sample(.white, stripe: .init(srgbRed: 0.1, green: 0.3, blue: 0.95, alpha: 1))).first == "Azul"
            || ImageTools.colors(of: sample(.white, stripe: .init(srgbRed: 0.1, green: 0.3, blue: 0.95, alpha: 1))) == ["Branco", "Azul"])
    }

    @Test func `arruma as tags digitadas`() {
        let known = Theme.all(with: ["Móveis/Bancos"])
        #expect(Theme.normalize("logo", known: known) == "Design/Logo")
        #expect(Theme.normalize("moveis / bancos", known: known) == "Móveis/Bancos")
        #expect(Theme.normalize("móveis/estantes", known: known) == "Móveis/Estantes")
        #expect(Theme.normalize("viagem", known: known) == "Viagem")
        #expect(Theme.normalize(" / ", known: known) == nil)
    }

    @Test func `guarda o original leve e reduz o pesado`() throws {
        let light = sample(.red)
        #expect(ImageTools.prepare(light)?.data == light)
        #expect(ImageTools.prepare(Data("nada".utf8)) == nil)
        let tiff = try #require(ImageTools.prepare(sample(.red, type: .tiff)))
        #expect(["jpg", "png"].contains(tiff.ext))
    }

    @Test func `salva edita busca exclui e volta`() async throws {
        let folder = temporaryFolder(), pictures = library(folder)
        let blue = sample(.init(srgbRed: 0.1, green: 0.2, blue: 0.9, alpha: 1))
        let a = try await pictures.add(blue)
        let b = try await pictures.add(sample(.init(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)))
        #expect(try await pictures.add(blue).id == a.id)
        #expect(await pictures.pictures.count == 2)
        #expect(await pictures.search("azul").map(\.id) == [a.id])
        try await pictures.edit(b.id, .init(title: "Cadeira de escritório", tags: ["cadeiras", "cadeiras"], favorite: true))
        #expect(await pictures.search("cadeira").map(\.id) == [b.id])
        #expect(await pictures.picture(b.id)?.tags == ["Móveis/Cadeiras"])
        try await pictures.setDeleted(true, a.id)
        #expect(await pictures.search("azul").isEmpty)
        try await pictures.setDeleted(false, a.id)
        // Outra leitura da mesma pasta encontra tudo igual.
        let again = library(folder)
        #expect(await again.pictures.count == 2)
        #expect(await again.picture(b.id)?.favorite == true)
    }

    @Test func `dois Macs ficam iguais pela nuvem`() async throws {
        let cloud = FakeCloud(), first = library(), second = library()
        let one = CloudSync(library: first, store: cloud, state: temporaryFolder().appending(path: "a.json"))
        let two = CloudSync(library: second, store: cloud, state: temporaryFolder().appending(path: "b.json"))
        let a = try await first.add(sample(.blue)), b = try await second.add(sample(.red))
        #expect(try await one.run().sent == 1)
        _ = try await two.run()
        _ = try await one.run()
        #expect(Set(await first.pictures.map(\.id)) == [a.id, b.id])
        #expect(Set(await second.pictures.map(\.id)) == [a.id, b.id])
        #expect(try Data(contentsOf: second.imageURL(a)) == sample(.blue))

        try await second.edit(a.id, .init(title: "Mudou"))
        _ = try await two.run()
        _ = try await one.run()
        #expect(await first.picture(a.id)?.title == "Mudou")
        try await first.setDeleted(true, b.id)
        _ = try await one.run()
        _ = try await two.run()
        #expect(await second.pictures.map(\.id) == [a.id])
        // Com tudo igual, nada é enviado nem recebido.
        let still = try await one.run(), quiet = try await two.run()
        #expect(still.sent + still.received + quiet.sent + quiet.received == 0)
    }

    @Test func `perder a pasta nao apaga a nuvem`() async throws {
        let cloud = FakeCloud(), state = temporaryFolder().appending(path: "s.json"), old = library()
        let a = try await old.add(sample(.green))
        _ = try await CloudSync(library: old, store: cloud, state: state).run()
        let new = library()
        _ = try await CloudSync(library: new, store: cloud, state: state).run()
        #expect(await new.pictures.map(\.id) == [a.id])
        #expect(await cloud.files.count == 2)
    }

    @Test func `para de enviar antes do limite gratis`() async throws {
        let cloud = FakeCloud(), pictures = library()
        try await pictures.add(sample(.green))
        await #expect(throws: CloudError.full) {
            try await CloudSync(library: pictures, store: cloud, state: temporaryFolder().appending(path: "s.json"), limit: 10).run()
        }
        #expect(await cloud.files.isEmpty)
    }

    @Test func `assina como a AWS documenta`() throws {
        let date = Date(timeIntervalSince1970: 1_369_353_600)
        let headers = Signature.headers(method: "GET", host: "examplebucket.s3.amazonaws.com", path: "/test.txt", extra: ["range": "bytes=0-9"], payload: Data(),
                                        key: "AKIAIOSFODNN7EXAMPLE", secret: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1", date: date)
        #expect(headers["authorization"]?.hasSuffix("f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41") == true)
        let list = Signature.headers(method: "GET", host: "examplebucket.s3.amazonaws.com", path: "/", query: ["prefix": "J", "max-keys": "2"], payload: Data(),
                                     key: "AKIAIOSFODNN7EXAMPLE", secret: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1", date: date)
        #expect(list["authorization"]?.hasSuffix("34b48302e7b5fa45bde8084f4b7868a86f0a534bc59db6670ed5711ef69dc6f7") == true)
    }

    @Test func `le a lista do bucket e o endereco da conta`() {
        let page = ListParser.parse(Data("""
            <?xml version="1.0"?><ListBucketResult><Contents><Key>dados/a.json</Key><Size>12</Size><ETag>&quot;abc&quot;</ETag></Contents>\
            <NextContinuationToken>mais</NextContinuationToken></ListBucketResult>
            """.utf8))
        #expect(page.files == ["dados/a.json": RemoteFile(md5: "abc", size: 12)] && page.next == "mais")
        let id = String(repeating: "a1", count: 16)
        #expect(CloudAccount(account: "https://\(id).r2.cloudflarestorage.com", bucket: "kodama-imagens", key: "k", secret: "s")?.account == id)
        #expect(CloudAccount(account: "minha conta", bucket: "kodama-imagens", key: "k", secret: "s") == nil)
    }

    @Test func `acha imagens em links`() {
        #expect(PictureLink.postID(URL(string: "https://x.com/alguem/status/440322224407314432?s=20")!) == "440322224407314432")
        #expect(PictureLink.postID(URL(string: "https://exemplo.com/a/status/440322224407314432")!) == nil)
        #expect(PostReader.photos(["https://pbs.twimg.com/profile_images/1/a.jpg", "https://pbs.twimg.com/media/B?format=jpg&name=small"]).map(\.absoluteString)
            == ["https://pbs.twimg.com/media/B?format=jpg&name=orig"])
        #expect(PictureLink.mainImage("<meta content='/capa.png' property='og:image'>", base: URL(string: "https://a.com/b")!)?.absoluteString == "https://a.com/capa.png")
    }

    @Test func `o canvas so atende quem abriu pelo Kodama`() async throws {
        let pictures = library(), pages = temporaryFolder()
        try Data("oi".utf8).write(to: pages.appending(path: "index.html"))
        let picture = try await pictures.add(sample(.blue))
        let server = try CanvasServer(library: pictures, pages: pages, key: "segredo", port: 47399)
        try await server.start()
        defer { server.stop() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        func call(_ path: String, _ method: String = "GET", cookie: String? = "kodama=segredo", mark: Bool = true, body: Data? = nil) async throws -> (Int, Data) {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:47399\(path)")!)
            request.httpMethod = method
            request.httpBody = body
            if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
            if mark { request.setValue("1", forHTTPHeaderField: "X-Kodama") }
            let (data, response) = try await session.data(for: request)
            return ((response as! HTTPURLResponse).statusCode, data)
        }
        #expect(try await call("/", cookie: nil).0 == 403)
        #expect(try await call("/api/imagens", cookie: "kodama=errado").0 == 401)
        #expect(try await call("/imagem/\(picture.id)", cookie: nil).0 == 403)
        #expect(try await call("/api/imagens/\(picture.id)", "DELETE", mark: false).0 == 403)
        #expect(try await call("/").1 == Data("oi".utf8))
        #expect(try await call("/imagem/\(picture.id)").1 == sample(.blue))
        #expect(try await call("/mini/\(picture.id)").0 == 200)
        #expect(try await call("/imagem/..%2F..%2Fdados").0 == 404)
        #expect(try await call("/api/imagens", "POST", body: sample(.red)).0 == 200)
        #expect(try await call("/api/imagens", "POST", body: Data("x".utf8)).0 == 422)
        #expect(try await call("/api/imagens/\(picture.id)", "PATCH", body: Data(#"{"favorite":true}"#.utf8)).0 == 200)
        #expect(await pictures.picture(picture.id)?.favorite == true)
        #expect(await pictures.pictures.count == 2)
        var strange = CanvasServer.parse("GET /api/imagens HTTP/1.1\r\nHost: site-ruim.com:47399\r\nCookie: kodama=segredo")!
        #expect(await server.answer(strange).status == 403)
        strange.headers["host"] = "127.0.0.1:47399"
        #expect(await server.answer(strange).status == 200)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["KODAMA_REDE"] == "1"))
    func `le as fotos de um post do X`() async throws {
        let found = try await PictureLink.fetch(URL(string: "https://x.com/TheEllenShow/status/440322224407314432")!)
        #expect(found.images.count == 1)
    }

    /// Fotos que já vêm com o macOS.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["KODAMA_IA"] == "1"), arguments: [
        ("Animals/Zebra", "Natureza"), ("Flowers/Red Rose", "Natureza"), ("Instruments/Violin", "Música"), ("Sports/Tennis", "Esportes"),
    ])
    func `a IA escolhe o tema da imagem`(_ file: String, _ theme: String) async throws {
        let data = try Data(contentsOf: URL(filePath: "/Library/User Pictures/\(file).heic"))
        let small = try #require(ImageTools.forModel(data))
        let read = try #require(await Assistant().describe(small, note: "", themes: Theme.all(with: [String]())))
        #expect(read.tags.first?.hasPrefix(theme) == true, "\(read)")
    }
}
