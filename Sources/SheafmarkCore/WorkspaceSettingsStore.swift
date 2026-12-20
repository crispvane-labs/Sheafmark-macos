import Foundation

/// Controls how Sheafmark applies native macOS Light Mode (`NSAppearance.Name.aqua`) and Dark Mode (`NSAppearance.Name.darkAqua`) colour schemes.
public enum AppAppearanceMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .system: return "Auto mode (Match macOS System Appearance)"
        case .light: return "Light mode (macOS Aqua)"
        case .dark: return "Dark mode (macOS Dark Aqua)"
        }
    }

    /// Standard menu title inside `Settings` -> `Switch Light/Dark modes`.
    public var menuLabel: String {
        switch self {
        case .system: return "Auto mode"
        case .light: return "Light mode"
        case .dark: return "Dark mode"
        }
    }

    /// Prepends `✓ ` when active/selected without ever duplicating the tick symbol.
    public func menuLabel(isActive: Bool) -> String {
        guard isActive else { return menuLabel }
        return menuLabel.hasPrefix("✓") ? menuLabel : "✓ \(menuLabel)"
    }

    /// Native AppKit `NSAppearance.Name` raw string (`nil` lets macOS follow System Settings automatically).
    public var nsAppearanceNameRawValue: String? {
        switch self {
        case .system: return nil
        case .light: return "NSAppearanceNameAqua"
        case .dark: return "NSAppearanceNameDarkAqua"
        }
    }

    /// Resolves whether Dark Mode is currently active, using the current macOS system appearance when set to `.system`.
    public func effectiveIsDarkMode(systemIsDark: Bool) -> Bool {
        switch self {
        case .system: return systemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    /// Returns the explicit `.dark` or `.light` mode when the user flips the Dark Mode toggle ON/OFF in Settings.
    public static func fromDarkModeToggle(_ isDarkModeEnabled: Bool) -> AppAppearanceMode {
        isDarkModeEnabled ? .dark : .light
    }

    /// Resolves the strict monochrome Black/White + Blue Accent palette for Light or Dark mode.
    public func resolvedMonochromePalette(systemIsDark: Bool) -> MonochromePaletteTokens {
        effectiveIsDarkMode(systemIsDark: systemIsDark) ? .dark : .light
    }
}

/// Pure Black/White surface, foreground, and outline tokens for Light and Dark modes, keeping only blue interactive accents as blue.
public struct MonochromePaletteTokens: Sendable, Equatable {
    public let isDarkMode: Bool
    /// Normalized sRGB channel (`1.0` = pure white, `0.0` = pure black).
    public let surfaceWhiteChannel: Double
    /// Normalized sRGB channel (`0.0` = pure black, `1.0` = pure white).
    public let foregroundWhiteChannel: Double
    public let secondaryForegroundOpacity: Double
    public let primaryOutlineOpacity: Double
    public let subtleOutlineOpacity: Double
    public let accentColorName: String

    public static let light = MonochromePaletteTokens(
        isDarkMode: false,
        surfaceWhiteChannel: 1.0,
        foregroundWhiteChannel: 0.0,
        secondaryForegroundOpacity: 0.78,
        primaryOutlineOpacity: 0.85,
        subtleOutlineOpacity: 0.32,
        accentColorName: "blue"
    )

    public static let dark = MonochromePaletteTokens(
        isDarkMode: true,
        surfaceWhiteChannel: 0.0,
        foregroundWhiteChannel: 1.0,
        secondaryForegroundOpacity: 0.80,
        primaryOutlineOpacity: 0.85,
        subtleOutlineOpacity: 0.38,
        accentColorName: "blue"
    )
}

/// Deterministic alphabetical sorter for macOS top-level menu bar items on the same row as `Help`,
/// preserving index `0` (the macOS Application Menu) while sorting indices `1...` A -> Z.
public enum MenuBarTitleSorter {
    /// Returns the sorted permutation indices (`0..<titles.count`) for top-level menu items on the `Help` row.
    public static func sortedIndices(forTopLevelRowTitles titles: [String]) -> [Int] {
        titles.indices.sorted { lhs, rhs in
            let order = titles[lhs].localizedCaseInsensitiveCompare(titles[rhs])
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs < rhs
        }
    }

    /// Sorts all top-level menu titles after the leading Application Menu (index 0) alphabetically.
    public static func sortMenuBarPreservingAppMenu(_ allMainMenuTitles: [String]) -> [String] {
        guard allMainMenuTitles.count > 2 else { return allMainMenuTitles }
        let appTitle = allMainMenuTitles[0]
        let rowTitles = Array(allMainMenuTitles.dropFirst())
        let order = sortedIndices(forTopLevelRowTitles: rowTitles)
        return [appTitle] + order.map { rowTitles[$0] }
    }

    /// Identifies Settings / Preferences entries inside the Application Menu so they can be removed
    /// when `Settings` lives on the top-level menu bar row alongside `Help`.
    public static func isAppMenuSettingsItemTitle(_ title: String) -> Bool {
        let normalized = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "…", with: "")
            .replacingOccurrences(of: "...", with: "")
            .lowercased()
        return normalized == "settings" || normalized == "preferences"
    }
}

/// Standardized macOS `Help` menu specification aligned with Antigravity's Master Blueprint:
/// native `Search Help` stays fixed at top, followed strictly alphabetically by the 6 Help sheets below
/// (with `About Sheafmark` placed under the leading `Sheafmark` app menu and Search Operator Help items omitted).
public enum StandardizedHelpMenuCatalog {
    public static let macOSAlphabeticalItemTitles: [String] = [
        "Features and Usage guide",
        "Legal & Licenses",
        "Privacy & Security",
        "Report a Concern",
        "Shortcut Keys",
        "Third Party Notices & Consent"
    ]

    public static let prohibitedMacOSHelpItemTitles: Set<String> = [
        "About",
        "About Sheafmark",
        "Insert Search Operator",
        "Search Operator & Command Reference",
        "Search Operators & Commands Reference"
    ]
}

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
    public var appearanceMode: AppAppearanceMode
    public var shortcutPreferences: AppShortcutPreferences

    private enum CodingKeys: String, CodingKey {
        case modelPreferences
        case apiKeyMetadataRows
        case consentedHosts
        case monthlyAUDCeiling
        case activeClassificationScheme
        case isNotesListVisible
        case isConversationVisible
        case isInspectorVisible
        case appearanceMode
        case shortcutPreferences
    }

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
        isInspectorVisible: Bool = true,
        appearanceMode: AppAppearanceMode = .system,
        shortcutPreferences: AppShortcutPreferences = .vanillaDefault
    ) {
        self.modelPreferences = modelPreferences
        self.apiKeyMetadataRows = apiKeyMetadataRows
        self.consentedHosts = consentedHosts
        self.monthlyAUDCeiling = monthlyAUDCeiling
        self.activeClassificationScheme = activeClassificationScheme
        self.isNotesListVisible = isNotesListVisible
        self.isConversationVisible = isConversationVisible
        self.isInspectorVisible = isInspectorVisible
        self.appearanceMode = appearanceMode
        self.shortcutPreferences = shortcutPreferences
    }

    /// Backward-compatible decoder so existing `workspacePreferencesV1` payloads without `appearanceMode` or `shortcutPreferences` migrate cleanly.
    public init(from decoder: any Decoder) throws {
        let defaults = WorkspacePersistedPreferences()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.modelPreferences = try container.decodeIfPresent(ModelDropdownPreferences.self, forKey: .modelPreferences) ?? defaults.modelPreferences
        self.apiKeyMetadataRows = try container.decodeIfPresent([APIKeyProfileRow].self, forKey: .apiKeyMetadataRows) ?? defaults.apiKeyMetadataRows
        self.consentedHosts = try container.decodeIfPresent([String].self, forKey: .consentedHosts) ?? defaults.consentedHosts
        self.monthlyAUDCeiling = try container.decodeIfPresent(Double.self, forKey: .monthlyAUDCeiling) ?? defaults.monthlyAUDCeiling
        self.activeClassificationScheme = try container.decodeIfPresent(ClassificationScheme.self, forKey: .activeClassificationScheme) ?? defaults.activeClassificationScheme
        self.isNotesListVisible = try container.decodeIfPresent(Bool.self, forKey: .isNotesListVisible) ?? defaults.isNotesListVisible
        self.isConversationVisible = try container.decodeIfPresent(Bool.self, forKey: .isConversationVisible) ?? defaults.isConversationVisible
        self.isInspectorVisible = try container.decodeIfPresent(Bool.self, forKey: .isInspectorVisible) ?? defaults.isInspectorVisible
        self.appearanceMode = try container.decodeIfPresent(AppAppearanceMode.self, forKey: .appearanceMode) ?? .system
        self.shortcutPreferences = try container.decodeIfPresent(AppShortcutPreferences.self, forKey: .shortcutPreferences) ?? .vanillaDefault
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
