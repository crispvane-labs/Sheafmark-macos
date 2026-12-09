import Foundation
import Security

public enum KeychainSlotKind: String, Sendable {
    case standardChatKey = "au.com.sheafmark.macos.keys"
    case isolatedAIMemoryPaidOverride = "au.com.sheafmark.macos.ai-memory-override"
}

public enum KeychainStoreError: Error, Equatable, Sendable {
    case emptyKey
    case osStatus(OSStatus)
}

/// macOS Keychain wrapper storing user-entered keys strictly on this device (`WhenUnlockedThisDeviceOnly`), with zero preset keys.
public struct KeychainStore: Sendable {
    public static let hasPresetBundledKeys = false

    public init() {}

    public func saveKey(_ secret: String, accountID: String, slot: KeychainSlotKind) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw KeychainStoreError.emptyKey
        }
        let data = Data(trimmed.utf8)

        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.rawValue,
            kSecAttrAccount as String: accountID
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.rawValue,
            kSecAttrAccount as String: accountID,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainStoreError.osStatus(status)
        }
    }

    public func readKey(accountID: String, slot: KeychainSlotKind) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.rawValue,
            kSecAttrAccount as String: accountID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainStoreError.osStatus(status)
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteKey(accountID: String, slot: KeychainSlotKind) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.rawValue,
            kSecAttrAccount as String: accountID
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainStoreError.osStatus(status)
        }
    }
}
