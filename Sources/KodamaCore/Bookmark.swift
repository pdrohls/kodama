import Foundation

public struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var tags: [String]
    public var link: URL
    public var notionURL: URL?
    public var icon: URL?
    /// Capa da página no Notion, usada como prévia. O endereço expira, mas o caminho identifica a imagem.
    public var cover: URL?

    public var coverKey: String? {
        cover.map { "\($0.host() ?? "")\($0.path())" }
    }

    public init(id: String, name: String, description: String, tags: [String], link: URL, notionURL: URL? = nil, icon: URL? = nil, cover: URL? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.tags = tags
        self.link = link
        self.notionURL = notionURL
        self.icon = icon
        self.cover = cover
    }

    var searchText: String { "\(name). \(description). \(tags.joined(separator: ", "))" }
}

/// O que será salvo: preenchido pela IA, com o que a pessoa escreveu por cima.
public struct Suggestion: Hashable, Sendable {
    public var name: String
    public var description: String
    public var tags: [String]
    public var icon: URL?

    public init(name: String, description: String, tags: [String], icon: URL? = nil) {
        self.name = name
        self.description = description
        self.tags = tags
        self.icon = icon
    }
}

public enum Link {
    /// Reconhece um link colado, com ou sem "https://". Retorna nil para texto de busca.
    public static func parse(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let hasScheme = trimmed.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil
        if !hasScheme, trimmed.contains("://") || trimmed.contains("@") { return nil }
        guard let url = URL(string: hasScheme ? trimmed : "https://" + trimmed),
              let host = url.host(), host.contains("."),
              let tld = host.split(separator: ".").last, tld.count >= 2, tld.allSatisfy(\.isLetter)
        else { return nil }
        return url
    }

    public static func domain(_ url: URL) -> String {
        let host = (url.host() ?? "").lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Chave para achar repetidos: ignora www, barra final, âncora e parâmetros de rastreio.
    public static func key(_ url: URL) -> String {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = (parts?.queryItems ?? [])
            .filter { !$0.name.hasPrefix("utm_") && !["fbclid", "gclid", "igshid", "si", "ref"].contains($0.name) }
            .map { "\($0.name)=\($0.value ?? "")" }
            .sorted()
        var path = parts?.path ?? ""
        while path.hasSuffix("/") { path.removeLast() }
        return domain(url) + path + (query.isEmpty ? "" : "?" + query.joined(separator: "&"))
    }
}
