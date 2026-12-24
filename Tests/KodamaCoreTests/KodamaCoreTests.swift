import Foundation
import Testing
@testable import KodamaCore

@Test(arguments: [
    ("https://www.mobbin.com/browse", true), ("mobbin.com", true), ("  background.supply \n", true),
    ("preciso de um background", false), ("background", false), ("a@b.com", false), ("file:///etc/passwd", false),
    ("3.5", false), ("", false),
])
func `reconhece link ou busca`(text: String, isLink: Bool) {
    #expect((Link.parse(text) != nil) == isLink)
}

@Test func `acha links repetidos`() throws {
    let a = try #require(Link.parse("https://www.mobbin.com/apps/?utm_source=x#topo"))
    let b = try #require(Link.parse("mobbin.com/apps"))
    #expect(Link.key(a) == Link.key(b))
    #expect(Link.key(try #require(Link.parse("youtube.com/watch?v=1"))) != Link.key(try #require(Link.parse("youtube.com/watch?v=2"))))
}

@Test func `le os metadados da pagina`() throws {
    let url = try #require(URL(string: "https://exemplo.com/"))
    let page = PageReader.parse("""
        <head><title>Exemplo | O melhor</title><meta content='Fundos &amp; texturas &#8212; gr&#xE1;tis' name="description">
        <link rel="icon" href="/f.ico"><link rel="apple-touch-icon" href="/t.png"></head>
        <body><script>var x = "<p>nao</p>"</script><h1>Olá</h1></body>
        """, url: url, base: url)
    #expect(page.description == "Fundos & texturas — grátis")
    #expect(page.iconCandidates.first?.absoluteString == "https://exemplo.com/t.png")
    #expect(page.shortName == "Exemplo")
    #expect(page.text == "Olá")
}

@Test func `monta a pagina do Notion`() throws {
    let link = try #require(URL(string: "https://a.com"))
    let date = try #require(ISO8601DateFormatter().date(from: "2027-06-01T12:00:00Z"))
    let body = NotionClient.pageBody(Suggestion(name: "A", description: "", tags: ["Tool"]), link: link, sourceID: "s", date: date)
    #expect(JSONSerialization.isValidJSONObject(body))
    let properties = try #require(body["properties"] as? [String: [String: Any]])
    #expect((properties["Ano"]?["select"] as? [String: String])?["name"] == "2027")
    #expect((properties["URL"]?["url"] as? String) == "https://a.com")
}

@Test(arguments: [
    ("preciso de um link pra criar um background em um projeto", ["Background Supply", "Shader Gradient", "Texture Labs", "Paaatterns"]),
    ("ícones animados", ["Animated Icons"]),
    ("vagas de emprego", ["Startup Jobs", "VagasUX"]),
    ("mockup de celular", ["Mockuuups Studio"]),
    ("paleta de cores", ["Super Color Palette", "Colorkit"]),
    ("baixar vídeo", ["Cobalt"]),
])
func `busca encontra o que importa`(query: String, expected: [String]) async {
    let names = await Search(embedder: Embedder()).run(query, in: library).map(\.name)
    print("BUSCA \(query) → \(names)")
    #expect(Set(expected).isSubset(of: names.prefix(8)))
}

@Test func `sugere tags sem o modelo`() async {
    let assistant = Assistant()
    var good = 0
    for bookmark in library {
        var page = PageInfo(url: bookmark.link)
        page.title = bookmark.name
        page.description = bookmark.description
        let tags = await assistant.similarTags(for: page, tags: allTags, library: library.filter { $0.id != bookmark.id })
        if !Set(tags).isDisjoint(with: bookmark.tags) { good += 1 } else { print("ERROU \(bookmark.name): \(tags) ≠ \(bookmark.tags)") }
    }
    print("TAGS \(good)/\(library.count)")
    #expect(Double(good) / Double(library.count) > 0.75)
}

@Test func `le uma pagina vinda do Notion`() throws {
    let json = """
        {"id":"1","url":"https://app.notion.com/p/1","icon":{"type":"external","external":{"url":"https://mobbin.com/i.png"}},"properties":{"Nome":{"title":[{"plain_text":"Mob"},{"plain_text":"bin"}]},
        "Description":{"rich_text":[]},"Tags":{"multi_select":[{"name":"UI"}]},"URL":{"url":"https://mobbin.com"},"Ano":{"select":null}}}
        """
    let page = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    let bookmark = try #require(NotionClient.bookmark(page))
    #expect(bookmark.name == "Mobbin")
    #expect(bookmark.icon?.absoluteString == "https://mobbin.com/i.png")
    #expect(bookmark.tags == ["UI"])
}

private let network = ProcessInfo.processInfo.environment["KODAMA_REDE"] != nil

@Test(.enabled(if: network)) func `Notion recusa chave errada`() async {
    await #expect(throws: NotionError.invalidToken) { try await NotionClient(token: "ntn_invalida").source() }
}

@Test(.enabled(if: network), arguments: [
    "https://phosphoricons.com", "https://www.fffuel.co/", "https://haikei.app", "https://mobbin.com",
    "https://github.com/lucide-icons/lucide", "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
])
func `paginas reais`(address: String) async throws {
    let page = await PageReader().read(try #require(URL(string: address)))
    let result = await Assistant().suggest(for: page, tags: allTags, library: library)
    print("PAGINA \(address) → \(result.name) | \(result.description.prefix(90)) | \(result.tags) | \(result.icon?.absoluteString.prefix(80) ?? "sem ícone")")
    #expect(!result.name.isEmpty)
}

@Test(arguments: [
    ("https://github.com/lucide-icons/lucide", "GitHub - lucide-icons/lucide: Icons", "GitHub", "lucide-icons/lucide: Icons"),
    ("https://youtube.com/watch?v=1", "Rick Astley - Never Gonna Give You Up", "YouTube", "Rick Astley - Never Gonna Give You Up"),
    ("https://haikei.app", "", "", "Haikei"),
    ("https://phosphoricons.com", "Phosphor Icons | Flexible family", "", "Phosphor Icons"),
])
func `nome curto`(address: String, title: String, site: String, expected: String) throws {
    var page = PageInfo(url: try #require(URL(string: address)))
    page.title = title
    page.siteName = site
    #expect(page.shortName == expected)
}

@Test func `reconhece a base de links pelas propriedades`() throws {
    var properties: [String: Any] = Dictionary(uniqueKeysWithValues: NotionClient.schema.map { ($0.0, ["type": $0.1] as [String: Any]) })
    properties["Tags"] = ["type": "multi_select", "multi_select": ["options": [["name": "Ilustration"], ["name": "Illustration"], ["name": "UI"]]]]
    let source = try NotionClient.source(from: ["id": "s", "properties": properties])
    #expect(source.id == "s")
    #expect(source.tags == ["Illustration", "UI"])
    properties["Ano"] = nil
    #expect(throws: NotionError.missingProperty("Ano")) { try NotionClient.source(from: ["id": "s", "properties": properties]) }
}

@Test func `resposta do modelo e escolha do modelo`() throws {
    let fields: [LocalModel.Field] = [
        .init(name: "nome", description: "", kind: .text), .init(name: "tags", description: "", kind: .choices(["UI", "Icon"], min: 1, max: 3)),
    ]
    #expect(JSONSerialization.isValidJSONObject(LocalModel.jsonSchema(fields)))
    let answer = try LocalModel.parse(#"{"nome":" A  B ","tags":["UI","UI","Inventada"]}"#, fields)
    #expect(answer == ["nome": ["A B"], "tags": ["UI"]])
    #expect(LocalModel.choose(from: ["nomic-embed-text:latest", "gpt-oss:20b-cloud", "llama3:8b", "gemma3:4b"]) == "gemma3:4b")
    #expect(LocalModel.choose(from: ["nomic-embed-text:latest"]) == nil)
}

@Test func `sem modelo a anotacao vem antes da descricao do site`() {
    #expect(Assistant.join("Ilustrações em domínio público", "Free art.") == "Ilustrações em domínio público. Free art.")
    #expect(Assistant.join("", "Free art.") == "Free art.")
}

@Test func `percebe quando a anotacao ficou de fora`() {
    let note = "ilustrações em domínio público"
    #expect(Assistant.covers("Coleção de ilustração em SVG, de domínio público.", note))
    #expect(!Assistant.covers("Coleção de ilustrações SVG em código aberto.", note))
    #expect(Assistant.covers("Qualquer texto.", ""))
}

@Test func `o modelo ordena mas nao tira links da busca rapida`() {
    let all = ["a", "b", "c", "d"].map { Bookmark(id: $0, name: $0, description: "", tags: [], link: URL(string: "https://\($0).com")!) }
    let merged = Assistant.merge(quick: [all[0], all[1], all[2]], chosen: [all[3], all[2]])
    #expect(merged.map(\.id) == ["c", "a", "b", "d"])
    #expect(Assistant.merge(quick: all, chosen: []) == all)
}
