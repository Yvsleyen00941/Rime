import Foundation
import Security

/// The reader's own Gemini key. It lives in the Keychain of the Mac or iPad it was typed on, and nowhere else.
@MainActor
enum GeminiKey {
    static let page = URL(string: "https://aistudio.google.com/apikey")!
    static let didChange = Notification.Name("GeminiKeyDidChange")

    /// Read once per launch, so the Keychain is asked as little as possible.
    private static var cached: String?

    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.yorben.Rime.gemini",
        kSecAttrAccount: "api-key",
    ]

    /// Whether there is a key, without reading it.
    static var exists: Bool {
        if cached != nil { return true }
        return SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess
    }

    static func read() -> String? {
        if let cached { return cached }
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        cached = String(data: data, encoding: .utf8)
        return cached
    }

    static func save(_ key: String) throws {
        SecItemDelete(item as CFDictionary)
        var new = item
        new[kSecValueData] = Data(key.utf8)
        new[kSecAttrLabel] = "Rime: Gemini key"
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "The key couldn’t be saved in your Keychain.",
            ])
        }
        cached = key
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func remove() {
        SecItemDelete(item as CFDictionary)
        cached = nil
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    #if DEBUG
    /// The self-check runs with a made-up key and never touches the Keychain.
    static func pretend(_ key: String?) { cached = key }
    #endif
}
