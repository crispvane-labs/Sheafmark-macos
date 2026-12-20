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

        // Prefer the data-protection keychain: it is the only macOS keychain that honours
        // `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and scopes the item to this app's signature.
        // Ad-hoc / unsigned dev builds without a keychain-access-group return `errSecMissingEntitlement`,
        // so fall back to the legacy login keychain while always updating in-place (never delete-before-add).
        var lastStatus = errSecSuccess
        for useDataProtection in [true, false] {
            lastStatus = Self.upsert(data: data, accountID: accountID, slot: slot, useDataProtection: useDataProtection)
            if lastStatus == errSecSuccess {
                if useDataProtection {
                    SecItemDelete(Self.baseQuery(accountID: accountID, slot: slot, useDataProtection: false) as CFDictionary)
                }
                return
            }
        }
        throw KeychainStoreError.osStatus(lastStatus)
    }

    public func readKey(accountID: String, slot: KeychainSlotKind) throws -> String? {
        var lastFailure: OSStatus?
        for useDataProtection in [true, false] {
            var query = Self.baseQuery(accountID: accountID, slot: slot, useDataProtection: useDataProtection)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data {
                return String(data: data, encoding: .utf8)
            }
            if status != errSecItemNotFound && !(useDataProtection && Self.isDataProtectionUnavailable(status)) {
                lastFailure = status
            }
        }
        if let lastFailure {
            throw KeychainStoreError.osStatus(lastFailure)
        }
        return nil
    }

    public func deleteKey(accountID: String, slot: KeychainSlotKind) throws {
        var lastFailure: OSStatus?
        for useDataProtection in [true, false] {
            let query = Self.baseQuery(accountID: accountID, slot: slot, useDataProtection: useDataProtection)
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound &&
                !(useDataProtection && Self.isDataProtectionUnavailable(status)) {
                lastFailure = status
            }
        }
        if let lastFailure {
            throw KeychainStoreError.osStatus(lastFailure)
        }
    }

    // MARK: - Query construction (pure; unit-tested without touching a real keychain)

    static func baseQuery(accountID: String, slot: KeychainSlotKind, useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: slot.rawValue,
            kSecAttrAccount as String: accountID,
            kSecAttrSynchronizable as String: false
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    static func addQuery(data: Data, accountID: String, slot: KeychainSlotKind, useDataProtection: Bool) -> [String: Any] {
        var query = baseQuery(accountID: accountID, slot: slot, useDataProtection: useDataProtection)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = data
        return query
    }

    static func updateAttributes(data: Data) -> [String: Any] {
        [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
    }

    static func isDataProtectionUnavailable(_ status: OSStatus) -> Bool {
        status == errSecMissingEntitlement || status == errSecNotAvailable || status == errSecParam
    }

    /// Update-in-place, then add: the previous key is never deleted before its replacement is safely stored.
    private static func upsert(data: Data, accountID: String, slot: KeychainSlotKind, useDataProtection: Bool) -> OSStatus {
        let match = baseQuery(accountID: accountID, slot: slot, useDataProtection: useDataProtection)
        let updateStatus = SecItemUpdate(match as CFDictionary, updateAttributes(data: data) as CFDictionary)
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        guard updateStatus == errSecItemNotFound else {
            return updateStatus
        }
        return SecItemAdd(
            addQuery(data: data, accountID: accountID, slot: slot, useDataProtection: useDataProtection) as CFDictionary,
            nil
        )
    }
}
