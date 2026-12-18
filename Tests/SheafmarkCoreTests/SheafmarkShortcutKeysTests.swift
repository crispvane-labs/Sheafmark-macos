import XCTest
@testable import SheafmarkCore

final class SheafmarkShortcutKeysTests: XCTestCase {
    func testVanillaDefaultAssignsNoShortcutKeysAcrossAllAppElements() {
        let suiteName = "au.com.sheafmark.tests.shortcuts.vanilla.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = WorkspaceSettingsStore(userDefaults: defaults)
        let loaded = store.loadPreferences()

        XCTAssertEqual(loaded.shortcutPreferences, .vanillaDefault)
        XCTAssertEqual(loaded.shortcutPreferences.assignedCount, 0)
        XCTAssertTrue(loaded.shortcutPreferences.bindingsByActionID.isEmpty)

        for action in AppShortcutAction.allCases {
            XCTAssertNil(loaded.shortcutPreferences.binding(for: action))
            XCTAssertEqual(loaded.shortcutPreferences.displayLabel(for: action), "Not assigned")
        }
    }

    func testHelpShortcutKeysGuideListsAllElementsStrictlyAlphabetically() {
        var prefs = AppShortcutPreferences.vanillaDefault
        let actions = AppShortcutAction.alphabeticalActions
        XCTAssertEqual(actions.count, AppShortcutAction.allCases.count)
        XCTAssertGreaterThanOrEqual(actions.count, 30)

        // Verify strict A -> Z ordering of display titles.
        for idx in 1..<actions.count {
            let prev = actions[idx - 1].displayTitle
            let curr = actions[idx].displayTitle
            XCTAssertNotEqual(
                prev.localizedCaseInsensitiveCompare(curr),
                .orderedDescending,
                "Expected '\(prev)' before '\(curr)'"
            )
        }

        // Verify vanilla Markdown shows 0 assigned and every element in alphabetical order.
        let vanillaGuide = prefs.alphabeticalGuideMarkdown()
        XCTAssertTrue(vanillaGuide.contains("# Help > Shortcut Keys"))
        XCTAssertTrue(vanillaGuide.contains("no shortcut keys are assigned"))
        XCTAssertTrue(vanillaGuide.contains("`0` of `\(actions.count)`"))

        var previousRangeStart = vanillaGuide.startIndex
        for action in actions {
            let marker = "- **\(action.displayTitle)** (`\(action.appArea)`) — **`Not assigned`**"
            guard let range = vanillaGuide.range(of: marker, range: previousRangeStart..<vanillaGuide.endIndex) else {
                XCTFail("Missing or out-of-order entry for \(action.displayTitle)")
                return
            }
            previousRangeStart = range.upperBound
        }

        // Assign custom shortcuts and confirm the Help guide reflects live bindings alphabetically.
        let cmdN = KeyboardShortcutBinding(key: "n", modifiers: [.command])
        let optCmd1 = KeyboardShortcutBinding(key: "1", modifiers: [.option, .command])
        XCTAssertEqual(prefs.assign(cmdN, to: .newConversation), .assigned(cmdN))
        XCTAssertEqual(prefs.assign(optCmd1, to: .toggleNotesAndSearchPane), .assigned(optCmd1))

        let updatedGuide = prefs.alphabeticalGuideMarkdown()
        XCTAssertTrue(updatedGuide.contains("`2` of `\(actions.count)`"))
        XCTAssertTrue(updatedGuide.contains("- **New Conversation** (`File / Notes`) — **`⌘N`**"))
        XCTAssertTrue(updatedGuide.contains("- **Toggle Notes & Search Pane** (`View / Toolbar`) — **`⌥⌘1`**"))
    }

    func testShortcutValidationConflictDetectionReassignmentAndClearAll() {
        var prefs = AppShortcutPreferences.vanillaDefault

        // Bare letter, shift-only letter, and Escape must be rejected.
        let bareLetter = KeyboardShortcutBinding(key: "n", modifiers: [])
        let shiftOnly = KeyboardShortcutBinding(key: "n", modifiers: [.shift])
        let escWithCmd = KeyboardShortcutBinding(key: "escape", modifiers: [.command])
        XCTAssertFalse(bareLetter.isValid)
        XCTAssertFalse(shiftOnly.isValid)
        XCTAssertFalse(escWithCmd.isValid)
        XCTAssertEqual(prefs.assign(bareLetter, to: .newConversation), .invalidKeyCombination)
        XCTAssertEqual(prefs.assign(shiftOnly, to: .newConversation), .invalidKeyCombination)
        XCTAssertEqual(prefs.assign(escWithCmd, to: .newConversation), .invalidKeyCombination)
        XCTAssertEqual(prefs.assignedCount, 0)

        // Function key without modifiers and modifier+key combos are valid.
        let f5 = KeyboardShortcutBinding(key: "F5", modifiers: [])
        XCTAssertTrue(f5.isValid)
        XCTAssertEqual(f5.displayString, "F5")
        XCTAssertEqual(prefs.assign(f5, to: .refreshVaultIndex), .assigned(f5))

        let ctrlOptShiftK = KeyboardShortcutBinding(key: "k", modifiers: [.control, .option, .shift, .command])
        XCTAssertEqual(ctrlOptShiftK.displayString, "⌃⌥⇧⌘K")
        XCTAssertEqual(prefs.assign(ctrlOptShiftK, to: .focusVaultSearch), .assigned(ctrlOptShiftK))

        // Conflict detection without silent overwrite.
        let conflict = prefs.assign(ctrlOptShiftK, to: .openSettings, reassignConflicts: false)
        XCTAssertEqual(conflict, .conflict(existingAction: .focusVaultSearch))
        XCTAssertEqual(prefs.binding(for: .focusVaultSearch), ctrlOptShiftK)
        XCTAssertNil(prefs.binding(for: .openSettings))

        // Explicit reassignment clears old owner and assigns new owner.
        let reassigned = prefs.assign(ctrlOptShiftK, to: .openSettings, reassignConflicts: true)
        XCTAssertEqual(reassigned, .reassigned(ctrlOptShiftK, clearedFrom: .focusVaultSearch))
        XCTAssertNil(prefs.binding(for: .focusVaultSearch))
        XCTAssertEqual(prefs.binding(for: .openSettings), ctrlOptShiftK)

        // Clear individual and clear all.
        XCTAssertEqual(prefs.assign(nil, to: .refreshVaultIndex), .cleared)
        XCTAssertNil(prefs.binding(for: .refreshVaultIndex))
        XCTAssertEqual(prefs.assignedCount, 1)

        prefs.clearAll()
        XCTAssertEqual(prefs.assignedCount, 0)
        XCTAssertEqual(prefs, .vanillaDefault)
    }

    func testShortcutPreferencesPersistAndMigrateLegacyPayloadsCleanly() throws {
        let suiteName = "au.com.sheafmark.tests.shortcuts.persist.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Unable to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = WorkspaceSettingsStore(userDefaults: defaults)
        var prefs = WorkspacePersistedPreferences()
        let customBinding = KeyboardShortcutBinding(key: "d", modifiers: [.option, .command])
        prefs.shortcutPreferences.assign(customBinding, to: .toggleDarkMode)
        store.savePreferences(prefs)

        let reloaded = store.loadPreferences()
        XCTAssertEqual(reloaded.shortcutPreferences.binding(for: .toggleDarkMode), customBinding)
        XCTAssertEqual(reloaded.shortcutPreferences.assignedCount, 1)

        // Simulate legacy payload without `shortcutPreferences` key.
        let encoded = try JSONEncoder().encode(prefs)
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        dict.removeValue(forKey: "shortcutPreferences")
        let legacyData = try JSONSerialization.data(withJSONObject: dict)
        defaults.set(legacyData, forKey: WorkspaceSettingsStore.preferencesDefaultsKey)

        let migrated = store.loadPreferences()
        XCTAssertEqual(migrated.shortcutPreferences, .vanillaDefault)
        XCTAssertEqual(migrated.shortcutPreferences.assignedCount, 0)
    }
}
