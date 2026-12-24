import Foundation
import KodamaCore
import Security

/// Um item nas Chaves do macOS. As chaves nunca vão para arquivo.
private nonisolated struct KeychainItem {
    let account: String
    private var base: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.kodama.bookmark", kSecAttrAccount: account]
    }

    func load() -> Data? {
        var query = base
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func save(_ data: Data) -> Bool {
        delete()
        var item = base
        item[kSecValueData] = data
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func delete() { SecItemDelete(base as CFDictionary) }
}

/// Chave do Notion.
nonisolated enum TokenStore {
    private static let item = KeychainItem(account: "notion")
    /// Fora da tela principal: o macOS pode parar aqui para pedir a senha.
    @concurrent static func load() async -> String? { item.load().flatMap { String(data: $0, encoding: .utf8) } }
    static func save(_ token: String) -> Bool { item.save(Data(token.utf8)) }
    static func delete() { item.delete() }
}

/// Chaves do Cloudflare R2.
nonisolated enum CloudKeys {
    private static let item = KeychainItem(account: "r2")
    @concurrent static func load() async -> CloudAccount? { item.load().flatMap { try? JSONDecoder().decode(CloudAccount.self, from: $0) } }
    static func save(_ account: CloudAccount) -> Bool { (try? JSONEncoder().encode(account)).map(item.save) ?? false }
    static func delete() { item.delete() }
}
