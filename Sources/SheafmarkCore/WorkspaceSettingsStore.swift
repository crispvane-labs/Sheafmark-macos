import Foundation

/// Persists non-secret workspace preferences in `UserDefaults` (`PrivacyInfo.xcprivacy` required-reason `CA92.1`).
/// Raw API keys are NEVER stored here — they reside strictly in the local macOS Keychain (`This Device Only`).
public struct WorkspacePersistedPreferences: Sendable, Equatable, Codable {
    public var modelPreferences: ModelDropdownPreferences
    public var apiKeyMetadataRows: [APIKeyProfileRow]
    public var consentedHosts: [String]
    public var monthlyAUDCeiling: Double
    public var activeClassificationScheme: ClassificationScheme
    public var isNotesListVisible: Bool
    public var isConversationVisible: Bool
    public var isInspectorVisible: Bool

    public init(
        modelPreferences: ModelDropdownPreferences = ModelDropdownPreferences(
            orderedModelIDs: [
                "apple-foundation-on-device",
                "gemini-flash-free-tier",
                "claude-sonnet-paid",
                "gemini-pro-paid",
                "gpt-flagship-paid"
            ]
        ),
        apiKeyMetadataRows: [APIKeyProfileRow] = [],
        consentedHosts: [String] = [],
        monthlyAUDCeiling: Double = 20.0,
        activeClassificationScheme: ClassificationScheme = .lcc,
        isNotesListVisible: Bool = true,
        isConversationVisible: Bool = true,
        isInspectorVisible: Bool = true
    ) {
        self.modelPreferences = modelPreferences
        self.apiKeyMetadataRows = apiKeyMetadataRows
        self.consentedHosts = consentedHosts
        self.monthlyAUDCeiling = monthlyAUDCeiling
        self.activeClassificationScheme = activeClassificationScheme
        self.isNotesListVisible = isNotesListVisible
        self.isConversationVisible = isConversationVisible
        self.isInspectorVisible = isInspectorVisible
    }

    public var paneVisibilityState: WorkspacePaneVisibilityState {
        WorkspacePaneVisibilityState(
            isNotesListVisible: isNotesListVisible,
            isConversationVisible: isConversationVisible,
            isInspectorVisible: isInspectorVisible
        )
    }
}

public final class WorkspaceSettingsStore: @unchecked Sendable {
    public static let preferencesDefaultsKey = "au.com.sheafmark.macos.workspacePreferencesV1"
    public static let vaultBookmarkDefaultsKey = "au.com.sheafmark.macos.vaultFolderBookmarkV1"

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    public func loadPreferences() -> WorkspacePersistedPreferences {
        guard let data = userDefaults.data(forKey: Self.preferencesDefaultsKey),
              let decoded = try? JSONDecoder().decode(WorkspacePersistedPreferences.self, from: data) else {
            return WorkspacePersistedPreferences()
        }
        return decoded
    }

    public func savePreferences(_ prefs: WorkspacePersistedPreferences) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(prefs) else { return }
        userDefaults.set(data, forKey: Self.preferencesDefaultsKey)
    }

    /// Saves a macOS security-scoped bookmark (falling back to a standard bookmark in headless tests) for the user's Vault folder.
    public func saveVaultFolderBookmark(for url: URL) {
        let bookmarkData: Data?
        if let scoped = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            bookmarkData = scoped
        } else {
            bookmarkData = try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        if let bookmarkData {
            userDefaults.set(bookmarkData, forKey: Self.vaultBookmarkDefaultsKey)
        }
    }

    /// Resolves the persisted Vault folder bookmark and refreshes stale bookmark bytes when needed.
    public func resolveVaultFolderBookmark() -> (url: URL, isSecurityScoped: Bool)? {
        guard let data = userDefaults.data(forKey: Self.vaultBookmarkDefaultsKey) else {
            return nil
        }
        var isStale = false
        if let scopedURL = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            if isStale {
                saveVaultFolderBookmark(for: scopedURL)
            }
            return (scopedURL, true)
        }
        if let plainURL = try? URL(
            resolvingBookmarkData: data,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            if isStale {
                saveVaultFolderBookmark(for: plainURL)
            }
            return (plainURL, false)
        }
        return nil
    }

    public func clearAll() {
        userDefaults.removeObject(forKey: Self.preferencesDefaultsKey)
        userDefaults.removeObject(forKey: Self.vaultBookmarkDefaultsKey)
    }
}
