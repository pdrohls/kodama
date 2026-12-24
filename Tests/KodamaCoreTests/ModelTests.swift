import Foundation
import Testing
@testable import KodamaCore

/// Usam o modelo instalado neste Mac: `KODAMA_IA=1 swift test --filter IA`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KODAMA_IA"] == "1"), .serialized)
struct IA {
    @Test(arguments: [("https://undraw.co", "ilustrações em domínio público"), ("https://phosphoricons.com", "usei no projeto do aplicativo de receitas")])
    func `junta a anotacao com a pagina e escolhe tags`(_ link: String, _ note: String) async throws {
        try #require(await LocalModel.find() != nil)
        let page = await PageReader().read(URL(string: link)!)
        let start = Date.now
        let result = await Assistant().suggest(for: page, note: note, tags: allTags, library: library)
        print("IA \(Date.now.timeIntervalSince(start))s \(result.name) | \(result.description) | \(result.tags)")
        #expect(Assistant.covers(result.description, note))
        #expect(!result.tags.isEmpty && Set(result.tags).isSubset(of: allTags))
    }

    @Test(arguments: ["https://lucide.dev", "https://mobbin.com", "https://heropatterns.com", "https://getdesign.md"])
    func `descreve sem falar da interface`(_ link: String) async throws {
        try #require(await LocalModel.find() != nil)
        let page = await PageReader().read(URL(string: link)!)
        let start = Date.now
        let result = await Assistant().suggest(for: page, tags: allTags, library: library)
        print("IA \(Date.now.timeIntervalSince(start))s \(result.name) | \(result.description) | \(result.tags)")
        #expect(!result.name.isEmpty && !result.description.isEmpty)
        #expect(!result.description.localizedCaseInsensitiveContains("ctrl"))
    }

    @Test func `busca com o modelo`() async throws {
        let start = Date.now
        let found = try #require(await Assistant().smartSearch("preciso de um background para um projeto", in: library))
        print("IA \(Date.now.timeIntervalSince(start))s busca \(found.map(\.name))")
        #expect(found.contains { $0.name == "Background Supply" })
    }

    @Test(arguments: ["preciso de referência", "site de referência"])
    func `busca com o modelo mantem o que a busca rapida achou`(_ query: String) async throws {
        let quick = await Assistant().quickSearch(query, in: library)
        let found = try #require(await Assistant().smartSearch(query, in: library))
        print("IA \(query): \(found.map(\.name))")
        #expect(Set(quick.map(\.id)).isSubset(of: found.map(\.id)))
    }
}
