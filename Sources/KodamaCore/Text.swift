import Foundation

enum Text {
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }

    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    static func attributes(_ tag: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: "([\\w:-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))") else { return [:] }
        var result: [String: String] = [:]
        for match in regex.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let name = Range(match.range(at: 1), in: tag) else { continue }
            let value = (2...4).lazy.compactMap { Range(match.range(at: $0), in: tag) }.first
            result[tag[name].lowercased()] = value.map { decode(String(tag[$0])) } ?? ""
        }
        return result
    }

    static func stripTags(_ html: String) -> String {
        clean(decode(html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)))
    }

    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        for entity in Set(matches("&#x?[0-9a-f]+;", in: text)) {
            let body = entity.dropFirst(2).dropLast()
            let code = body.lowercased().hasPrefix("x") ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            if let scalar = code.flatMap(Unicode.Scalar.init) {
                result = result.replacingOccurrences(of: entity, with: String(Character(scalar)))
            }
        }
        for (entity, value) in [
            ("&quot;", "\""), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&ndash;", "–"),
            ("&mdash;", "—"), ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&hellip;", "…"), ("&copy;", "©"), ("&amp;", "&"),
        ] { result = result.replacingOccurrences(of: entity, with: value) }
        return result
    }
}
