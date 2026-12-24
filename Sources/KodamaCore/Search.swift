import Foundation

/// Busca local e instantânea: palavras, sinônimos pt/en e significado.
public struct Search: Sendable {
    let embedder: Embedder
    public init(embedder: Embedder) { self.embedder = embedder }

    public func run(_ query: String, in bookmarks: [Bookmark], limit: Int = 30) async -> [Bookmark] {
        let results = await ranked(query, in: bookmarks)
        let best = results.map(\.lexical).max() ?? 0
        return results.filter { $0.lexical > 0 && $0.lexical >= best * 0.3 }.prefix(limit).map(\.bookmark)
    }

    /// Lista mais ampla, para o modelo escolher; inclui itens que só se parecem no significado.
    func candidates(_ query: String, in bookmarks: [Bookmark], limit: Int) async -> [Bookmark] {
        await ranked(query, in: bookmarks).prefix(limit).map(\.bookmark)
    }

    private func ranked(_ query: String, in bookmarks: [Bookmark]) async -> [(bookmark: Bookmark, lexical: Double, total: Double)] {
        let all = Text.words(query)
        let terms = all.filter { !Concepts.stopwords.contains($0) }
        guard !terms.isEmpty else { return [] }
        let expanded = terms.map { ($0, Concepts.synonyms(of: $0)) }
        let similarity = await embedder.similarities(terms.joined(separator: " "), to: bookmarks.map(\.searchText))

        return zip(bookmarks, similarity).map { bookmark, similarity in
            let fields: [(words: [String], weight: Double)] = [
                (Text.words(bookmark.name), 3),
                (bookmark.tags.flatMap(Text.words), 2.5),
                (Text.words(bookmark.description), 2),
                (Text.words(Link.domain(bookmark.link)).dropLast(), 1),
            ]
            var lexical = 0.0
            var hits = 0
            for (term, synonyms) in expanded {
                var best = 0.0
                for field in fields {
                    if field.words.contains(where: { Concepts.same($0, term) }) {
                        best = max(best, field.weight)
                    } else if field.words.contains(where: { word in synonyms.contains { Concepts.same($0, word) } }) {
                        best = max(best, field.weight * 0.5)
                    }
                }
                if best > 0 { hits += 1 }
                lexical += best
            }
            // Quem atende a todos os termos vem antes de quem atende a um só.
            lexical *= Double(hits) / Double(terms.count)
            return (bookmark, lexical, lexical + similarity * 2)
        }
        .sorted { $0.total > $1.total }
    }
}
