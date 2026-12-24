import Foundation

/// Vocabulário português/inglês de design: faz "fundo" encontrar "background" sem depender do modelo.
enum Concepts {
    static let groups: [Set<String>] = [
        "background fundo wallpaper gradient gradiente degrade textura texture pattern padrao shader noise",
        "icon icone icons simbolo",
        "font fonte tipografia typography typeface letra",
        "color cor cores paleta palette tint",
        "illustration ilustracao desenho",
        "image imagem foto fotografia photo stock",
        "mockup mockups",
        "video filme",
        "animation animacao animado motion movimento lottie",
        "job vaga emprego trabalho carreira freelance hiring",
        "resume curriculo cv ats",
        "portfolio portifolio case",
        "inspiration inspiracao referencia reference galeria gallery showcase",
        "tool ferramenta gerador generator conversor converter editor",
        "article artigo blog texto leitura guia guide",
        "course curso aula aprender tutorial mentoria learn",
        "book livro ebook",
        "code codigo programacao developer dev github",
        "component componente ui interface",
        "mobile app aplicativo ios android celular",
        "ai ia prompt llm",
        "agency agencia estudio studio",
        "logo marca branding identidade",
        "3d tridimensional",
        "plugin extensao extension",
        "game jogo pixel",
        "pdf documento",
        "footer rodape",
        "azul azuis blue", "verde green", "vermelho red", "amarelo yellow", "laranja orange", "roxo purple", "rosa pink",
        "preto black", "branco white", "cinza gray grey", "marrom marrons brown", "bege beige",
        "poster cartaz", "cadeira poltrona chair", "embalagem packaging",
        "landing lp",
    ].map { Set($0.split(separator: " ").map(String.init)) }

    static let stopwords: Set<String> = Set("""
        a o as os um uma uns umas de do da dos das em no na nos nas por para pra pro com sem que e ou eu me meu minha se \
        preciso precisava quero queria gostaria busco procuro procurar achar encontrar ache encontre mostra mostre liste lista \
        link links site sites pagina projeto projetos criar fazer usar ter tem algo algum alguma alguns algumas coisa coisas \
        the an of for to in on with and or i need want find show some website page my
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        if short.count >= 3, long == short + "s" || long == short + "es" { return true }
        return short.count >= 5 && long.count - short.count <= 3 && long.hasPrefix(short.dropLast())
    }

    static func synonyms(of word: String) -> Set<String> {
        groups.filter { $0.contains { same($0, word) } }.reduce(into: []) { $0.formUnion($1) }
    }
}
