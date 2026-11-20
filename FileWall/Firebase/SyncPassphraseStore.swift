import Foundation
import Security

/// Keeps the user's sync passphrase in the Keychain (this device only, readable after
/// first unlock so a background sync can run). Separate from the hidden-vault key and
/// from the `.fwvault` archive passphrase on purpose.
struct SyncPassphraseStore {
    private let service = "com.filewall.sync.passphrase"
    private let account = "primary"

    private var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    var isStored: Bool { read() != nil }

    func store(_ passphrase: String) {
        clear()
        var attrs = base
        attrs[kSecValueData as String] = Data(passphrase.utf8)
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    func read() -> String? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func clear() { SecItemDelete(base as CFDictionary) }
}
