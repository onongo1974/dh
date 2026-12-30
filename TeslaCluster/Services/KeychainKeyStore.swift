import Foundation
import Security
import TeslaBLEKeyKit

/// Persists the phone's P-256 BLE key in the iOS Keychain (device-only, no iCloud sync).
enum KeychainKeyStore {
    private static let service = "com.onongo1974.teslacluster.blekey"
    private static let account = "primary"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> TeslaPrivateKey? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return try? TeslaPrivateKey(rawRepresentation: data)
    }

    @discardableResult
    static func loadOrCreate() -> TeslaPrivateKey {
        if let existing = load() { return existing }
        let key = TeslaPrivateKey.generate()
        save(key)
        return key
    }

    static func save(_ key: TeslaPrivateKey) {
        delete()
        var query = baseQuery
        query[kSecValueData as String] = key.rawRepresentation
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess {
            // Retry once by updating in case an entry appeared concurrently.
            SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: key.rawRepresentation] as CFDictionary)
        }
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
