import Foundation

/// Uma imagem salva. Os dados ficam em um arquivo JSON por imagem, fáceis de sincronizar e de ler fora do Kodama.
public struct Picture: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var file: String
    public var width: Int
    public var height: Int
    public var title = ""
    /// O que a pessoa escreveu; a IA parte disso para a descrição.
    public var note = ""
    public var description = ""
    /// "Design/Logo": tema e subtema. Só "Design" também vale.
    public var tags: [String] = []
    public var objects: [String] = []
    /// Da mais presente para a menos presente.
    public var colors: [String] = []
    public var favorite = false
    /// Imagens que foram salvas como um conjunto têm o mesmo valor.
    public var group: String?
    public var source: URL?
    public var added: Date
    public var modified: Date
    public var analyzed = false
    /// Na lixeira desde esta data.
    public var deleted: Date?
    /// Impressão digital do arquivo recebido, para achar repetidas.
    public var hash = ""

    public init(id: String, file: String, width: Int, height: Int, added: Date = .now) {
        self.id = id
        self.file = file
        self.width = width
        self.height = height
        self.added = added
        modified = added
    }

    /// Formato que a busca de links já sabe ler.
    var searchable: Bookmark {
        Bookmark(id: id, name: title, description: ([description, note] + objects).joined(separator: ". "),
                 tags: tags.map { $0.replacingOccurrences(of: "/", with: " ") } + colors, link: URL(string: "about:blank")!)
    }
}

public enum Theme {
    /// Ponto de partida; as tags que a pessoa criar entram na mesma lista.
    public static let defaults: [(String, [String])] = [
        ("Design", ["Logo", "Identidade visual", "Interface", "Pôster", "Tipografia", "Embalagem", "Ícones", "Editorial"]),
        ("Ilustração", ["Personagem", "Cena"]),
        ("Fotografia", ["Retrato", "Produto", "Rua"]),
        ("Arte", ["Pintura", "Escultura", "3D", "Abstrato", "Texturas"]),
        ("Arquitetura", ["Fachadas", "Interiores"]),
        ("Móveis", ["Cadeiras", "Mesas", "Sofás", "Luminárias"]),
        ("Moda", ["Roupas", "Calçados", "Acessórios"]),
        ("Música", ["Capas de disco", "Instrumentos", "Acordes"]),
        ("Jogos", ["Personagens", "Cenários"]),
        ("Natureza", ["Paisagens", "Animais", "Plantas", "Espaço"]),
        ("Comida", ["Pratos", "Doces", "Bebidas"]),
        ("Tecnologia", ["Aparelhos", "Veículos"]),
        ("Esportes", ["Equipamentos"]),
    ]

    public static func all(with used: some Sequence<String>) -> [String] {
        var result = defaults.flatMap { main, subs in [main] + subs.map { "\(main)/\($0)" } }
        for tag in Set(used).sorted() where !result.contains(tag) { result.append(tag) }
        return result
    }

    /// Arruma o que a pessoa digitou: "logo" vira "Design/Logo" se já existir, e "móveis / bancos" vira "Móveis/bancos".
    public static func normalize(_ text: String, known: [String]) -> String? {
        let parts = text.split(separator: "/").map { Text.clean(String($0)) }.filter { !$0.isEmpty }.prefix(2)
        guard let first = parts.first, first.count <= 40 else { return nil }
        func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
        let typed = parts.map(capital).joined(separator: "/")
        if let same = known.first(where: { Text.fold($0) == Text.fold(typed) }) { return same }
        if parts.count == 1 {
            return known.first { $0.contains("/") && Text.fold(String($0.split(separator: "/")[1])) == Text.fold(first) } ?? typed
        }
        let main = known.first { !$0.contains("/") && Text.fold($0) == Text.fold(first) } ?? capital(first)
        return "\(main)/\(capital(parts[1]))"
    }
}
