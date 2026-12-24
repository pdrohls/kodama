import Foundation

/// Acha as imagens por trás de um link: a própria imagem, as fotos de um post do X ou a imagem principal de uma página.
public enum PictureLink {
    public enum Failure: LocalizedError {
        case unreachable, nothing, tooBig
        public var errorDescription: String? {
            switch self {
            case .unreachable: "Não consegui abrir este link. Se for um post, ele pode ser privado."
            case .nothing: "Não encontrei imagens neste link."
            case .tooBig: "Esta imagem é grande demais."
            }
        }
    }

    struct Found: Sendable { var images: [Data] }
    static let limit = 60_000_000

    static func fetch(_ url: URL) async throws -> Found {
        if let id = postID(url) {
            var images: [Data] = []
            for image in await PostReader.images(id) { if let (data, _) = try? await load(image) { images.append(data) } }
            guard !images.isEmpty else { throw Failure.nothing }
            return Found(images: images)
        }
        let (data, base) = try await load(url)
        if ImageTools.prepare(data) != nil { return Found(images: [data]) }
        guard let image = mainImage(String(decoding: data.prefix(2_000_000), as: UTF8.self), base: base) else { throw Failure.nothing }
        let (picture, _) = try await load(image)
        guard ImageTools.prepare(picture) != nil else { throw Failure.nothing }
        return Found(images: [picture])
    }

    static func postID(_ url: URL) -> String? {
        guard ["x.com", "twitter.com", "mobile.twitter.com", "mobile.x.com"].contains(Link.domain(url)) else { return nil }
        return url.path().firstMatch(of: /\/status(?:es)?\/(\d{5,25})/).map { String($0.output.1) }
    }

    static func mainImage(_ html: String, base: URL) -> URL? {
        var found: [String: String] = [:]
        for tag in Text.matches("<meta\\b[^>]*>", in: html) {
            let attributes = Text.attributes(tag)
            if let key = (attributes["property"] ?? attributes["name"])?.lowercased(), let content = attributes["content"], !content.isEmpty, found[key] == nil {
                found[key] = content
            }
        }
        return ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src"].lazy
            .compactMap { found[$0] }.compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            .first { ["http", "https"].contains($0.scheme) }
    }

    private static func load(_ url: URL) async throws -> (Data, URL) {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = "https"
        var request = URLRequest(url: parts?.url ?? url, timeoutInterval: 30)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        guard let (file, response) = try? await URLSession.shared.download(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unreachable }
        defer { try? FileManager.default.removeItem(at: file) }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= limit else { throw Failure.tooBig }
        return (try Data(contentsOf: file), response.url ?? url)
    }
}
