import Foundation
import Security

/// Код датчика вдома — у Keychain, а не в налаштуваннях: так він зашифрований і не потрапляє в резервні копії.
/// Доступний після першого розблокування (потрібно для оновлення у фоні) і лише на цьому iPhone.
enum Secret {
    private static let udKey = "powerKey"      // тут код лежав до 1.0.4.4
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "ua.svitlo.power",
         kSecAttrAccount as String: "code"]
    }

    static var powerKey: String {
        get {
            var q = query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
               let s = String(data: d, encoding: .utf8), !s.isEmpty { return s }
            // код із попередньої версії: переносимо в Keychain
            guard let old = UserDefaults.standard.string(forKey: udKey), !old.isEmpty else { return "" }
            if store(old) { UserDefaults.standard.removeObject(forKey: udKey) }
            return old
        }
        set {
            if newValue.isEmpty {
                SecItemDelete(query as CFDictionary)
                UserDefaults.standard.removeObject(forKey: udKey)
            } else if store(newValue) {
                UserDefaults.standard.removeObject(forKey: udKey)
            } else {
                // Keychain недоступний (непідписана збірка в симуляторі) — інакше код загубився б
                UserDefaults.standard.set(newValue, forKey: udKey)
            }
        }
    }

    private static func store(_ s: String) -> Bool {
        let v: [String: Any] = [kSecValueData as String: Data(s.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let st = SecItemUpdate(query as CFDictionary, v as CFDictionary)
        if st == errSecSuccess { return true }
        guard st == errSecItemNotFound else { return false }
        return SecItemAdd(query.merging(v) { _, b in b } as CFDictionary, nil) == errSecSuccess
    }
}
