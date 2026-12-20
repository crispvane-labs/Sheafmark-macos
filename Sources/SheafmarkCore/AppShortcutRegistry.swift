import Foundation

/// Cross-module representation of macOS keyboard shortcut modifier keys (`⌃`, `⌥`, `⇧`, `⌘`).
public struct ShortcutModifierFlags: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let command = ShortcutModifierFlags(rawValue: 1 << 0)
    public static let option = ShortcutModifierFlags(rawValue: 1 << 1)
    public static let control = ShortcutModifierFlags(rawValue: 1 << 2)
    public static let shift = ShortcutModifierFlags(rawValue: 1 << 3)

    /// Standard Apple macOS modifier symbol order (`⌃⌥⇧⌘`).
    public var macSymbolString: String {
        var result = ""
        if contains(.control) { result += "⌃" }
        if contains(.option) { result += "⌥" }
        if contains(.shift) { result += "⇧" }
        if contains(.command) { result += "⌘" }
        return result
    }

    /// True when at least one command-level modifier (`⌘`, `⌥`, or `⌃`) is held,
    /// preventing bare typing keys from accidentally triggering shortcuts while editing text.
    public var hasNonShiftModifier: Bool {
        contains(.command) || contains(.option) || contains(.control)
    }
}

/// Canonical user-assigned keyboard shortcut binding for a Sheafmark element or function.
public struct KeyboardShortcutBinding: Codable, Hashable, Sendable {
    /// Canonical lowercase key identifier: single printable key (`"a"`...`"z"`, `"0"`...`"9"`, `","`, `"."`, `"/"`, `"-"`, `"="`, `"["`, `"]"`, `";"`, `"'"`, `"\\"`, `` "`" ``)
    /// or named special key (`"return"`, `"tab"`, `"space"`, `"delete"`, `"up"`, `"down"`, `"left"`, `"right"`, `"f1"`...`"f12"`).
    public let key: String
    public let modifiers: ShortcutModifierFlags

    public static let functionKeys: Set<String> = [
        "f1", "f2", "f3", "f4", "f5", "f6",
        "f7", "f8", "f9", "f10", "f11", "f12"
    ]

    public static let specialKeyDisplayLabels: [String: String] = [
        "return": "↩",
        "tab": "⇥",
        "space": "Space",
        "delete": "⌫",
        "up": "↑",
        "down": "↓",
        "left": "←",
        "right": "→"
    ]

    public init(key: String, modifiers: ShortcutModifierFlags) {
        self.key = Self.normalizeKey(key)
        self.modifiers = modifiers
    }

    public static func normalizeKey(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if raw == " " { return "space" }
        return trimmed
    }

    /// Valid shortcuts require a non-empty key (excluding bare Escape which cancels recording/sheets)
    /// and either a non-shift modifier (`⌘`/`⌥`/`⌃`) or a function key (`F1`–`F12`).
    public var isValid: Bool {
        guard !key.isEmpty, key != "escape" else { return false }
        if Self.functionKeys.contains(key) {
            return true
        }
        return modifiers.hasNonShiftModifier
    }

    /// Human-readable macOS shortcut label (e.g. `⌥⌘1`, `⇧⌘F`, `⌘N`, `F5`).
    public var displayString: String {
        let keyLabel: String
        if let special = Self.specialKeyDisplayLabels[key] {
            keyLabel = special
        } else if Self.functionKeys.contains(key) {
            keyLabel = key.uppercased()
        } else {
            keyLabel = key.uppercased()
        }
        return modifiers.macSymbolString + keyLabel
    }
}

/// Every interactive element and function across all parts of Sheafmark that can be assigned a custom shortcut key.
public enum AppShortcutAction: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case addReferenceURL = "add_reference_url"
    case attachFilesOrFolders = "attach_files_or_folders"
    case clearVaultSearch = "clear_vault_search"
    case createNewProjectFolder = "create_new_project_folder"
    case deleteNote = "delete_note"
    case expandAllWorkspacePanes = "expand_all_workspace_panes"
    case exportAIMemoriesCSV = "export_ai_memories_csv"
    case focusPromptComposer = "focus_prompt_composer"
    case focusVaultSearch = "focus_vault_search"
    case openHowToUseGuide = "open_how_to_use_guide"
    case openLegalAndLicenses = "open_legal_and_licenses"
    case selectInspectorScopeChat = "select_inspector_scope_chat"
    case selectInspectorScopePinned = "select_inspector_scope_pinned"
    case selectInspectorScopeProject = "select_inspector_scope_project"
    case newConversation = "new_conversation"
    case openAIMemoriesFolder = "open_ai_memories_folder"
    case openCustomInstructionsFolder = "open_custom_instructions_folder"
    case openInboxFolder = "open_inbox_folder"
    case openSettings = "open_settings"
    case openPrivacyPolicy = "open_privacy_policy"
    case refreshVaultIndex = "refresh_vault_index"
    case openReportConcern = "open_report_concern"
    case revealVaultInFinder = "reveal_vault_in_finder"
    case reviewWhatWillBeSent = "review_what_will_be_sent"
    case runDeepResearch = "run_deep_research"
    case saveScopedInstructions = "save_scoped_instructions"
    case sendPrompt = "send_prompt"
    case openShortcutKeysGuide = "open_shortcut_keys_guide"
    case stopActiveSend = "stop_active_send"
    case switchVaultFolder = "switch_vault_folder"
    case openThirdPartyNotices = "open_third_party_notices"
    case toggleCloudPrivateFolder = "toggle_cloud_private_folder"
    case toggleConversationPane = "toggle_conversation_pane"
    case toggleDarkMode = "toggle_dark_mode"
    case toggleInspectorPane = "toggle_inspector_pane"
    case toggleMatchSystemAppearance = "toggle_match_system_appearance"
    case toggleNotesAndSearchPane = "toggle_notes_and_search_pane"

    public var id: String { rawValue }

    /// Clear, user-facing name of the app element or function used for alphabetical sorting (A -> Z).
    public var displayTitle: String {
        switch self {
        case .addReferenceURL: return "Add Reference URL"
        case .attachFilesOrFolders: return "Attach Files or Add Folders"
        case .clearVaultSearch: return "Clear Vault Search"
        case .createNewProjectFolder: return "Create New Project Folder"
        case .deleteNote: return "Delete Note"
        case .expandAllWorkspacePanes: return "Expand All Workspace Panes"
        case .exportAIMemoriesCSV: return "Export AI Memories CSV"
        case .focusPromptComposer: return "Focus Prompt Composer"
        case .focusVaultSearch: return "Focus Vault Search"
        case .openHowToUseGuide: return "Features and Usage guide"
        case .selectInspectorScopeChat: return "Inspector Scope: Chat"
        case .selectInspectorScopePinned: return "Inspector Scope: Pinned"
        case .selectInspectorScopeProject: return "Inspector Scope: Project"
        case .openLegalAndLicenses: return "Legal & Licenses"
        case .newConversation: return "New Conversation"
        case .openAIMemoriesFolder: return "Open AI Memories Folder"
        case .openCustomInstructionsFolder: return "Open Custom Instructions Folder"
        case .openInboxFolder: return "Open Inbox Folder"
        case .openSettings: return "Open Sheafmark Settings"
        case .openPrivacyPolicy: return "Privacy & Security"
        case .refreshVaultIndex: return "Refresh Vault Index"
        case .openReportConcern: return "Report a Concern"
        case .revealVaultInFinder: return "Reveal Vault Folder in Finder"
        case .reviewWhatWillBeSent: return "Review What Will Be Sent"
        case .runDeepResearch: return "Run Deep Research"
        case .saveScopedInstructions: return "Save Scoped Instructions"
        case .sendPrompt: return "Send Prompt"
        case .openShortcutKeysGuide: return "Shortcut Keys"
        case .stopActiveSend: return "Stop Active Send"
        case .switchVaultFolder: return "Switch Vault Folder"
        case .openThirdPartyNotices: return "Third Party Notices & Consent"
        case .toggleCloudPrivateFolder: return "Toggle Cloud-Private Folder"
        case .toggleConversationPane: return "Toggle Conversation Pane"
        case .toggleDarkMode: return "Toggle Dark Mode"
        case .toggleInspectorPane: return "Toggle Inspector Pane"
        case .toggleMatchSystemAppearance: return "Toggle Match macOS System Appearance"
        case .toggleNotesAndSearchPane: return "Toggle Notes & Search Pane"
        }
    }

    /// Which part of the Sheafmark app owns this element/function.
    public var appArea: String {
        switch self {
        case .openInboxFolder, .openCustomInstructionsFolder, .openAIMemoriesFolder,
             .createNewProjectFolder, .revealVaultInFinder:
            return "Sidebar"
        case .focusVaultSearch, .clearVaultSearch, .refreshVaultIndex, .exportAIMemoriesCSV:
            return "Notes & Search"
        case .newConversation, .deleteNote:
            return "File / Notes"
        case .attachFilesOrFolders, .focusPromptComposer, .reviewWhatWillBeSent,
             .sendPrompt, .stopActiveSend, .runDeepResearch, .switchVaultFolder:
            return "Conversation & Composer"
        case .selectInspectorScopePinned, .selectInspectorScopeProject, .selectInspectorScopeChat,
             .saveScopedInstructions, .toggleCloudPrivateFolder, .addReferenceURL:
            return "Inspector"
        case .toggleNotesAndSearchPane, .toggleConversationPane, .toggleInspectorPane,
             .expandAllWorkspacePanes:
            return "View / Toolbar"
        case .openSettings, .toggleDarkMode, .toggleMatchSystemAppearance:
            return "Settings"
        case .openHowToUseGuide, .openLegalAndLicenses, .openShortcutKeysGuide,
             .openPrivacyPolicy, .openThirdPartyNotices, .openReportConcern:
            return "Help"
        }
    }

    /// Concise plain-English summary of what the element/function does.
    public var summary: String {
        switch self {
        case .addReferenceURL:
            return "Adds the typed web address in References (+ URL) to the current conversation."
        case .attachFilesOrFolders:
            return "Opens the file picker to attach local files or folders (up to 200 MB)."
        case .clearVaultSearch:
            return "Clears the active Vault Search query."
        case .createNewProjectFolder:
            return "Creates a new nested project folder under Projects."
        case .deleteNote:
            return "Opens the Delete Note confirmation sheet to move the selected note to Trash."
        case .expandAllWorkspacePanes:
            return "Expands Notes & Search, Conversation, and Inspector panes together."
        case .exportAIMemoriesCSV:
            return "Exports optional RFC 4180 CSV catalogues for your AI memories."
        case .focusPromptComposer:
            return "Expands the Conversation pane and focuses the message prompt input."
        case .focusVaultSearch:
            return "Expands Notes & Search and focuses the Vault Search box."
        case .openHowToUseGuide:
            return "Opens the formatted Help > Features and Usage guide (including Boolean search syntax)."
        case .openLegalAndLicenses:
            return "Opens Help > Legal & Licenses (MIT license, trademark notice, and consumer guarantees)."
        case .selectInspectorScopeChat:
            return "Switches the Inspector Instructions Scope to Chat."
        case .selectInspectorScopePinned:
            return "Switches the Inspector Instructions Scope to Pinned."
        case .selectInspectorScopeProject:
            return "Switches the Inspector Instructions Scope to Project."
        case .newConversation:
            return "Starts a fresh Markdown conversation in the selected folder."
        case .openAIMemoriesFolder:
            return "Selects the AI memories Markdown overview in the Sidebar."
        case .openCustomInstructionsFolder:
            return "Selects the Custom Instructions folder in the Sidebar."
        case .openInboxFolder:
            return "Selects the Inbox folder in the Sidebar."
        case .openSettings:
            return "Opens the Sheafmark Settings window."
        case .openPrivacyPolicy:
            return "Opens the in-app Help > Privacy & Security sheet."
        case .refreshVaultIndex:
            return "Re-scans the Vault folder and refreshes the local index and AI memories."
        case .openReportConcern:
            return "Opens the Help > Report a Concern guidance sheet."
        case .revealVaultInFinder:
            return "Reveals the active local Vault folder in Finder."
        case .reviewWhatWillBeSent:
            return "Opens the pre-send PII redaction preview sheet."
        case .runDeepResearch:
            return "Starts Deep Research synthesis for the active conversation or folder."
        case .saveScopedInstructions:
            return "Saves the active Pinned, Project, or Chat instructions to disk."
        case .sendPrompt:
            return "Submits the current prompt through EgressGate and the selected AI model."
        case .openShortcutKeysGuide:
            return "Opens this alphabetical Help > Shortcut Keys guide."
        case .stopActiveSend:
            return "Cancels an in-progress AI response request."
        case .switchVaultFolder:
            return "Opens the folder picker to switch your local Vault directory."
        case .openThirdPartyNotices:
            return "Opens Help > Third Party Notices & Consent (ANZSRC 2020 CC BY 4.0, LCC & 5.1.2(i) consent)."
        case .toggleCloudPrivateFolder:
            return "Toggles Cloud-Private local-only protection for the selected folder."
        case .toggleConversationPane:
            return "Folds or expands the Conversation pane (keeps at least one pane open)."
        case .toggleDarkMode:
            return "Toggles pure Black/White Dark Mode on or off."
        case .toggleInspectorPane:
            return "Folds or expands the Inspector pane (keeps at least one pane open)."
        case .toggleMatchSystemAppearance:
            return "Toggles Auto mode (matching macOS System Appearance) on or off."
        case .toggleNotesAndSearchPane:
            return "Folds or expands the Notes & Search pane (keeps at least one pane open)."
        }
    }

    /// True when the action is also wired to a native macOS menu bar item whose `CommandGroup` handles the shortcut directly.
    public var isMenuBarCommandAction: Bool {
        switch self {
        case .newConversation, .attachFilesOrFolders, .deleteNote,
             .openSettings,
             .toggleNotesAndSearchPane, .toggleConversationPane, .toggleInspectorPane, .expandAllWorkspacePanes,
             .focusVaultSearch,
             .openHowToUseGuide, .openLegalAndLicenses, .openShortcutKeysGuide,
             .openPrivacyPolicy, .openThirdPartyNotices, .openReportConcern:
            return true
        default:
            return false
        }
    }

    /// All Sheafmark shortcut actions sorted strictly alphabetically (A -> Z) by `displayTitle`.
    public static var alphabeticalActions: [AppShortcutAction] {
        allCases.sorted { lhs, rhs in
            let order = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs.rawValue < rhs.rawValue
        }
    }
}

/// Result of attempting to assign or clear a shortcut binding in Settings.
public enum ShortcutAssignmentOutcome: Equatable, Sendable {
    case assigned(KeyboardShortcutBinding)
    case reassigned(KeyboardShortcutBinding, clearedFrom: AppShortcutAction)
    case cleared
    case invalidKeyCombination
    case conflict(existingAction: AppShortcutAction)
}

/// Stores user-configured shortcut key bindings across all Sheafmark elements.
/// Vanilla installation / first startup ALWAYS starts with zero shortcut keys assigned (`bindings: [:]`).
public struct AppShortcutPreferences: Codable, Equatable, Sendable {
    /// Stored keyed by `AppShortcutAction.rawValue` for clean, deterministic JSON serialization.
    public var bindingsByActionID: [String: KeyboardShortcutBinding]

    /// Vanilla installation / first startup default: NO shortcut keys assigned to any element or function.
    public static let vanillaDefault = AppShortcutPreferences(bindingsByActionID: [:])

    public init(bindingsByActionID: [String: KeyboardShortcutBinding] = [:]) {
        var sanitized: [String: KeyboardShortcutBinding] = [:]
        for (key, value) in bindingsByActionID {
            if AppShortcutAction(rawValue: key) != nil, value.isValid {
                sanitized[key] = value
            }
        }
        self.bindingsByActionID = sanitized
    }

    /// Returns the currently assigned shortcut for `action`, or `nil` if unassigned (vanilla default).
    public func binding(for action: AppShortcutAction) -> KeyboardShortcutBinding? {
        bindingsByActionID[action.rawValue]
    }

    /// Returns the human-readable display string (`⌘N`, `⌥⌘1`, etc.) or `"Not assigned"` when empty.
    public func displayLabel(for action: AppShortcutAction) -> String {
        binding(for: action)?.displayString ?? "Not assigned"
    }

    /// Returns total number of actions that currently have a user-assigned shortcut.
    public var assignedCount: Int {
        bindingsByActionID.count
    }

    /// Finds an action already bound to `binding`, optionally ignoring `excluding`.
    public func action(
        matching binding: KeyboardShortcutBinding,
        excluding excludedAction: AppShortcutAction? = nil
    ) -> AppShortcutAction? {
        for action in AppShortcutAction.alphabeticalActions {
            if action == excludedAction { continue }
            if bindingsByActionID[action.rawValue] == binding {
                return action
            }
        }
        return nil
    }

    /// Assigns, reassigns, or clears a shortcut for `action`.
    /// When `reassignConflicts` is `false`, returns `.conflict(existingAction:)` without modifying state.
    @discardableResult
    public mutating func assign(
        _ newBinding: KeyboardShortcutBinding?,
        to action: AppShortcutAction,
        reassignConflicts: Bool = false
    ) -> ShortcutAssignmentOutcome {
        guard let newBinding else {
            bindingsByActionID.removeValue(forKey: action.rawValue)
            return .cleared
        }
        guard newBinding.isValid else {
            return .invalidKeyCombination
        }
        if let conflictingAction = self.action(matching: newBinding, excluding: action) {
            if !reassignConflicts {
                return .conflict(existingAction: conflictingAction)
            }
            bindingsByActionID.removeValue(forKey: conflictingAction.rawValue)
            bindingsByActionID[action.rawValue] = newBinding
            return .reassigned(newBinding, clearedFrom: conflictingAction)
        }
        bindingsByActionID[action.rawValue] = newBinding
        return .assigned(newBinding)
    }

    /// Resets every element/function back to the vanilla unassigned default (`[:]`).
    public mutating func clearAll() {
        bindingsByActionID.removeAll()
    }

    /// Generates clean, formatted Markdown for `Help > Shortcut Keys` listing ALL elements/functions
    /// across ALL parts of Sheafmark strictly alphabetically (A -> Z) with live user bindings.
    public func alphabeticalGuideMarkdown() -> String {
        let sorted = AppShortcutAction.alphabeticalActions
        var lines: [String] = [
            "# Help > Shortcut Keys",
            "",
            "This guide lists every shortcut-assignable element and function across all parts of **Sheafmark**, sorted strictly alphabetically (`A -> Z`).",
            "",
            "**Vanilla Default:** On a fresh installation or first startup, **no shortcut keys are assigned** by default (`Not assigned`). You can assign, change, or clear any shortcut key anytime in **Settings > Shortcut Keys**.",
            "",
            "**Currently Assigned:** `\(assignedCount)` of `\(sorted.count)` app elements.",
            "",
            "## All App Elements & Shortcut Keys (A–Z)",
            ""
        ]

        for action in sorted {
            let shortcutText = displayLabel(for: action)
            lines.append("- **\(action.displayTitle)** (`\(action.appArea)`) — **`\(shortcutText)`** — \(action.summary)")
        }

        lines.append("")
        lines.append("---")
        lines.append("To customize or clear any shortcut key, open **Settings > Open Sheafmark Settings…** and choose the **Shortcut Keys** tab.")
        return lines.joined(separator: "\n")
    }
}
