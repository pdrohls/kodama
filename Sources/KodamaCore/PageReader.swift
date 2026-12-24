import Foundation
import ImageIO

public struct PageInfo: Sendable, Hashable {
    public var url: URL
    public var title = ""
    public var siteName = ""
    public var description = ""
    public var text = ""
    /// Ícone que já foi conferido e abre de verdade.
    public var icon: URL?
    var iconCandidates: [URL] = []

    public init(url: URL) { self.url = url }

    /// Nome curto: o do site na página inicial, o título da página nas demais.
    public var shortName: String {
        let isHome = url.path().isEmpty || url.path() == "/"
        let domain = Link.domain(url)
        let root = domain.split(separator: ".").dropLast().last.map(String.init) ?? domain
        func compact(_ text: String) -> String { Text.words(text).joined() }
        let segments = title
            .replacingOccurrences(of: isHome ? " [|–—·-] |: " : " [|–—·-] ", with: "\u{1}", options: .regularExpression)
            .components(separatedBy: "\u{1}")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let fallback = siteName.isEmpty ? root.prefix(1).uppercased() + root.dropFirst() : siteName

        if isHome {
            if !siteName.isEmpty { return siteName }
            if let match = segments.first(where: { compact($0).contains(compact(root)) }), match.count <= 40 { return match }
            return segments.first.map { String($0.prefix(80)) } ?? fallback
        }
        // Nas páginas internas, tira só o nome do site: "GitHub - lucide" vira "lucide".
        let own = segments.filter { ![compact(root), compact(siteName)].contains(compact($0)) }
        return own.isEmpty ? fallback : String(own.joined(separator: " - ").prefix(80))
    }
}

public struct PageReader: Sendable {
    public init() {}

    /// Nunca falha: se a página não abrir, sobra pelo menos o domínio.
    public func read(_ url: URL) async -> PageInfo {
        let answer = await Self.fetch(url)
        var page = PageInfo(url: url)
        if let answer {
            page = Self.parse(answer.html, url: url, base: answer.base)
            if !answer.ok {
                // Página de erro: o texto não descreve o link, mas o ícone do site continua valendo.
                let icons = page.iconCandidates
                page = PageInfo(url: url)
                page.iconCandidates = icons
            }
        }
        let base = answer?.base ?? url
        let root = base.host().flatMap { URL(string: "https://\($0)/") }
        let common = ["favicon.ico", "favicon.png", "favicon.svg", "apple-touch-icon.png"].compactMap { URL(string: $0, relativeTo: root)?.absoluteURL }
        page.icon = await Self.firstWorking(page.iconCandidates)
        // O link interno pode ter morrido, mas a página inicial costuma ter o ícone.
        if page.icon == nil, let root, base.path().count > 1, let home = await Self.fetch(root) {
            page.icon = await Self.firstWorking(Self.parse(home.html, url: root, base: home.base).iconCandidates)
        }
        if page.icon == nil, answer != nil { page.icon = await Self.firstWorking(common) }
        return page
    }

    private static func fetch(_ url: URL) async -> (html: String, base: URL, ok: Bool)? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        var request = URLRequest(url: parts?.url ?? url, timeoutInterval: 12)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent")
        request.setValue("pt-BR,pt;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        let isPage = http.mimeType?.contains("html") ?? true
        let head = isPage ? data.prefix(1_500_000) : Data()
        let isLatin = http.textEncodingName?.lowercased().contains("8859") ?? false
        let html = isLatin ? String(data: head, encoding: .isoLatin1) ?? "" : String(decoding: head, as: UTF8.self)
        return (html, http.url ?? url, isPage && (200..<300).contains(http.statusCode))
    }

    /// Muitos sites apontam para um ícone que não existe mais; só vale o que é mesmo uma imagem.
    private static func firstWorking(_ candidates: [URL]) async -> URL? {
        for candidate in candidates.prefix(5) {
            let request = URLRequest(url: candidate, timeoutInterval: 10)
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200, isImage(data) {
                return candidate
            }
        }
        return nil
    }

    /// Olha o conteúdo, porque muitos servidores informam o tipo errado.
    static func isImage(_ data: Data) -> Bool {
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 { return true }
        let start = String(decoding: data.prefix(1000), as: UTF8.self).lowercased()
        return start.contains("<svg") && !start.contains("<html")
    }

    static func parse(_ html: String, url: URL, base: URL) -> PageInfo {
        var page = PageInfo(url: url)
        var meta: [String: String] = [:]
        for tag in Text.matches("<meta\\b[^>]*>", in: html) {
            let attributes = Text.attributes(tag)
            guard let key = (attributes["property"] ?? attributes["name"])?.lowercased(),
                  let content = attributes["content"], !content.isEmpty, meta[key] == nil else { continue }
            meta[key] = Text.clean(content)
        }
        let titleTag = Text.matches("<title\\b[^>]*>[\\s\\S]*?</title>", in: html).first.map(Text.stripTags) ?? ""
        page.title = meta["og:title"] ?? (titleTag.isEmpty ? meta["twitter:title"] ?? "" : titleTag)
        page.siteName = meta["og:site_name"] ?? meta["application-name"] ?? ""
        page.description = meta["description"] ?? meta["og:description"] ?? meta["twitter:description"] ?? ""

        var icons: [(rank: Int, url: URL)] = []
        for tag in Text.matches("<link\\b[^>]*>", in: html) {
            let attributes = Text.attributes(tag)
            guard let rel = attributes["rel"]?.lowercased(), rel.contains("icon"), !rel.contains("mask"),
                  let href = attributes["href"],
                  let icon = URL(string: href, relativeTo: base)?.absoluteURL, icon.scheme == "https" else { continue }
            let rank = rel.contains("apple-touch") ? 0 : icon.pathExtension == "png" ? 1 : icon.pathExtension == "svg" ? 2 : 3
            icons.append((rank, icon))
        }
        page.iconCandidates = icons.sorted { $0.rank < $1.rank }.map(\.url)

        let body = html.replacingOccurrences(
            of: "<(script|style|noscript|svg|head)\\b[\\s\\S]*?</\\1>", with: " ",
            options: [.regularExpression, .caseInsensitive])
        page.text = String(Text.stripTags(body).prefix(2500))
        return page
    }
}
