import Foundation
import Security

/// A chave do Notion fica nas Chaves do macOS, nunca em arquivo.
enum TokenStore {
    private static let base: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "app.kodama.bookmark", kSecAttrAccount: "notion",
    ]

    static func load() -> String? {
        var query = base
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        delete()
        var item = base
        item[kSecValueData] = Data(token.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(base as CFDictionary) }
}
