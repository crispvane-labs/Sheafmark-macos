import Foundation
import XCTest
@testable import SheafmarkCore

final class SheafmarkAppearanceSettingsTests: XCTestCase {

    func testAppearanceModeMapsToNativeMacOSColourSchemesAndToggleTransitions() {
        // Default `.system` defers to macOS System Settings (`nil` NSAppearance override).
        XCTAssertNil(AppAppearanceMode.system.nsAppearanceNameRawValue)
        XCTAssertTrue(AppAppearanceMode.system.effectiveIsDarkMode(systemIsDark: true))
        XCTAssertFalse(AppAppearanceMode.system.effectiveIsDarkMode(systemIsDark: false))

        // Flipping Dark Mode ON selects native macOS Dark Aqua regardless of macOS system state.
        let darkMode = AppAppearanceMode.fromDarkModeToggle(true)
        XCTAssertEqual(darkMode, .dark)
        XCTAssertEqual(darkMode.nsAppearanceNameRawValue, "NSAppearanceNameDarkAqua")
        XCTAssertTrue(darkMode.effectiveIsDarkMode(systemIsDark: false))
        XCTAssertTrue(darkMode.effectiveIsDarkMode(systemIsDark: true))

        // Flipping Dark Mode OFF selects native macOS Light Aqua regardless of macOS system state.
        let lightMode = AppAppearanceMode.fromDarkModeToggle(false)
        XCTAssertEqual(lightMode, .light)
        XCTAssertEqual(lightMode.nsAppearanceNameRawValue, "NSAppearanceNameAqua")
        XCTAssertFalse(lightMode.effectiveIsDarkMode(systemIsDark: true))
        XCTAssertFalse(lightMode.effectiveIsDarkMode(systemIsDark: false))
    }

    func testMonochromeBlackWhitePaletteTokensKeepOnlyBlueAccentAndCrispOutlines() {
        let lightPalette = AppAppearanceMode.light.resolvedMonochromePalette(systemIsDark: true)
        XCTAssertFalse(lightPalette.isDarkMode)
        XCTAssertEqual(lightPalette.surfaceWhiteChannel, 1.0)
        XCTAssertEqual(lightPalette.foregroundWhiteChannel, 0.0)
        XCTAssertGreaterThanOrEqual(lightPalette.primaryOutlineOpacity, 0.8)
        XCTAssertEqual(lightPalette.accentColorName, "blue")

        let darkPalette = AppAppearanceMode.dark.resolvedMonochromePalette(systemIsDark: false)
        XCTAssertTrue(darkPalette.isDarkMode)
        XCTAssertEqual(darkPalette.surfaceWhiteChannel, 0.0)
        XCTAssertEqual(darkPalette.foregroundWhiteChannel, 1.0)
        XCTAssertGreaterThanOrEqual(darkPalette.primaryOutlineOpacity, 0.8)
        XCTAssertEqual(darkPalette.accentColorName, "blue")

        XCTAssertEqual(AppAppearanceMode.system.resolvedMonochromePalette(systemIsDark: true), .dark)
        XCTAssertEqual(AppAppearanceMode.system.resolvedMonochromePalette(systemIsDark: false), .light)
    }

    func testAppearanceModeMenuLabelsAndActiveTickPrefix() {
        XCTAssertEqual(AppAppearanceMode.system.menuLabel, "Auto mode")
        XCTAssertEqual(AppAppearanceMode.light.menuLabel, "Light mode")
        XCTAssertEqual(AppAppearanceMode.dark.menuLabel, "Dark mode")

        XCTAssertEqual(AppAppearanceMode.system.menuLabel(isActive: false), "Auto mode")
        XCTAssertEqual(AppAppearanceMode.system.menuLabel(isActive: true), "✓ Auto mode")
        XCTAssertEqual(AppAppearanceMode.light.menuLabel(isActive: true), "✓ Light mode")
        XCTAssertEqual(AppAppearanceMode.dark.menuLabel(isActive: true), "✓ Dark mode")
    }

    func testMenuBarTitleSorterAlphabetizesHelpRowAndDetectsAppMenuSettingsItems() {
        let unsorted = ["Sheafmark", "File", "Edit", "View", "Settings", "Window", "Help"]
        let sorted = MenuBarTitleSorter.sortMenuBarPreservingAppMenu(unsorted)
        XCTAssertEqual(sorted, ["Sheafmark", "Edit", "File", "Help", "Settings", "View", "Window"])

        // Also handles Format menu and mixed casing cleanly while keeping leading App Menu at index 0.
        let withFormat = ["Sheafmark", "Window", "format", "Help", "Settings", "Edit", "File", "View"]
        XCTAssertEqual(
            MenuBarTitleSorter.sortMenuBarPreservingAppMenu(withFormat),
            ["Sheafmark", "Edit", "File", "format", "Help", "Settings", "View", "Window"]
        )

        XCTAssertTrue(MenuBarTitleSorter.isAppMenuSettingsItemTitle("Settings…"))
        XCTAssertTrue(MenuBarTitleSorter.isAppMenuSettingsItemTitle("Settings..."))
        XCTAssertTrue(MenuBarTitleSorter.isAppMenuSettingsItemTitle("Preferences…"))
        XCTAssertFalse(MenuBarTitleSorter.isAppMenuSettingsItemTitle("About Sheafmark"))
        XCTAssertFalse(MenuBarTitleSorter.isAppMenuSettingsItemTitle("Quit Sheafmark"))
    }

    func testStandardizedMacOSHelpMenuIsAlphabeticalAndOmitsProhibitedItems() {
        let items = StandardizedHelpMenuCatalog.macOSAlphabeticalItemTitles
        XCTAssertEqual(items, [
            "Features and Usage guide",
            "Legal & Licenses",
            "Privacy & Security",
            "Report a Concern",
            "Shortcut Keys",
            "Third Party Notices & Consent"
        ])

        for idx in 1..<items.count {
            XCTAssertEqual(
                items[idx - 1].localizedCaseInsensitiveCompare(items[idx]),
                .orderedAscending,
                "Help menu item '\(items[idx - 1])' must precede '\(items[idx])'"
            )
        }

        for prohibited in StandardizedHelpMenuCatalog.prohibitedMacOSHelpItemTitles {
            XCTAssertFalse(items.contains(prohibited), "Prohibited macOS Help item found: \(prohibited)")
        }

        // Shortcut registry Help titles match the standardized Help menu 1:1.
        let helpActionTitles = AppShortcutAction.alphabeticalActions
            .filter { $0.appArea == "Help" }
            .map(\.displayTitle)
        XCTAssertEqual(helpActionTitles, items)
    }

    func testWorkspaceSettingsStorePersistsAppearanceModeAndMigratesLegacyPayloads() throws {
        let suiteName = "au.com.sheafmark.tests.appearance.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated UserDefaults suite.")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = WorkspaceSettingsStore(userDefaults: defaults)

        // 1. Fresh store defaults to matching macOS System Appearance.
        XCTAssertEqual(store.loadPreferences().appearanceMode, .system)

        // 2. Round-trip `.dark` and `.light` cleanly.
        var prefs = store.loadPreferences()
        prefs.appearanceMode = .dark
        prefs.monthlyAUDCeiling = 45.0
        store.savePreferences(prefs)
        XCTAssertEqual(store.loadPreferences().appearanceMode, .dark)
        XCTAssertEqual(store.loadPreferences().monthlyAUDCeiling, 45.0)

        prefs.appearanceMode = .light
        store.savePreferences(prefs)
        XCTAssertEqual(store.loadPreferences().appearanceMode, .light)

        // 3. Verify backward compatibility when decoding a real legacy `v1` JSON payload without `appearanceMode`.
        let samplePrefs = WorkspacePersistedPreferences(
            consentedHosts: ["generativelanguage.googleapis.com"],
            monthlyAUDCeiling: 35.0,
            activeClassificationScheme: .anzsrc2020CCBY4,
            isNotesListVisible: true,
            isConversationVisible: true,
            isInspectorVisible: false,
            appearanceMode: .dark
        )
        let encoded = try JSONEncoder().encode(samplePrefs)
        var rawDict = try XCTUnwrap(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        rawDict.removeValue(forKey: "appearanceMode")
        let legacyData = try JSONSerialization.data(withJSONObject: rawDict)

        defaults.set(legacyData, forKey: WorkspaceSettingsStore.preferencesDefaultsKey)
        let migrated = store.loadPreferences()
        XCTAssertEqual(migrated.appearanceMode, .system)
        XCTAssertEqual(migrated.activeClassificationScheme, .anzsrc2020CCBY4)
        XCTAssertEqual(migrated.consentedHosts, ["generativelanguage.googleapis.com"])
        XCTAssertEqual(migrated.monthlyAUDCeiling, 35.0)
        XCTAssertFalse(migrated.isInspectorVisible)
    }
}
