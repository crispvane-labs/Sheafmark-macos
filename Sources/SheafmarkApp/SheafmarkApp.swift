import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SheafmarkCore

enum ActiveDocumentationSheet: String, Identifiable {
    case featuresAndUsageGuide
    case legalAndLicenses
    case privacyAndSecurity
    case reportConcern
    case shortcutKeys
    case thirdPartyNoticesAndConsent

    var id: String { rawValue }

    var windowTitle: String {
        switch self {
        case .featuresAndUsageGuide:
            return "Help > Features and Usage guide"
        case .legalAndLicenses:
            return "Help > Legal & Licenses"
        case .privacyAndSecurity:
            return "Help > Privacy & Security"
        case .reportConcern:
            return "Help > Report a Concern"
        case .shortcutKeys:
            return "Help > Shortcut Keys"
        case .thirdPartyNoticesAndConsent:
            return "Help > Third Party Notices & Consent"
        }
    }
}

enum InspectorInstructionScope: String, CaseIterable, Identifiable {
    case pinned = "Pinned"
    case project = "Project"
    case chat = "Chat"

    var id: String { rawValue }

    var persistenceLayer: ScopedInstructionLayer {
        switch self {
        case .pinned: return .pinned
        case .project: return .project
        case .chat: return .chat
        }
    }
}

enum ProviderPickerOption: String, CaseIterable, Identifiable {
    case gemini = "Gemini"
    case anthropic = "Anthropic"
    case openAI = "OpenAI"
    case xAI = "xAI"
    case groq = "Groq"
    case mistral = "Mistral"
    case openRouter = "OpenRouter"
    case customHTTPS = "Custom HTTPS Host"

    var id: String { rawValue }
}

@MainActor
final class SheafmarkAppDelegate: NSObject, NSApplicationDelegate {
    var onReopenMainWindow: (() -> Void)?

    /// Passes Apple's macOS "Invisible Window" Reopen Test: clicking the Dock icon after closing the red X
    /// cleanly restores or reopens the single main workspace window without spawning duplicates.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let existingWindow = sender.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                existingWindow.deminiaturize(nil)
                existingWindow.makeKeyAndOrderFront(nil)
            } else {
                onReopenMainWindow?()
            }
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }
}

@main
struct SheafmarkApp: App {
    @NSApplicationDelegateAdaptor(SheafmarkAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var workspaceState = WorkspaceViewModel()

    var body: some Scene {
        // Strict Single-Window macOS Architecture (File > New Window intentionally omitted per Canonical v3.1).
        Window("Sheafmark", id: "main") {
            SheafmarkMainWindowView(viewModel: workspaceState)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(workspaceState.preferredSwiftUIColorScheme)
                .tint(.blue)
                .onAppear {
                    appDelegate.onReopenMainWindow = {
                        openWindow(id: "main")
                    }
                    workspaceState.applyNativeMacOSAppearance()
                    workspaceState.scheduleAlphabeticalMenuBarSync()
                }
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Conversation") {
                    workspaceState.startNewConversation()
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .newConversation))

                Button("Attach Files or Add Folders…") {
                    workspaceState.presentAttachmentPicker()
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .attachFilesOrFolders))

                Divider()

                Button("Delete Note…") {
                    workspaceState.prepareDeleteSelectedNote()
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .deleteNote))
                .disabled(workspaceState.selectedNoteRecord == nil)
            }

            // Settings moved out from under the App Name menu to the top-level menu bar row alongside Help.
            CommandGroup(replacing: .appSettings) {
                EmptyView()
            }

            CommandMenu("Settings") {
                Button("Open Sheafmark Settings…") {
                    workspaceState.showingSettingsSheet = true
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openSettings))

                Divider()

                Menu("Switch Light/Dark modes") {
                    Button(AppAppearanceMode.system.menuLabel(isActive: workspaceState.appearanceMode == .system)) {
                        workspaceState.setAppearanceMode(.system)
                    }
                    .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .toggleMatchSystemAppearance))

                    Button(AppAppearanceMode.light.menuLabel(isActive: workspaceState.appearanceMode == .light)) {
                        workspaceState.setAppearanceMode(.light)
                    }

                    Button(AppAppearanceMode.dark.menuLabel(isActive: workspaceState.appearanceMode == .dark)) {
                        workspaceState.setAppearanceMode(.dark)
                    }
                    .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .toggleDarkMode))
                }
            }

            CommandGroup(after: .sidebar) {
                Divider()

                Button(workspaceState.paneVisibility.isNotesListVisible ? "Fold Notes & Search Pane" : "Expand Notes & Search Pane") {
                    workspaceState.toggleWorkspacePane(.notesList)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .toggleNotesAndSearchPane))
                .disabled(workspaceState.paneVisibility.isNotesListVisible && !workspaceState.paneVisibility.canFold(.notesList))

                Button(workspaceState.paneVisibility.isConversationVisible ? "Fold Conversation Pane" : "Expand Conversation Pane") {
                    workspaceState.toggleWorkspacePane(.conversation)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .toggleConversationPane))
                .disabled(workspaceState.paneVisibility.isConversationVisible && !workspaceState.paneVisibility.canFold(.conversation))

                Button(workspaceState.paneVisibility.isInspectorVisible ? "Fold Inspector Pane" : "Expand Inspector Pane") {
                    workspaceState.toggleWorkspacePane(.inspector)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .toggleInspectorPane))
                .disabled(workspaceState.paneVisibility.isInspectorVisible && !workspaceState.paneVisibility.canFold(.inspector))

                Button("Expand All Workspace Panes") {
                    workspaceState.expandAllWorkspacePanes()
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .expandAllWorkspacePanes))
                .disabled(workspaceState.paneVisibility.visibleCount == 3)
            }

            CommandGroup(after: .textEditing) {
                Divider()
                Button("Focus Vault Search") {
                    workspaceState.requestFocusVaultSearch()
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .focusVaultSearch))
            }

            CommandGroup(after: .windowList) {
                Divider()
                Button("Show Sheafmark") {
                    openWindow(id: "main")
                    NSApp?.activate(ignoringOtherApps: true)
                }
            }

            // Standardized macOS Help menu: native Search Help sits at top, followed strictly alphabetically
            // below (About Sheafmark stays under the leading Sheafmark app menu; Search Operator Help items omitted).
            CommandGroup(replacing: .help) {
                Button("Features and Usage guide") {
                    presentHelpSheet(.featuresAndUsageGuide)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openHowToUseGuide))

                Button("Legal & Licenses") {
                    presentHelpSheet(.legalAndLicenses)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openLegalAndLicenses))

                Button("Privacy & Security") {
                    presentHelpSheet(.privacyAndSecurity)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openPrivacyPolicy))

                Button("Report a Concern") {
                    presentHelpSheet(.reportConcern)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openReportConcern))

                Button("Shortcut Keys") {
                    presentHelpSheet(.shortcutKeys)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openShortcutKeysGuide))

                Button("Third Party Notices & Consent") {
                    presentHelpSheet(.thirdPartyNoticesAndConsent)
                }
                .optionalKeyboardShortcut(workspaceState.swiftUIKeyboardShortcut(for: .openThirdPartyNotices))
            }
        }
    }

    /// Presents ONLY the requested Help sheet inside the active single window — never spawning a duplicate main window.
    private func presentHelpSheet(_ sheet: ActiveDocumentationSheet) {
        let hasVisibleMain = NSApp?.windows.contains(where: { $0.canBecomeMain && $0.isVisible }) ?? false
        if !hasVisibleMain {
            openWindow(id: "main")
        }
        workspaceState.activeDocSheet = sheet
    }
}

@MainActor
@Observable
final class WorkspaceViewModel {
    // Vault & Container Roots
    var vaultRootURL: URL
    private let containerRootURL: URL
    private let settingsStore = WorkspaceSettingsStore()
    private var activeSecurityScopedVaultURL: URL?

    // Core Actors (Milestones M1–M5K)
    private var vaultActor: VaultActor
    private var vaultIndexActor: VaultIndexActor?
    private var deepResearchActor: DeepResearchActor?
    private let egressGate: EgressGate
    private let catalogClassifier = CatalogClassifierActor()
    private let providerTransport = ProviderTransportActor()
    private let attachmentCoordinator = AttachmentBookmarkCoordinator()
    private let apiKeyRegistry: APIKeyProfileRegistryActor
    private let diagnosticsLogger = RedactedDiagnosticsLoggerActor(emitToUnifiedOSLog: false)
    private var folderMonitor: VaultFolderMonitor?
    private var appActivationObserver: NSObjectProtocol?
    private var appLaunchObserver: NSObjectProtocol?
    private var windowKeyObserver: NSObjectProtocol?
    private var shortcutKeyEventMonitor: Any?
    private var consentRestoreTask: Task<Void, Never>?
    private var accessedAttachmentURLs: [URL] = []
    private var activeSendTask: Task<Void, Never>?
    private var activeSendToken: UUID?
    private var isScanningVault: Bool = false
    private var pendingAutoLearnRescan: Bool = false
    private var isLoadingScopedState: Bool = false

    // Navigation & Workspace State
    var projectFolders: [String] = [
        "Inbox",
        "Custom Instructions",
        "AI memories",
        "Projects/Writing & Research/Essays"
    ]
    var selectedFolderPath: String = "Projects/Writing & Research/Essays"
    var indexedNotes: [IndexedNoteRecord] = []
    var selectedNoteRecord: IndexedNoteRecord?
    var activeNoteBodyPreview: String = ""

    // Search, Composer, Pane Visibility, Appearance, Shortcut Keys & Inspector Controls
    var paneVisibility = WorkspacePaneVisibilityState()
    var appearanceMode: AppAppearanceMode = .system
    var shortcutPreferences: AppShortcutPreferences = .vanillaDefault
    var isRecordingShortcut: Bool = false
    var vaultSearchQuery: String = ""
    var focusVaultSearchTrigger: Int = 0
    var focusPromptComposerTrigger: Int = 0
    var promptDraft: String = ""
    var referenceURLInput: String = ""
    var activeReferenceURLs: [String] = []
    var attachedItemDescriptions: [String] = []
    var inspectorScope: InspectorInstructionScope = .project
    var scopedInstructionText: String = VaultInstructionPersistence.defaultNeutralInstructionText
    var scopedInstructionRelativePath: String = VaultInstructionPersistence.projectFileRelativePath(forFolder: "Projects/Writing & Research/Essays")
    var scopedInstructionSavedOnDisk: Bool = false
    var isWebGroundingEnabledViaURL: Bool = false
    var isCloudPrivateFolder: Bool = false
    var inheritedCloudPrivateFromParent: Bool = false
    var isDeepResearchEnabled: Bool = false
    var activeClassificationScheme: ClassificationScheme = .lcc
    var latestCatalogRows: [MemoryCatalogRow] = []
    var sentenceMemoryCount: Int = 0
    var lastMemoryAnalysisOriginLabel: String = "Local Sentence-First"

    // Model Ordering & Settings State (`+` API Keys, Monthly AUD Ceiling, Per-Host Consent)
    var modelPreferences = ModelDropdownPreferences(
        orderedModelIDs: [
            "apple-foundation-on-device",
            "gemini-flash-free-tier",
            "claude-sonnet-paid",
            "gemini-pro-paid",
            "gpt-flagship-paid"
        ]
    )
    var selectedConversationModelID: String?
    var apiKeyProfiles: [APIKeyProfileRow] = []
    var newKeyNickname: String = ""
    var newKeyProvider: ProviderPickerOption = .gemini
    var newKeySecretInput: String = ""
    var newKeyDeclaredFreeTier: Bool = false // Defaults strictly to Paid per Canonical v3.1 §6.1.
    var newKeyCustomHostURL: String = ""
    var newKeyCustomJurisdictionConfirmed: Bool = false
    var monthlyAUDCeiling: Double = 20.0
    var consentedHostsList: [String] = []

    // Sheets, Pre-Send Safety Gates & Status Banners
    var activeDocSheet: ActiveDocumentationSheet?
    var showingSettingsSheet: Bool = false
    var showingDeleteConfirmation: Bool = false
    var showingRedactionPreview: Bool = false
    var pendingCrisisNotice: CrisisSupportNotice?
    var pendingHostConsentDisclosure: HostConsentDisclosure?
    var pendingCostConfirmation: UpfrontCostEvaluation?
    var isSendingTurn: Bool = false
    var citingResearchReportsForPendingDelete: [String] = []
    var statusBanner: String?

    init() {
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let defaultVault = docsDir.appendingPathComponent("SheafmarkVault", isDirectory: true)
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let containerDir = appSupport.appendingPathComponent("au.com.sheafmark.macos", isDirectory: true)

        let persisted = settingsStore.loadPreferences()
        self.modelPreferences = persisted.modelPreferences
        self.apiKeyProfiles = persisted.apiKeyMetadataRows
        self.consentedHostsList = persisted.consentedHosts
        self.monthlyAUDCeiling = persisted.monthlyAUDCeiling
        self.activeClassificationScheme = persisted.activeClassificationScheme
        self.paneVisibility = persisted.paneVisibilityState
        self.appearanceMode = persisted.appearanceMode
        self.shortcutPreferences = persisted.shortcutPreferences
        self.apiKeyRegistry = APIKeyProfileRegistryActor(restoredMetadataRows: persisted.apiKeyMetadataRows)

        var resolvedVault = defaultVault
        if let bookmarked = settingsStore.resolveVaultFolderBookmark() {
            let startedAccess = bookmarked.isSecurityScoped ? bookmarked.url.startAccessingSecurityScopedResource() : false
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: bookmarked.url.path, isDirectory: &isDir), isDir.boolValue {
                resolvedVault = bookmarked.url
                if startedAccess {
                    self.activeSecurityScopedVaultURL = bookmarked.url
                }
            } else if startedAccess {
                bookmarked.url.stopAccessingSecurityScopedResource()
            }
        }

        self.vaultRootURL = resolvedVault
        self.containerRootURL = containerDir
        self.vaultActor = VaultActor(vaultRootURL: resolvedVault)
        self.egressGate = EgressGate(
            priceTable: Array(ModelPriceCatalog.baseline2026Dec09.rowsByModelID.values),
            explicitFreeModelAllowlist: ModelPriceCatalog.baseline2026Dec09.verifiedZeroCostModelIDs,
            monthlyCeilingAUD: persisted.monthlyAUDCeiling
        )

        let dbURL = containerDir.appendingPathComponent("Index/default-vault.sqlite")
        let ckptURL = containerDir.appendingPathComponent("ResearchCheckpoints", isDirectory: true)
        self.vaultIndexActor = try? VaultIndexActor(vaultRootURL: resolvedVault, databaseURL: dbURL)
        self.deepResearchActor = try? DeepResearchActor(vaultRootURL: resolvedVault, checkpointDirectoryURL: ckptURL)

        let restoredHosts = persisted.consentedHosts
        let gate = self.egressGate
        if !restoredHosts.isEmpty {
            consentRestoreTask = Task {
                for host in restoredHosts {
                    await gate.grantConsent(forHost: host)
                }
            }
        }

        applyNativeMacOSAppearance()
        startMonitoringVaultFolder()
        registerAppActivationObserver()
        registerCustomShortcutKeyMonitor()
        loadScopedInstructionAndPrivacyFromVault()
        scanVaultOnLifecycleEvent(reason: "launch", autoLearnMemories: true)
    }

    func swiftUIKeyboardShortcut(for action: AppShortcutAction) -> KeyboardShortcut? {
        shortcutPreferences.binding(for: action)?.swiftUIKeyboardShortcut
    }

    func shortcutSuffix(for action: AppShortcutAction) -> String {
        guard let binding = shortcutPreferences.binding(for: action) else {
            return ""
        }
        return " (\(binding.displayString))"
    }

    @discardableResult
    func assignShortcut(
        _ binding: KeyboardShortcutBinding?,
        to action: AppShortcutAction,
        reassignConflicts: Bool = false
    ) -> ShortcutAssignmentOutcome {
        let outcome = shortcutPreferences.assign(binding, to: action, reassignConflicts: reassignConflicts)
        switch outcome {
        case .assigned, .reassigned, .cleared:
            persistPreferences()
        case .conflict, .invalidKeyCombination:
            break
        }
        return outcome
    }

    func clearAllShortcuts() {
        shortcutPreferences.clearAll()
        persistPreferences()
        statusBanner = "Cleared all shortcut keys to unassigned vanilla defaults."
    }

    func requestFocusPromptComposer() {
        paneVisibility.ensureVisible(.conversation)
        focusPromptComposerTrigger += 1
    }

    private func registerCustomShortcutKeyMonitor() {
        shortcutKeyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard !self.isRecordingShortcut,
                  !event.isARepeat,
                  !self.shortcutPreferences.bindingsByActionID.isEmpty,
                  let binding = KeyboardShortcutBinding.fromNSEvent(event),
                  let action = self.shortcutPreferences.action(matching: binding),
                  !action.isMenuBarCommandAction else {
                return event
            }
            Task { @MainActor [weak self] in
                self?.executeShortcutAction(action)
            }
            return nil
        }
    }

    func executeShortcutAction(_ action: AppShortcutAction) {
        switch action {
        case .addReferenceURL:
            if !referenceURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                addReferenceURLRow()
            }
        case .attachFilesOrFolders:
            presentAttachmentPicker()
        case .clearVaultSearch:
            vaultSearchQuery = ""
        case .createNewProjectFolder:
            createNewProjectFolder()
        case .deleteNote:
            if selectedNoteRecord != nil {
                prepareDeleteSelectedNote()
            }
        case .expandAllWorkspacePanes:
            expandAllWorkspacePanes()
        case .exportAIMemoriesCSV:
            exportOptionalCatalogCSV()
        case .focusPromptComposer:
            requestFocusPromptComposer()
        case .focusVaultSearch:
            requestFocusVaultSearch()
        case .openHowToUseGuide:
            activeDocSheet = .featuresAndUsageGuide
        case .openLegalAndLicenses:
            activeDocSheet = .legalAndLicenses
        case .selectInspectorScopeChat:
            paneVisibility.ensureVisible(.inspector)
            inspectorScope = .chat
        case .selectInspectorScopePinned:
            paneVisibility.ensureVisible(.inspector)
            inspectorScope = .pinned
        case .selectInspectorScopeProject:
            paneVisibility.ensureVisible(.inspector)
            inspectorScope = .project
        case .newConversation:
            startNewConversation()
        case .openAIMemoriesFolder:
            selectedFolderPath = "AI memories"
        case .openCustomInstructionsFolder:
            selectedFolderPath = "Custom Instructions"
        case .openInboxFolder:
            selectedFolderPath = "Inbox"
        case .openSettings:
            showingSettingsSheet = true
        case .openPrivacyPolicy:
            activeDocSheet = .privacyAndSecurity
        case .refreshVaultIndex:
            scanVaultOnLifecycleEvent(reason: "shortcut_refresh", autoLearnMemories: true)
        case .openReportConcern:
            activeDocSheet = .reportConcern
        case .revealVaultInFinder:
            revealVaultInFinder()
        case .reviewWhatWillBeSent:
            if !isCloudPrivateFolder && !promptDraft.isEmpty && !isSendingTurn {
                showingRedactionPreview = true
            }
        case .runDeepResearch:
            runDeepResearchOnSelectedFolder()
        case .saveScopedInstructions:
            saveScopedInstructionToVault()
        case .sendPrompt:
            if !isSendingTurn && !promptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                submitPromptPreview()
            }
        case .openShortcutKeysGuide:
            activeDocSheet = .shortcutKeys
        case .stopActiveSend:
            if isSendingTurn {
                cancelActiveSend()
            }
        case .switchVaultFolder:
            switchVaultFolder()
        case .openThirdPartyNotices:
            activeDocSheet = .thirdPartyNoticesAndConsent
        case .toggleCloudPrivateFolder:
            setCloudPrivateFolder(!isCloudPrivateFolder)
        case .toggleConversationPane:
            toggleWorkspacePane(.conversation)
        case .toggleDarkMode:
            setDarkModeEnabled(!isDarkModeActive)
        case .toggleInspectorPane:
            toggleWorkspacePane(.inspector)
        case .toggleMatchSystemAppearance:
            setMatchSystemAppearance(appearanceMode != .system)
        case .toggleNotesAndSearchPane:
            toggleWorkspacePane(.notesList)
        }
    }

    var preferredSwiftUIColorScheme: ColorScheme? {
        switch appearanceMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var systemIsCurrentlyDark: Bool {
        if appearanceMode == .system,
           let best = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) {
            return best == .darkAqua
        }
        return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    var isDarkModeActive: Bool {
        appearanceMode.effectiveIsDarkMode(systemIsDark: systemIsCurrentlyDark)
    }

    func setAppearanceMode(_ mode: AppAppearanceMode) {
        appearanceMode = mode
        applyNativeMacOSAppearance()
        persistPreferences()
        switch mode {
        case .system:
            statusBanner = "Appearance set to Auto mode (matching macOS System Appearance)."
        case .light:
            statusBanner = "Appearance switched to macOS Light mode."
        case .dark:
            statusBanner = "Appearance switched to macOS Dark mode."
        }
    }

    func setDarkModeEnabled(_ enabled: Bool) {
        setAppearanceMode(AppAppearanceMode.fromDarkModeToggle(enabled))
    }

    func setMatchSystemAppearance(_ matchSystem: Bool) {
        if matchSystem {
            setAppearanceMode(.system)
        } else {
            setAppearanceMode(AppAppearanceMode.fromDarkModeToggle(systemIsCurrentlyDark))
        }
    }

    func applyNativeMacOSAppearance(resolvedSystemIsDark: Bool? = nil) {
        let targetAppearance: NSAppearance?
        switch appearanceMode {
        case .system:
            targetAppearance = nil
        case .light:
            targetAppearance = NSAppearance(named: .aqua)
        case .dark:
            targetAppearance = NSAppearance(named: .darkAqua)
        }
        let effectiveDark = appearanceMode.effectiveIsDarkMode(
            systemIsDark: resolvedSystemIsDark ?? systemIsCurrentlyDark
        )
        let windowBackground: NSColor = effectiveDark ? .black : .white
        NSApp?.appearance = targetAppearance
        for window in NSApp?.windows ?? [] {
            window.appearance = targetAppearance
            window.backgroundColor = windowBackground
        }
    }

    func persistPreferences() {
        let snapshot = WorkspacePersistedPreferences(
            modelPreferences: modelPreferences,
            apiKeyMetadataRows: apiKeyProfiles,
            consentedHosts: consentedHostsList.sorted(),
            monthlyAUDCeiling: monthlyAUDCeiling,
            activeClassificationScheme: activeClassificationScheme,
            isNotesListVisible: paneVisibility.isNotesListVisible,
            isConversationVisible: paneVisibility.isConversationVisible,
            isInspectorVisible: paneVisibility.isInspectorVisible,
            appearanceMode: appearanceMode,
            shortcutPreferences: shortcutPreferences
        )
        settingsStore.savePreferences(snapshot)
    }

    func applyMonthlyAUDCeilingChange() {
        persistPreferences()
        let gate = egressGate
        let newCeiling = monthlyAUDCeiling
        Task {
            await gate.updateMonthlyCeilingAUD(newCeiling)
        }
    }

    func moveModelUp(_ modelID: String) {
        modelPreferences.moveUp(modelID: modelID)
        persistPreferences()
    }

    func moveModelDown(_ modelID: String) {
        modelPreferences.moveDown(modelID: modelID)
        persistPreferences()
    }

    func setWorkspacePaneVisible(_ visible: Bool, for pane: WorkspaceSpacePane) {
        if paneVisibility.setVisible(visible, for: pane) {
            persistPreferences()
        }
    }

    func expandAllWorkspacePanes() {
        paneVisibility.expandAll()
        persistPreferences()
    }

    func loadScopedInstructionAndPrivacyFromVault() {
        let vault = vaultActor
        let scope = inspectorScope.persistenceLayer
        let folder = selectedFolderPath
        let noteRelPath = selectedNoteRecord?.relativePath

        Task {
            let state = await VaultInstructionPersistence.loadScopedState(
                vault: vault,
                scope: scope,
                folderPath: folder,
                selectedNoteRelativePath: noteRelPath
            )
            self.isLoadingScopedState = true
            self.scopedInstructionText = state.instructionText
            self.scopedInstructionRelativePath = state.targetRelativePath
            self.scopedInstructionSavedOnDisk = state.hasSavedFile
            self.isCloudPrivateFolder = state.isFolderCloudPrivate
            self.inheritedCloudPrivateFromParent = state.inheritedCloudPrivateFromParent
            self.isLoadingScopedState = false
        }
    }

    func saveScopedInstructionToVault() {
        let vault = vaultActor
        let scope = inspectorScope.persistenceLayer
        let folder = selectedFolderPath
        let noteRelPath = selectedNoteRecord?.relativePath
        let text = scopedInstructionText
        let cloudPrivate = isCloudPrivateFolder

        Task {
            do {
                let savedPath = try await VaultInstructionPersistence.saveScopedInstruction(
                    vault: vault,
                    scope: scope,
                    folderPath: folder,
                    selectedNoteRelativePath: noteRelPath,
                    instructionText: text,
                    isCloudPrivateFolder: cloudPrivate
                )
                self.scopedInstructionRelativePath = savedPath
                self.scopedInstructionSavedOnDisk = true
                self.statusBanner = "Saved \(scope.rawValue) instructions to '\(savedPath)'."
                self.scanVaultOnLifecycleEvent(reason: "save_instructions", autoLearnMemories: true)
            } catch {
                self.statusBanner = "Could not save \(scope.rawValue) instructions: \(error)"
            }
        }
    }

    func setCloudPrivateFolder(_ newValue: Bool) {
        guard !isLoadingScopedState else { return }
        if inheritedCloudPrivateFromParent && !newValue {
            statusBanner = "Cloud-Private is inherited from a parent folder's _project.md and remains sealed."
            return
        }
        isCloudPrivateFolder = newValue
        let vault = vaultActor
        let folder = selectedFolderPath
        let fallbackText = (inspectorScope == .project) ? scopedInstructionText : nil

        Task {
            do {
                let savedPath = try await VaultInstructionPersistence.saveFolderCloudPrivate(
                    vault: vault,
                    folderPath: folder,
                    isCloudPrivate: newValue,
                    fallbackProjectInstructionText: fallbackText
                )
                self.statusBanner = newValue
                    ? "Sealed folder as Cloud-Private in '\(savedPath)'."
                    : "Cleared Cloud-Private flag in '\(savedPath)'."
                if self.inspectorScope == .project {
                    self.scopedInstructionRelativePath = savedPath
                    self.scopedInstructionSavedOnDisk = true
                }
                self.scanVaultOnLifecycleEvent(reason: "cloud_private_toggle", autoLearnMemories: false)
            } catch {
                self.statusBanner = "Could not update Cloud-Private flag: \(error)"
            }
        }
    }

    private func startMonitoringVaultFolder() {
        folderMonitor?.stop()
        let monitor = VaultFolderMonitor(rootURL: vaultRootURL) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scanVaultOnLifecycleEvent(reason: "finder_folder_change", autoLearnMemories: true)
            }
        }
        monitor.start()
        folderMonitor = monitor
    }

    private func registerAppActivationObserver() {
        appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.organizeMainMenuBarAlphabetically()
                self?.scanVaultOnLifecycleEvent(reason: "app_active", autoLearnMemories: true)
            }
        }
        appLaunchObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleAlphabeticalMenuBarSync()
            }
        }
        windowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.organizeMainMenuBarAlphabetically()
            }
        }
    }

    func scheduleAlphabeticalMenuBarSync() {
        organizeMainMenuBarAlphabetically()
        DispatchQueue.main.async { [weak self] in
            self?.organizeMainMenuBarAlphabetically()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.organizeMainMenuBarAlphabetically()
        }
    }

    /// Removes `Settings…`/`Preferences…` from under the leading App Name menu and sorts all top-level
    /// menu bar items on the same row as `Help` strictly alphabetically (e.g. `Edit`, `File`, `Help`, `Settings`, `View`, `Window`).
    func organizeMainMenuBarAlphabetically() {
        guard let mainMenu = NSApp?.mainMenu, mainMenu.items.count > 1 else { return }

        // 1. Ensure `Settings…` / `Preferences…` is absent from the App Name menu (index 0).
        if let appSubmenu = mainMenu.items.first?.submenu {
            let settingsItems = appSubmenu.items.filter {
                MenuBarTitleSorter.isAppMenuSettingsItemTitle($0.title)
            }
            for item in settingsItems {
                appSubmenu.removeItem(item)
            }
            // Collapse any consecutive or leading/trailing separators left after removing Settings.
            var idx = 0
            while idx < appSubmenu.items.count {
                let current = appSubmenu.items[idx]
                let isRedundantSeparator = current.isSeparatorItem && (
                    idx == 0 ||
                    idx == appSubmenu.items.count - 1 ||
                    appSubmenu.items[idx - 1].isSeparatorItem
                )
                if isRedundantSeparator {
                    appSubmenu.removeItem(at: idx)
                } else {
                    idx += 1
                }
            }
        }

        // 2. Sort all top-level menus on the same row as `Help` (indices 1...) alphabetically.
        let rowItems = Array(mainMenu.items.dropFirst())
        guard rowItems.count > 1 else { return }
        let titles = rowItems.map { item -> String in
            let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
            return item.submenu?.title ?? ""
        }
        let sortedOrder = MenuBarTitleSorter.sortedIndices(forTopLevelRowTitles: titles)
        let alreadySorted = sortedOrder.enumerated().allSatisfy { $0.offset == $0.element }
        guard !alreadySorted else { return }

        let savedHelpMenu = NSApp?.helpMenu
        let savedWindowsMenu = NSApp?.windowsMenu
        let orderedItems = sortedOrder.map { rowItems[$0] }

        for item in rowItems {
            mainMenu.removeItem(item)
        }
        for item in orderedItems {
            mainMenu.addItem(item)
        }

        if let savedHelpMenu {
            NSApp?.helpMenu = savedHelpMenu
        }
        if let savedWindowsMenu {
            NSApp?.windowsMenu = savedWindowsMenu
        }
    }

    var effectiveActiveModelID: String {
        modelPreferences.resolveActiveModelID(
            conversationModelOverride: selectedConversationModelID,
            projectFolderPath: selectedFolderPath
        )
    }

    var visibleNotesInSelectedFolder: [IndexedNoteRecord] {
        let query = vaultSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = query.isEmpty ? nil : SearchOperatorParser.parseSearchField(query)
        return indexedNotes.filter { note in
            let matchesFolder = selectedFolderPath == "AI memories"
                || (selectedFolderPath == "Inbox" && note.folderPath == ".")
                || note.folderPath == selectedFolderPath
                || note.relativePath.hasPrefix(selectedFolderPath + "/")
            guard matchesFolder else { return false }
            guard let parsed else { return true }
            return parsed.matches(note.searchDocument)
        }
    }

    func toggleWorkspacePane(_ pane: WorkspaceSpacePane) {
        if paneVisibility.toggle(pane) {
            persistPreferences()
        }
    }

    func requestFocusVaultSearch() {
        paneVisibility.ensureVisible(.notesList)
        focusVaultSearchTrigger += 1
    }

    func insertSearchOperatorTemplate(_ template: String) {
        paneVisibility.ensureVisible(.notesList)
        let existing = vaultSearchQuery.trimmingCharacters(in: .whitespaces)
        vaultSearchQuery = existing.isEmpty ? template : "\(existing) \(template)"
        focusVaultSearchTrigger += 1
    }

    var searchOperatorNotices: [String] {
        guard !vaultSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return SearchOperatorParser.parseSearchField(vaultSearchQuery).unsupportedNotices
    }

    var liveRedactionPreview: PreSendRedactionPreview {
        ComplianceDisclosureBuilder.buildRedactionPreview(
            rawOutboundText: promptDraft,
            redactPersonalNames: true,
            isDeepResearchRun: isDeepResearchEnabled
        )
    }

    // MARK: - Vault & Note Lifecycle Actions

    func scanVaultOnLifecycleEvent(reason: String, autoLearnMemories: Bool = true) {
        if isScanningVault {
            if autoLearnMemories {
                pendingAutoLearnRescan = true
            }
            return
        }
        guard let index = vaultIndexActor else { return }
        isScanningVault = true
        let vault = vaultActor
        let scheme = activeClassificationScheme
        let classifier = catalogClassifier
        let logger = diagnosticsLogger

        Task {
            defer {
                self.isScanningVault = false
                if self.pendingAutoLearnRescan {
                    self.pendingAutoLearnRescan = false
                    self.scanVaultOnLifecycleEvent(reason: "queued_finder_change", autoLearnMemories: true)
                }
            }
            do {
                let report = try await index.scanVault()
                let notes = try await index.allIndexedNotes()
                self.indexedNotes = notes
                self.syncDiscoveredProjectFolders(from: notes)

                if autoLearnMemories && (report.indexedOrUpdatedCount > 0 || report.removedStaleCount > 0 || self.latestCatalogRows.isEmpty) {
                    let backend = await self.resolveFirstTouchpointMemoryBackend()
                    let indexResult: (markdownURL: URL, rows: [MemoryCatalogRow])?
                    if let cloudOrLocal = try? await classifier.rebuildAndExportMarkdownIndex(
                        vault: vault,
                        index: index,
                        scheme: scheme,
                        backend: backend,
                        egressGate: self.egressGate
                    ) {
                        indexResult = cloudOrLocal
                    } else {
                        // Never stall memory indexing on transient cloud 429/503 or offline states; fall back cleanly to local 4-tier analysis.
                        indexResult = try? await classifier.rebuildAndExportMarkdownIndex(
                            vault: vault,
                            index: index,
                            scheme: scheme,
                            backend: .localOnDeviceOrLexical,
                            egressGate: nil
                        )
                    }

                    if let indexResult {
                        self.latestCatalogRows = indexResult.rows
                        self.sentenceMemoryCount = indexResult.rows.reduce(0) { $0 + $1.sentenceMemories.count }
                        self.lastMemoryAnalysisOriginLabel = indexResult.rows.first?.analysisOrigin.displayLabel ?? "Local Sentence-First"
                    }

                    if reason == "finder_folder_change" || reason == "app_active" || reason == "queued_finder_change" {
                        let learnedCount = report.indexedOrUpdatedCount
                        let totalMemories = indexResult?.rows.count ?? notes.count
                        let totalSentences = self.sentenceMemoryCount
                        if learnedCount > 0 {
                            self.statusBanner = "Auto-learned \(learnedCount) Markdown file(s) (\(totalMemories) notes, \(totalSentences) sentence memories, scheme: \(scheme.rawValue), \(self.lastMemoryAnalysisOriginLabel))."
                        } else if report.removedStaleCount > 0 {
                            self.statusBanner = "Updated AI memories after \(report.removedStaleCount) removed file(s) (\(totalMemories) notes, \(totalSentences) sentence memories)."
                        }
                    }
                }

                _ = await logger.recordEvent(
                    subsystem: .sqliteIndex,
                    severity: .info,
                    eventCode: "vault_scan_\(reason)",
                    numericMetrics: [
                        "updated": report.indexedOrUpdatedCount,
                        "removed": report.removedStaleCount,
                        "skipped_stubs": report.skippedCloudOnlyStubCount
                    ]
                )
            } catch {
                self.statusBanner = "Vault scan skipped until a local folder is selected."
            }
        }
    }

    private func syncDiscoveredProjectFolders(from notes: [IndexedNoteRecord]) {
        for note in notes {
            let folder = note.folderPath
            guard folder != ".",
                  folder != "Inbox",
                  folder != "Custom Instructions",
                  folder != "AI memories",
                  !folder.hasPrefix("_research"),
                  !projectFolders.contains(folder) else {
                continue
            }
            if folder.hasPrefix("Projects/") {
                projectFolders.append(folder)
            }
        }
    }

    func switchVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Vault Folder"
        guard panel.runModal() == .OK, let chosenURL = panel.url else { return }

        // Drop every piece of state that belongs to the previous vault before the new one becomes active, so an
        // in-flight send cannot keep writing through the old actor and the old vault's notes / sentence memories can
        // never be recalled into prompts (or targeted by Send / Delete) from the new vault.
        activeSendTask?.cancel()
        activeSendTask = nil
        activeSendToken = nil
        isSendingTurn = false
        selectedNoteRecord = nil
        indexedNotes = []
        latestCatalogRows = []
        sentenceMemoryCount = 0
        activeNoteBodyPreview = ""

        let startedAccess = chosenURL.startAccessingSecurityScopedResource()
        activeSecurityScopedVaultURL?.stopAccessingSecurityScopedResource()
        activeSecurityScopedVaultURL = startedAccess ? chosenURL : nil
        settingsStore.saveVaultFolderBookmark(for: chosenURL)

        vaultRootURL = chosenURL
        vaultActor = VaultActor(vaultRootURL: chosenURL)
        let dbURL = containerRootURL.appendingPathComponent("Index/\(UUID().uuidString).sqlite")
        let ckptURL = containerRootURL.appendingPathComponent("ResearchCheckpoints", isDirectory: true)
        vaultIndexActor = try? VaultIndexActor(vaultRootURL: chosenURL, databaseURL: dbURL)
        deepResearchActor = try? DeepResearchActor(vaultRootURL: chosenURL, checkpointDirectoryURL: ckptURL)
        startMonitoringVaultFolder()
        loadScopedInstructionAndPrivacyFromVault()
        persistPreferences()
        statusBanner = "Switched Vault folder to '\(chosenURL.lastPathComponent)'."
        scanVaultOnLifecycleEvent(reason: "switch_vault", autoLearnMemories: true)
    }

    func revealVaultInFinder() {
        try? FileManager.default.createDirectory(at: vaultRootURL, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([vaultRootURL])
    }

    func startNewConversation() {
        paneVisibility.ensureVisible(.conversation)
        let vault = vaultActor
        let folder = selectedFolderPath == "AI memories" ? "Inbox" : selectedFolderPath
        let ts = FilenameSanitizer.iso8601UTC()
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        let fileName = FilenameSanitizer.sanitizeFilename("\(ts)_conversation", defaultExtension: "md")
        let relPath = "\(folder)/\(fileName)"
        let initialBody = "# New Conversation\n"
        let note = ParsedVaultNote(
            frontmatter: NoteFrontmatter(pinned: false, cloudPrivate: isCloudPrivateFolder),
            body: initialBody
        )
        Task {
            do {
                try await vault.writeCompleteNote(relativePath: relPath, note: note)
                self.selectedNoteRecord = IndexedNoteRecord(
                    noteID: note.frontmatter.id,
                    relativePath: relPath,
                    folderPath: folder,
                    title: "New Conversation",
                    updatedUTC: note.frontmatter.updatedUTC,
                    fileSize: Int64(note.renderMarkdown().utf8.count),
                    mtimeEpoch: Int64(Date().timeIntervalSince1970),
                    bodySHA256: "",
                    revision: note.frontmatter.revision,
                    pinned: false,
                    cloudPrivate: note.frontmatter.cloudPrivate,
                    referenceCount: 0,
                    tags: [],
                    headers: ["New Conversation"],
                    searchableBody: initialBody
                )
                self.promptDraft = ""
                self.activeNoteBodyPreview = initialBody
                self.statusBanner = "Started a new conversation and scanned local folder metadata."
                self.scanVaultOnLifecycleEvent(reason: "new_chat")
            } catch {
                self.statusBanner = "Could not create note in Vault folder."
            }
        }
    }

    func selectNote(_ record: IndexedNoteRecord) {
        paneVisibility.ensureVisible(.conversation)
        selectedNoteRecord = record
        let vault = vaultActor
        Task {
            if let parsed = try? await vault.readNote(relativePath: record.relativePath) {
                self.activeNoteBodyPreview = parsed.body
            }
            self.scanVaultOnLifecycleEvent(reason: "select_note")
        }
    }

    func createNewProjectFolder() {
        let idx = projectFolders.count + 1
        let path = "Projects/New Project \(idx)"
        projectFolders.append(path)
        selectedFolderPath = path
        statusBanner = "Created project folder '\(path)'."
    }

    /// Resolves the first-touchpoint sentence-level AI memory backend:
    /// Uses the active cloud AI model through `EgressGate` when a free-tier cloud model is selected with an existing
    /// local Keychain key and explicit Guideline `5.1.2(i)` host consent (while `cloud_private: true` notes always stay local).
    /// Otherwise runs the identical 4-tier sentence-first hierarchy strictly locally with zero network I/O.
    private func resolveFirstTouchpointMemoryBackend() async -> CatalogClassificationBackend {
        let modelID = effectiveActiveModelID
        guard modelID != "apple-foundation-on-device" else {
            return .localOnDeviceOrLexical
        }
        let matchingProfile = Self.findMatchingAPIKeyProfile(forModelID: modelID, profiles: apiKeyProfiles)
        guard let profile = matchingProfile,
              let endpoint = ProviderTransportActor.resolveEndpointDescriptor(
                modelID: modelID,
                matchingProfile: profile
              ),
              let host = endpoint.endpointURL.host?.lowercased(),
              !host.isEmpty else {
            return .localOnDeviceOrLexical
        }
        // Never trigger unconfirmed paid charges automatically in the background; require verified free-tier + prior host consent.
        guard endpoint.userDeclaredFreeTier,
              let costEval = try? ModelPriceCatalog.baseline2026Dec09.evaluateUpfrontSendCost(
                modelID: modelID,
                userDeclaredFreeTier: endpoint.userDeclaredFreeTier,
                estimatedInputTokens: 1_200,
                reservedOutputTokens: 256
              ),
              !costEval.effectiveIsPaid else {
            return .localOnDeviceOrLexical
        }
        guard await egressGate.hasConsent(forHost: host),
              let (_, secretKey) = try? await apiKeyRegistry.resolveExplicitSingleSecret(forProfileID: profile.id) else {
            return .localOnDeviceOrLexical
        }
        let transport = providerTransport
        return .optInCloudViaEgressGate(
            destinationHost: host,
            modelID: modelID,
            responder: { approvedPayload, _ in
                try await transport.executeApprovedClassificationPrompt(
                    endpoint: endpoint,
                    apiKey: secretKey,
                    approvedPayload: approvedPayload,
                    maxOutputTokens: 256
                )
            }
        )
    }

    func rebuildDerivedMemoryMarkdownIndex() {
        guard let index = vaultIndexActor else { return }
        let vault = vaultActor
        let scheme = activeClassificationScheme
        let classifier = catalogClassifier
        Task {
            do {
                let backend = await self.resolveFirstTouchpointMemoryBackend()
                let result: (markdownURL: URL, rows: [MemoryCatalogRow])
                do {
                    result = try await classifier.rebuildAndExportMarkdownIndex(
                        vault: vault,
                        index: index,
                        scheme: scheme,
                        backend: backend,
                        egressGate: self.egressGate
                    )
                } catch {
                    result = try await classifier.rebuildAndExportMarkdownIndex(
                        vault: vault,
                        index: index,
                        scheme: scheme,
                        backend: .localOnDeviceOrLexical,
                        egressGate: nil
                    )
                }
                self.latestCatalogRows = result.rows
                self.sentenceMemoryCount = result.rows.reduce(0) { $0 + $1.sentenceMemories.count }
                self.lastMemoryAnalysisOriginLabel = result.rows.first?.analysisOrigin.displayLabel ?? "Local Sentence-First"
                self.statusBanner = "Refreshed AI memories/ai_memories_index.md (\(result.rows.count) notes, \(self.sentenceMemoryCount) sentence memories, scheme: \(scheme.rawValue), \(self.lastMemoryAnalysisOriginLabel))."
            } catch {
                self.statusBanner = "Memory overview refresh deferred until Markdown notes exist in the Vault."
            }
        }
    }

    func exportOptionalCatalogCSV() {
        guard let index = vaultIndexActor else { return }
        let vault = vaultActor
        let scheme = activeClassificationScheme
        let classifier = catalogClassifier
        Task {
            do {
                let backend = await self.resolveFirstTouchpointMemoryBackend()
                let result: (csvURL: URL, rows: [MemoryCatalogRow])
                do {
                    result = try await classifier.rebuildAndExportCatalogCSV(
                        vault: vault,
                        index: index,
                        scheme: scheme,
                        backend: backend,
                        egressGate: self.egressGate
                    )
                } catch {
                    result = try await classifier.rebuildAndExportCatalogCSV(
                        vault: vault,
                        index: index,
                        scheme: scheme,
                        backend: .localOnDeviceOrLexical,
                        egressGate: nil
                    )
                }
                self.latestCatalogRows = result.rows
                self.sentenceMemoryCount = result.rows.reduce(0) { $0 + $1.sentenceMemories.count }
                self.lastMemoryAnalysisOriginLabel = result.rows.first?.analysisOrigin.displayLabel ?? "Local Sentence-First"
                self.statusBanner = "Exported AI memories/ai_memories_catalog.csv & ai_memories_sentences.csv (\(result.rows.count) notes, \(self.sentenceMemoryCount) sentence memories, scheme: \(scheme.rawValue))."
            } catch {
                self.statusBanner = "CSV export deferred until Markdown notes exist in the Vault."
            }
        }
    }

    // MARK: - Composer, References, Attachments, Deep Research & Delete Note

    func addReferenceURLRow() {
        switch WorkspaceGuards.classifyReferenceURL(referenceURLInput) {
        case .searchEngineWebGroundingOptIn(let engine):
            isWebGroundingEnabledViaURL = true
            activeReferenceURLs.append(referenceURLInput.trimmingCharacters(in: .whitespacesAndNewlines))
            referenceURLInput = ""
            statusBanner = "Open-web search enabled (\(engine) gesture) — executes via selected model provider's web tool."
        case .specificPageReference(let url):
            activeReferenceURLs.append(url.absoluteString)
            referenceURLInput = ""
            statusBanner = "Added untrusted HTTPS page reference: \(url.host ?? "page")."
        case .rejectedUnsafeURL(let reason):
            statusBanner = "Reference URL refused: \(reason)"
        }
    }

    func removeReferenceURL(_ urlString: String) {
        activeReferenceURLs.removeAll { $0 == urlString }
        isWebGroundingEnabledViaURL = activeReferenceURLs.contains { raw in
            if case .searchEngineWebGroundingOptIn = WorkspaceGuards.classifyReferenceURL(raw) {
                return true
            }
            return false
        }
        if !isWebGroundingEnabledViaURL {
            statusBanner = "Returned to 100% private Vault-only mode."
        }
    }

    func cancelActiveSend() {
        activeSendTask?.cancel()
        activeSendTask = nil
        activeSendToken = nil
        isSendingTurn = false
        statusBanner = "Stopped active request."
    }

    func approvePendingHostConsentAndContinue() {
        guard let disclosure = pendingHostConsentDisclosure else { return }
        let host = disclosure.destinationHost
        let gate = egressGate
        pendingHostConsentDisclosure = nil
        Task {
            await gate.grantConsent(forHost: host)
            self.consentedHostsList = await gate.allConsentedHosts()
            self.persistPreferences()
            self.statusBanner = "Granted outbound consent for \(host)."
            self.submitPromptPreview(userConfirmedCrisis: true, userConfirmedCost: false)
        }
    }

    func approvePendingCostAndContinue() {
        pendingCostConfirmation = nil
        submitPromptPreview(userConfirmedCrisis: true, userConfirmedCost: true)
    }

    func approvePendingCrisisAndContinue() {
        pendingCrisisNotice = nil
        submitPromptPreview(userConfirmedCrisis: true, userConfirmedCost: false)
    }

    func submitPromptPreview(
        userConfirmedCrisis: Bool = false,
        userConfirmedCost: Bool = false
    ) {
        let prompt = promptDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        let vaultLabel = vaultRootURL.lastPathComponent.isEmpty ? "Vault" : vaultRootURL.lastPathComponent
        if let denied = WorkspaceGuards.evaluateForgetPrompt(prompt, vaultDisplayPath: vaultLabel) {
            statusBanner = "\(denied.deniedHeader) \(denied.instructionsBody)"
            return
        }

        // Offline Crisis Card check runs locally BEFORE any network or consent dialog.
        if !userConfirmedCrisis, let crisis = EgressGate.detectOfflineCrisisNotice(in: prompt) {
            pendingCrisisNotice = crisis
            return
        }

        if isDeepResearchEnabled && !showingRedactionPreview {
            showingRedactionPreview = true
            return
        }

        let modelID = effectiveActiveModelID
        let relPath = selectedNoteRecord?.relativePath ?? "Inbox/active_conversation.md"
        let isLocalOnDevice = (modelID == ModelDropdownPreferences.defaultLocalModelID)

        // The conversation being appended to may live in a sealed folder (or carry `cloud_private: true`) even while the
        // sidebar shows another folder or the "AI memories" pseudo-folder, so privacy is derived from the note as well.
        let conversationIsCloudPrivate = WorkspaceGuards.conversationIsCloudPrivate(
            selectedFolderIsCloudPrivate: isCloudPrivateFolder,
            selectedNote: selectedNoteRecord,
            indexedNotes: indexedNotes
        )
        if !isLocalOnDevice && conversationIsCloudPrivate {
            statusBanner = "Blocked: Cloud-Private folders remain strictly on this Mac and cannot send to external model '\(modelID)'."
            return
        }

        activeSendTask?.cancel()
        let sendToken = UUID()
        activeSendToken = sendToken
        isSendingTurn = true

        let vault = vaultActor
        let index = vaultIndexActor
        let gate = egressGate
        let transport = providerTransport
        let registry = apiKeyRegistry
        let refURLs = activeReferenceURLs
        let isCloudPrivate = conversationIsCloudPrivate
        let ceilingAUD = monthlyAUDCeiling
        let currentScope = inspectorScope
        let currentInstruction = scopedInstructionText
        let currentFolder = selectedFolderPath
        let profilesSnapshot = apiKeyProfiles
        let activeScheme = activeClassificationScheme
        let privateNoteIDs = Set(indexedNotes.filter(\.cloudPrivate).map(\.noteID))
        let eligibleMemoryRows = isLocalOnDevice
            ? latestCatalogRows
            : latestCatalogRows.filter { !privateNoteIDs.contains($0.noteID) }
        let sentenceMemorySummaries = CatalogClassifierActor.buildSentenceMemoryRecallSummaries(
            rows: eligibleMemoryRows,
            scheme: activeScheme,
            promptQuery: prompt,
            maxSummaries: isLocalOnDevice ? 5 : 14
        )

        activeSendTask = Task {
            defer {
                if self.activeSendToken == sendToken {
                    self.isSendingTurn = false
                    self.activeSendTask = nil
                    self.activeSendToken = nil
                }
            }

            await self.consentRestoreTask?.value

            // Retrieve top relevant local Vault memory passages for context assembly.
            var candidatePassages: [CandidateContextPassage] = []
            if let index {
                let parsedQuery = SearchOperatorParser.parseSearchField(prompt)
                if let hits = try? await index.search(
                    query: parsedQuery,
                    includeCloudPrivate: isLocalOnDevice,
                    limit: isLocalOnDevice ? 3 : 6
                ) {
                    let privateNoteIDsForPassages = Set(self.indexedNotes.filter(\.cloudPrivate).map(\.noteID))
                    candidatePassages = hits.map {
                        CandidateContextPassage(hit: $0, isCloudPrivate: privateNoteIDsForPassages.contains($0.noteID))
                    }
                }
            }

            let cascade = await VaultInstructionPersistence.buildLiveCascade(
                vault: vault,
                folderPath: currentFolder,
                selectedNoteRelativePath: relPath,
                activeEditorScope: currentScope.persistenceLayer,
                activeEditorText: currentInstruction,
                conversationIsCloudPrivate: isCloudPrivate
            )

            if !isLocalOnDevice && cascade.effectiveIsCloudPrivate {
                self.statusBanner = "Blocked: Cloud-Private folder policy (including inherited parent _project.md) prevents sending to external model '\(modelID)'."
                return
            }

            // 1. Local On-Device Path (`apple-foundation-on-device`, zero network, TN3193 compact budget).
            if isLocalOnDevice {
                do {
                    let envelope = try ContextAssembler.assemble(
                        mode: .onDeviceTN3193,
                        cascade: cascade,
                        retrievedPassages: candidatePassages,
                        matchingCatalogSummaries: sentenceMemorySummaries,
                        userPrompt: prompt
                    )
                    let pending = try await vault.beginTurnWrite(
                        relativePath: relPath,
                        existingExpectedRevision: nil,
                        userPrompt: prompt
                    )
                    self.activeNoteBodyPreview = pending.body
                    self.promptDraft = ""

                    let memorySummary = candidatePassages.isEmpty
                        ? "No matching local vault passages retrieved for this prompt."
                        : "Referenced \(candidatePassages.count) local vault memory passage(s): " + candidatePassages.map(\.hit.title).joined(separator: ", ") + "."
                    let reply = """
                    On-device local reply (\(modelID), TN3193 budget: \(envelope.estimatedInputTokens)/\(TN3193TokenBudget.compactSafeBudget) tokens, zero network requests).

                    \(memorySummary)

                    Prompt saved cleanly to `\(relPath)`. To query an external cloud model, select it in the Model menu and add a Keychain API key in Settings.
                    """
                    let completed = try await vault.completeTurnWrite(
                        relativePath: relPath,
                        expectedRevision: pending.frontmatter.revision,
                        assistantReply: reply,
                        modelID: modelID
                    )
                    self.activeNoteBodyPreview = completed.body
                    self.statusBanner = envelope.didTruncateInstructions
                        ? "Saved local on-device turn (custom instructions truncated to fit TN3193 4,096-token budget)."
                        : "Completed local on-device turn (\(modelID), zero network)."
                    self.scanVaultOnLifecycleEvent(reason: "turn_saved")
                } catch {
                    self.statusBanner = "Unable to complete local on-device turn: \(error)"
                }
                return
            }

            // 2. External Cloud HTTPS Path (Strictly gated via EgressGate, Guideline 5.1.2(i) Consent & Cost Guard).
            let matchingProfile = Self.findMatchingAPIKeyProfile(forModelID: modelID, profiles: profilesSnapshot)
            guard let endpoint = ProviderTransportActor.resolveEndpointDescriptor(
                modelID: modelID,
                matchingProfile: matchingProfile
            ), let destinationHost = endpoint.endpointURL.host?.lowercased() else {
                self.statusBanner = "No HTTPS endpoint configured for '\(modelID)'. Add a provider in Settings > API Keys (+)."
                return
            }

            do {
                let envelope = try ContextAssembler.assemble(
                    mode: .cloudCacheStable(),
                    cascade: cascade,
                    retrievedPassages: candidatePassages,
                    matchingCatalogSummaries: sentenceMemorySummaries,
                    userPrompt: prompt
                )

                // Check Guideline 5.1.2(i) Per-Host Consent BEFORE opening any socket.
                let hasConsent = await gate.hasConsent(forHost: destinationHost)
                if !hasConsent {
                    self.pendingHostConsentDisclosure = ComplianceDisclosureBuilder.buildHostConsentDisclosure(
                        destinationHost: destinationHost,
                        isFreeTierEndpoint: endpoint.userDeclaredFreeTier,
                        includesWebGroundingQuery: self.isWebGroundingEnabledViaURL
                    )
                    return
                }

                // Check Upfront Paid-Model Cost Confirmation (dated catalog overrides mistaken Free badge).
                let costEval = try ModelPriceCatalog.baseline2026Dec09.evaluateUpfrontSendCost(
                    modelID: modelID,
                    userDeclaredFreeTier: endpoint.userDeclaredFreeTier,
                    estimatedInputTokens: envelope.estimatedInputTokens,
                    reservedOutputTokens: envelope.reservedOutputTokens,
                    expectedWebSearches: self.isWebGroundingEnabledViaURL ? 1 : 0,
                    isDeepResearchRun: self.isDeepResearchEnabled,
                    userConfiguredUSDtoAUDRate: 1.55
                )
                if costEval.effectiveIsPaid && !userConfirmedCost {
                    self.pendingCostConfirmation = costEval
                    return
                }

                guard let profile = matchingProfile else {
                    self.statusBanner = "No local Keychain API key configured for '\(endpoint.providerName)'. Open Settings > API Keys (+) to add one (zero preset keys bundled)."
                    return
                }

                let (_, secretKey) = try await registry.resolveExplicitSingleSecret(forProfileID: profile.id)
                await gate.updateMonthlyCeilingAUD(ceilingAUD)

                let report = try await transport.executeSingleTurn(
                    endpoint: endpoint,
                    apiKey: secretKey,
                    noteRelativePath: relPath,
                    existingExpectedRevision: nil,
                    rawUserPromptForVault: prompt,
                    assembledEnvelope: envelope,
                    activeReferenceURLInputs: refURLs,
                    isCloudPrivateFolder: isCloudPrivate,
                    userConfirmedCrisisProceed: userConfirmedCrisis,
                    vault: vault,
                    egressGate: gate
                )
                self.activeNoteBodyPreview = report.updatedNote.body
                self.promptDraft = ""
                self.consentedHostsList = await gate.allConsentedHosts()
                self.persistPreferences()
                let costNote = report.estimatedCostAUD > 0
                    ? String(format: " (est. AUD %.4f)", report.estimatedCostAUD)
                    : " (Free tier)"
                self.statusBanner = "Completed turn via \(endpoint.providerName) (\(modelID))\(costNote)."
                self.scanVaultOnLifecycleEvent(reason: "turn_saved")
            } catch let transportErr as ProviderTransportError {
                switch transportErr {
                case .freeModelHardStopped(let code, _):
                    self.statusBanner = "Paused: Free model returned HTTP \(code) — stopped immediately without calling any paid model."
                case .egressRejected(let egressErr):
                    switch egressErr {
                    case .monthlySpendingCeilingExceeded(let projected, let ceiling):
                        self.statusBanner = String(format: "Blocked: Projected spend (AUD %.2f) exceeds your monthly ceiling (AUD %.2f).", projected, ceiling)
                    case .cloudPrivateFolderBlocked:
                        self.statusBanner = "Blocked: Cloud-Private folders never enter EgressGate."
                    case .hostConsentRequired(let host):
                        self.pendingHostConsentDisclosure = ComplianceDisclosureBuilder.buildHostConsentDisclosure(
                            destinationHost: host,
                            isFreeTierEndpoint: endpoint.userDeclaredFreeTier,
                            includesWebGroundingQuery: self.isWebGroundingEnabledViaURL
                        )
                    case .crisisConfirmationRequired(let notice):
                        self.pendingCrisisNotice = notice
                    default:
                        self.statusBanner = "EgressGate blocked request: \(egressErr)"
                    }
                case .modelCannotSearchWeb(let mid):
                    self.statusBanner = "Web search is not supported by '\(mid)'. Remove the search engine URL in References or choose a web-capable model."
                case .upstreamHTTPFailure(let code):
                    self.statusBanner = "Provider returned HTTP \(code). Your prompt was preserved locally."
                default:
                    self.statusBanner = "Provider dispatch paused: \(transportErr)"
                }
            } catch {
                self.statusBanner = "Could not complete turn: \(error)"
            }
        }
    }

    private static func findMatchingAPIKeyProfile(
        forModelID modelID: String,
        profiles: [APIKeyProfileRow]
    ) -> APIKeyProfileRow? {
        if let exact = profiles.first(where: { $0.verifiedModelIDs.contains(modelID) }) {
            return exact
        }
        let lower = modelID.lowercased()
        if lower.contains("gemini") {
            return profiles.first { $0.provider == .gemini }
        }
        if lower.contains("claude") {
            return profiles.first { $0.provider == .anthropic }
        }
        if lower.contains("gpt") {
            return profiles.first { $0.provider == .openAI }
        }
        return profiles.first
    }

    func presentAttachmentPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Reference in Place"
        guard panel.runModal() == .OK else { return }

        let coordinator = attachmentCoordinator
        let chosen = panel.urls
        Task {
            var added: [String] = []
            for url in chosen {
                let startedAccess = url.startAccessingSecurityScopedResource()
                if let ref = try? await coordinator.referenceInPlace(url: url),
                   case .referencedInPlace(_, let name, let isDir) = ref {
                    if startedAccess {
                        self.accessedAttachmentURLs.append(url)
                    }
                    added.append(isDir ? "[Folder] \(name) (In-Place)" : "[File] \(name) (In-Place)")
                } else if startedAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            self.attachedItemDescriptions.append(contentsOf: added)
            self.statusBanner = "Referenced \(added.count) item(s) in place via security-scoped bookmarks."
        }
    }

    func runDeepResearchOnSelectedFolder() {
        guard let orchestrator = deepResearchActor, let index = vaultIndexActor else { return }
        let vault = vaultActor
        let folder = selectedFolderPath
        let question = promptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Synthesise key themes across \(folder)"
            : promptDraft

        Task {
            do {
                let report = try await orchestrator.runOrResume(
                    scope: .projectFolder(folderPrefix: folder),
                    researchQuestion: question,
                    backend: .onDeviceStatelessMicroBatch { prompt, _ in
                        "Local TN3193 stateless batch synthesis (\(TokenEstimator.estimateTokens(for: prompt)) input tokens)."
                    },
                    vault: vault,
                    index: index,
                    userApprovedCloudStubDownload: false
                )
                self.statusBanner = "Deep Research report saved to \(report.outputRelativePath)."
                self.scanVaultOnLifecycleEvent(reason: "deep_research")
            } catch let err as DeepResearchError {
                self.statusBanner = "Deep Research paused/gated: \(err)"
            } catch {
                self.statusBanner = "Deep Research did not run: \(error)"
            }
        }
    }

    func prepareDeleteSelectedNote() {
        guard let selected = selectedNoteRecord else { return }
        citingResearchReportsForPendingDelete = DeepResearchActor.findResearchSynthesesCiting(
            noteID: selected.noteID,
            vaultRootURL: vaultRootURL
        )
        showingDeleteConfirmation = true
    }

    func confirmLocalTrashDeletion() {
        guard let selected = selectedNoteRecord else {
            showingDeleteConfirmation = false
            return
        }
        let vault = vaultActor
        let index = vaultIndexActor
        Task {
            do {
                _ = try await vault.moveNoteToTrash(relativePath: selected.relativePath)
                try? await index?.deleteNote(noteID: selected.noteID)
                self.selectedNoteRecord = nil
                self.activeNoteBodyPreview = ""
                self.citingResearchReportsForPendingDelete = []
                self.showingDeleteConfirmation = false
                self.statusBanner = "Moved '\(selected.title)' to macOS Trash and purged local SQLite index rows."
                self.scanVaultOnLifecycleEvent(reason: "delete_note")
            } catch {
                self.citingResearchReportsForPendingDelete = []
                self.showingDeleteConfirmation = false
                self.statusBanner = "Could not move '\(selected.title)' to macOS Trash; local file and search index were preserved."
            }
        }
    }

    // MARK: - Settings Actions (`+` API Keys, Consent Revocation & Transient Diagnostics Wipe)

    func addPlusAPIKeyFromSettings() {
        let provider: SupportedProviderKind
        switch newKeyProvider {
        case .gemini: provider = .gemini
        case .anthropic: provider = .anthropic
        case .openAI: provider = .openAI
        case .xAI: provider = .xAI
        case .groq: provider = .groq
        case .mistral: provider = .mistral
        case .openRouter: provider = .openRouter
        case .customHTTPS:
            provider = .customHTTPSHost(
                endpointURLString: newKeyCustomHostURL,
                userConfirmedJurisdiction: newKeyCustomJurisdictionConfirmed
            )
        }

        let registry = apiKeyRegistry
        let nick = newKeyNickname
        let secret = newKeySecretInput
        let declaredFree = newKeyDeclaredFreeTier
        Task {
            do {
                _ = try await registry.addPlusAPIKeyProfile(
                    nickname: nick,
                    provider: provider,
                    rawSecretKey: secret,
                    userDeclaredFreeTier: declaredFree
                )
                self.apiKeyProfiles = await registry.allProfiles()
                self.persistPreferences()
                self.newKeyNickname = ""
                self.newKeySecretInput = ""
                self.newKeyDeclaredFreeTier = false
                self.statusBanner = "Saved API key profile to local macOS Keychain (This Device Only)."
            } catch {
                self.statusBanner = "Could not save API key profile: \(error)"
            }
        }
    }

    func deleteAPIKeyProfile(_ id: UUID) {
        let registry = apiKeyRegistry
        Task {
            try? await registry.removeAPIKeyProfile(id: id)
            self.apiKeyProfiles = await registry.allProfiles()
            self.persistPreferences()
        }
    }

    func revokeHostConsent(_ host: String) {
        let gate = egressGate
        Task {
            await gate.withdrawConsent(forHost: host)
            self.consentedHostsList.removeAll { $0 == host }
            self.persistPreferences()
            self.statusBanner = "Withdrew outbound consent for \(host)."
        }
    }

    func wipeTransientDiagnostics() {
        let logger = diagnosticsLogger
        Task {
            await logger.wipeAllTransientDiagnostics()
            self.statusBanner = "Wiped all transient diagnostic records from memory."
        }
    }
}

// MARK: - Pure Black/White + Blue Accent Monochrome Theme & Readability Outlines

struct SheafmarkMonochromeTheme {
    let tokens: MonochromePaletteTokens

    init(colorScheme: ColorScheme) {
        self.tokens = (colorScheme == .dark) ? .dark : .light
    }

    var surface: Color {
        tokens.isDarkMode ? .black : .white
    }

    var foreground: Color {
        tokens.isDarkMode ? .white : .black
    }

    var secondaryForeground: Color {
        foreground.opacity(tokens.secondaryForegroundOpacity)
    }

    var outline: Color {
        foreground.opacity(tokens.primaryOutlineOpacity)
    }

    var subtleOutline: Color {
        foreground.opacity(tokens.subtleOutlineOpacity)
    }

    var accentBlue: Color {
        .blue
    }
}

struct MonochromeOutlinedButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    var lineWidth: CGFloat = 1
    var prominentWeight: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let theme = SheafmarkMonochromeTheme(colorScheme: colorScheme)
        configuration.label
            .font(prominentWeight ? .body.weight(.semibold) : .body)
            .foregroundStyle(theme.foreground.opacity(isEnabled ? 1.0 : 0.45))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        theme.outline.opacity(isEnabled ? (configuration.isPressed ? 1.0 : 0.85) : 0.35),
                        lineWidth: configuration.isPressed ? lineWidth + 0.5 : lineWidth
                    )
            )
            .opacity(configuration.isPressed ? 0.78 : 1.0)
    }
}

struct MonochromeToggleButtonStyle: ToggleStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let theme = SheafmarkMonochromeTheme(colorScheme: colorScheme)
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .foregroundStyle(configuration.isOn ? Color.white : theme.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(configuration.isOn ? theme.accentBlue : theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(
                            configuration.isOn ? theme.accentBlue : theme.outline,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1.0 : 0.45)
    }
}

struct MonochromeDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = SheafmarkMonochromeTheme(colorScheme: colorScheme)
        Rectangle()
            .fill(theme.subtleOutline)
            .frame(height: 1)
    }
}

extension View {
    func monochromeFieldOutline(_ theme: SheafmarkMonochromeTheme) -> some View {
        self
            .textFieldStyle(.plain)
            .foregroundStyle(theme.foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(theme.outline, lineWidth: 1)
            )
    }

    func monochromeCardOutline(_ theme: SheafmarkMonochromeTheme, subtle: Bool = false) -> some View {
        self
            .background(theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(subtle ? theme.subtleOutline : theme.outline, lineWidth: 1)
            )
    }
}

struct SheafmarkMainWindowView: View {
    @Bindable var viewModel: WorkspaceViewModel
    @FocusState private var isVaultSearchFocused: Bool
    @FocusState private var isPromptComposerFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var theme: SheafmarkMonochromeTheme {
        SheafmarkMonochromeTheme(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationSplitView {
            sidebarPane
        } detail: {
            detailSplitPanes
        }
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .tint(.blue)
        .onChange(of: colorScheme) { _, newScheme in
            viewModel.applyNativeMacOSAppearance(resolvedSystemIsDark: newScheme == .dark)
        }
        .onChange(of: viewModel.inspectorScope) { _, _ in
            viewModel.loadScopedInstructionAndPrivacyFromVault()
        }
        .onChange(of: viewModel.selectedFolderPath) { _, _ in
            viewModel.loadScopedInstructionAndPrivacyFromVault()
        }
        .onChange(of: viewModel.selectedNoteRecord?.relativePath) { _, _ in
            viewModel.loadScopedInstructionAndPrivacyFromVault()
        }
        .onChange(of: viewModel.activeClassificationScheme) { _, _ in
            viewModel.persistPreferences()
            viewModel.rebuildDerivedMemoryMarkdownIndex()
        }
        .sheet(item: $viewModel.activeDocSheet) { sheet in
            documentationSheetView(for: sheet)
        }
        .sheet(isPresented: $viewModel.showingSettingsSheet) {
            SheafmarkSettingsSheetView(viewModel: viewModel)
                .tint(.blue)
                .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
        }
        .sheet(isPresented: $viewModel.showingRedactionPreview) {
            redactionPreviewSheetView
        }
        .sheet(isPresented: Binding(
            get: { viewModel.pendingCrisisNotice != nil },
            set: { if !$0 { viewModel.pendingCrisisNotice = nil } }
        )) {
            crisisNoticeSheetView
        }
        .sheet(isPresented: Binding(
            get: { viewModel.pendingHostConsentDisclosure != nil },
            set: { if !$0 { viewModel.pendingHostConsentDisclosure = nil } }
        )) {
            hostConsentSheetView
        }
        .sheet(isPresented: Binding(
            get: { viewModel.pendingCostConfirmation != nil },
            set: { if !$0 { viewModel.pendingCostConfirmation = nil } }
        )) {
            costConfirmationSheetView
        }
        .sheet(isPresented: $viewModel.showingDeleteConfirmation) {
            deleteConfirmationSheetView
        }
    }

    private var sidebarPane: some View {
        VStack(spacing: 0) {
            List(selection: $viewModel.selectedFolderPath) {
                Section("Workspace") {
                    Label("Inbox", systemImage: "tray")
                        .tag("Inbox")
                        .accessibilityLabel("Inbox Unfiled Notes")
                    Label("Custom Instructions", systemImage: "pin")
                        .tag("Custom Instructions")
                        .accessibilityLabel("Custom Instructions Pinned Notes Folder")
                    Label("AI memories", systemImage: "doc.text.magnifyingglass")
                        .tag("AI memories")
                        .accessibilityLabel("AI Memories Markdown Overview")
                }
                Section("Projects") {
                    ForEach(viewModel.projectFolders.filter { $0.hasPrefix("Projects/") }, id: \.self) { folder in
                        Label(folder.replacingOccurrences(of: "Projects/", with: ""), systemImage: "folder")
                            .tag(folder)
                            .accessibilityLabel("Project Folder \(folder)")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.surface)
            .foregroundStyle(theme.foreground)
            .navigationTitle("Sheafmark")

            MonochromeDivider()

            VStack(spacing: 6) {
                Button("+ New Project Folder") {
                    viewModel.createNewProjectFolder()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(maxWidth: .infinity, minHeight: 28)
                .accessibilityLabel("Create New Project Folder")

                Button("Reveal Vault Folder in Finder") {
                    viewModel.revealVaultInFinder()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(maxWidth: .infinity, minHeight: 28)
                .accessibilityLabel("Reveal Vault Folder in Finder")
            }
            .padding(8)
            .background(theme.surface)
        }
        .background(theme.surface)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.subtleOutline)
                .frame(width: 1)
        }
        .navigationSplitViewColumnWidth(min: 170, ideal: 195, max: 260)
    }

    private var detailSplitPanes: some View {
        HSplitView {
            if viewModel.paneVisibility.isNotesListVisible {
                notesListPane
            }
            if viewModel.paneVisibility.isConversationVisible {
                conversationPane
            }
            if viewModel.paneVisibility.isInspectorVisible {
                inspectorPane
            }
        }
        .background(theme.surface)
        .navigationTitle(viewModel.selectedFolderPath.components(separatedBy: "/").last ?? "Sheafmark")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                paneToolbarButtons
            }
        }
    }

    private var notesListPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("", text: $viewModel.vaultSearchQuery)
                    .monochromeFieldOutline(theme)
                    .focused($isVaultSearchFocused)
                    .onExitCommand {
                        if !viewModel.vaultSearchQuery.isEmpty {
                            viewModel.vaultSearchQuery = ""
                        }
                    }
                    .accessibilityLabel("Vault Search Field")

                if !viewModel.vaultSearchQuery.isEmpty {
                    Button("Clear") {
                        viewModel.vaultSearchQuery = ""
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 24)
                    .accessibilityLabel("Clear Vault Search Query")
                }
            }
            .padding([.horizontal, .top], 10)
            .onChange(of: viewModel.focusVaultSearchTrigger) { _, _ in
                isVaultSearchFocused = true
            }

            ForEach(viewModel.searchOperatorNotices, id: \.self) { notice in
                Text(notice)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.foreground)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .monochromeCardOutline(theme)
                    .padding(.horizontal, 10)
            }

            HStack(spacing: 6) {
                Button("Deep Research Folder") {
                    viewModel.runDeepResearchOnSelectedFolder()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .accessibilityLabel("Run Deep Research Across Selected Project Folder")

                if viewModel.selectedFolderPath == "AI memories" {
                    Button("Refresh Index") {
                        viewModel.rebuildDerivedMemoryMarkdownIndex()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 28)
                    .accessibilityLabel("Refresh AI Memories Markdown Overview")

                    Button("Export CSV") {
                        viewModel.exportOptionalCatalogCSV()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 28)
                    .accessibilityLabel("Export Optional Disposable CSV Overview")
                }
            }
            .padding(.horizontal, 10)

            MonochromeDivider()
                .padding(.horizontal, 10)

            List {
                if viewModel.visibleNotesInSelectedFolder.isEmpty {
                    if !viewModel.vaultSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("No matching conversations or notes — press Esc to clear search.")
                            .foregroundStyle(theme.secondaryForeground)
                            .listRowBackground(theme.surface)
                    } else {
                        Text("No notes yet — click New Conversation\(viewModel.shortcutSuffix(for: .newConversation)) to start.")
                            .foregroundStyle(theme.secondaryForeground)
                            .listRowBackground(theme.surface)
                    }
                } else {
                    ForEach(viewModel.visibleNotesInSelectedFolder, id: \.noteID) { record in
                        let isSelected = viewModel.selectedNoteRecord?.noteID == record.noteID
                        Button(record.title) {
                            viewModel.selectNote(record)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(isSelected ? Color.white : theme.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .background(isSelected ? theme.accentBlue : theme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(isSelected ? theme.accentBlue : theme.subtleOutline, lineWidth: 1)
                        )
                        .listRowBackground(theme.surface)
                        .accessibilityLabel("Open Note \(record.title)")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.surface)
        }
        .background(theme.surface)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.subtleOutline)
                .frame(width: 1)
        }
        .frame(
            minWidth: 200,
            idealWidth: 240,
            maxWidth: viewModel.paneVisibility.visibleCount == 1 ? .infinity : 420,
            maxHeight: .infinity
        )
    }

    private var conversationPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Model", selection: Binding(
                    get: { viewModel.effectiveActiveModelID },
                    set: { viewModel.selectedConversationModelID = $0 }
                )) {
                    ForEach(viewModel.modelPreferences.orderedModelIDs, id: \.self) { modelID in
                        Text(modelID).tag(modelID)
                    }
                }
                .frame(maxWidth: 260)
                .accessibilityLabel("Select Active AI Model")

                Spacer()

                Button("Switch Folder…") {
                    viewModel.switchVaultFolder()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .accessibilityLabel("Switch Local Vault Storage Folder")

                Button("Settings") {
                    viewModel.showingSettingsSheet = true
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .accessibilityLabel("Open Sheafmark Settings")
            }

            Text("AI Workspace Notice: Responses are generated by your selected AI model and are not clinical, legal, or financial advice.")
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)
                .accessibilityLabel("AI Interaction Disclosure")

            if let banner = viewModel.statusBanner {
                Text(banner)
                    .font(.callout)
                    .foregroundStyle(theme.foreground)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .monochromeCardOutline(theme)
            }

            ScrollView {
                if viewModel.activeNoteBodyPreview.isEmpty {
                    Text("Select a note or type a message below to begin.")
                        .foregroundStyle(theme.secondaryForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                } else {
                    FormattedMarkdownDocumentView(markdown: viewModel.activeNoteBodyPreview)
                        .padding(10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .monochromeCardOutline(theme, subtle: true)

            // Pure Text Composer Only (Zero Microphone / Voice UI per Canonical v3.1; >= 28 pt WCAG 2.2 AA controls).
            HStack(spacing: 8) {
                Button("+ File / + Folder") {
                    viewModel.presentAttachmentPicker()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .accessibilityLabel("Attach Files or Add Folders")

                TextField("Type a message (use 'search:' on a new line for search operators)…", text: $viewModel.promptDraft)
                    .focused($isPromptComposerFocused)
                    .monochromeFieldOutline(theme)
                    .onChange(of: viewModel.focusPromptComposerTrigger) { _, _ in
                        isPromptComposerFocused = true
                    }
                    .onSubmit {
                        // Same guard as the Send button and Send shortcut: Return must not cancel and re-send
                        // (or double-bill) a turn that is already in flight.
                        if !viewModel.isSendingTurn {
                            viewModel.submitPromptPreview()
                        }
                    }
                    .accessibilityLabel("Message Prompt Text Field")

                Button("Review Send") {
                    viewModel.showingRedactionPreview = true
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .disabled(viewModel.isCloudPrivateFolder || viewModel.promptDraft.isEmpty || viewModel.isSendingTurn)
                .accessibilityLabel("Review Redacted Payload Before Sending")

                if viewModel.isSendingTurn {
                    Button("Stop") {
                        viewModel.cancelActiveSend()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                    .frame(minHeight: 28)
                    .accessibilityLabel("Stop Active AI Request")
                } else {
                    Button("Send") {
                        viewModel.submitPromptPreview()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                    .frame(minHeight: 28)
                    .disabled(viewModel.promptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send Message Prompt")
                }

                Toggle("Deep Research", isOn: $viewModel.isDeepResearchEnabled)
                    .toggleStyle(MonochromeToggleButtonStyle())
                    .frame(minHeight: 28)
                    .accessibilityLabel("Toggle Deep Research Mode")
            }
        }
        .padding()
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .overlay(alignment: .trailing) {
            if viewModel.paneVisibility.isInspectorVisible {
                Rectangle()
                    .fill(theme.subtleOutline)
                    .frame(width: 1)
            }
        }
        .frame(minWidth: 320, idealWidth: 460, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var inspectorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                inspectorInstructionsSection
                MonochromeDivider()
                inspectorCloudPrivateSection
                MonochromeDivider()
                inspectorCatalogueSchemeSection
                MonochromeDivider()
                inspectorReferencesSection
                if !viewModel.attachedItemDescriptions.isEmpty {
                    MonochromeDivider()
                    inspectorAttachmentsSection
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .frame(
            minWidth: 260,
            idealWidth: 300,
            maxWidth: viewModel.paneVisibility.visibleCount == 1 ? .infinity : 480,
            maxHeight: .infinity
        )
    }

    private var inspectorInstructionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Instructions Scope")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.foreground)

            Picker("Instructions Scope", selection: $viewModel.inspectorScope) {
                ForEach(InspectorInstructionScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Instructions Scope")

            TextEditor(text: $viewModel.scopedInstructionText)
                .font(.body)
                .foregroundStyle(theme.foreground)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 84, maxHeight: 140)
                .padding(6)
                .monochromeCardOutline(theme)
                .accessibilityLabel("Natural Language Custom Instructions")

            HStack(spacing: 8) {
                Text(viewModel.scopedInstructionSavedOnDisk
                    ? "Saved: \(viewModel.scopedInstructionRelativePath)"
                    : "Target: \(viewModel.scopedInstructionRelativePath)")
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryForeground)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Save Instructions") {
                    viewModel.saveScopedInstructionToVault()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .accessibilityLabel("Save Scoped Instructions to Vault")
            }
        }
    }

    private var inspectorCloudPrivateSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Cloud-Private Folder", isOn: Binding(
                get: { viewModel.isCloudPrivateFolder },
                set: { viewModel.setCloudPrivateFolder($0) }
            ))
            .disabled(viewModel.inheritedCloudPrivateFromParent)
            .accessibilityLabel("Seal Folder as Cloud-Private")
            Text(viewModel.inheritedCloudPrivateFromParent
                ? "Inherited from a parent folder's _project.md — remains strictly on this Mac and never enters EgressGate."
                : "Cloud-Private folders are saved in _project.md, remain strictly on this Mac, and never enter EgressGate.")
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inspectorCatalogueSchemeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Catalogue Scheme")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.foreground)
            Picker("Catalogue Scheme", selection: $viewModel.activeClassificationScheme) {
                Text("LCC (Default)").tag(ClassificationScheme.lcc)
                Text("1876 Decimal").tag(ClassificationScheme.decimal1876PD)
                Text("ANZSRC 2020").tag(ClassificationScheme.anzsrc2020CCBY4)
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Catalogue Scheme")
            Text("Sentence-First 4-Tier Memory Hierarchy: Sentence in Encapsulated Paragraph -> Surrounding Paragraphs -> Entire Note -> Entire Dataset (\(viewModel.sentenceMemoryCount) sentence memories • \(viewModel.lastMemoryAnalysisOriginLabel)).")
                .font(.caption2)
                .foregroundStyle(theme.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inspectorReferencesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("References (+ URL)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.foreground)
            TextField("https://…", text: $viewModel.referenceURLInput)
                .monochromeFieldOutline(theme)
                .accessibilityLabel("Reference URL Input")
            Button("+ Add Reference URL") {
                viewModel.addReferenceURLRow()
            }
            .buttonStyle(MonochromeOutlinedButtonStyle())
            .frame(maxWidth: .infinity, minHeight: 28)
            Text(viewModel.isWebGroundingEnabledViaURL ? "Web Search: ON (Provider Tool)" : "Web Search: OFF (Vault Only)")
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)
            ForEach(viewModel.activeReferenceURLs, id: \.self) { url in
                HStack(spacing: 6) {
                    Text(url)
                        .font(.caption2)
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Remove") {
                        viewModel.removeReferenceURL(url)
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 24)
                }
                .padding(6)
                .monochromeCardOutline(theme, subtle: true)
            }
        }
    }

    private var inspectorAttachmentsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Attachments (In-Place)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.foreground)
            ForEach(viewModel.attachedItemDescriptions, id: \.self) { item in
                Text(item)
                    .font(.caption2)
                    .foregroundStyle(theme.foreground)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .monochromeCardOutline(theme, subtle: true)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var paneToolbarButtons: some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(
                get: { viewModel.paneVisibility.isNotesListVisible },
                set: { viewModel.setWorkspacePaneVisible($0, for: .notesList) }
            )) {
                Label("Notes & Search", systemImage: "list.bullet.rectangle")
            }
            .toggleStyle(MonochromeToggleButtonStyle())
            .disabled(viewModel.paneVisibility.isNotesListVisible && !viewModel.paneVisibility.canFold(.notesList))
            .help((viewModel.paneVisibility.isNotesListVisible ? "Fold Notes & Search Pane" : "Expand Notes & Search Pane") + viewModel.shortcutSuffix(for: .toggleNotesAndSearchPane))
            .accessibilityLabel(viewModel.paneVisibility.isNotesListVisible ? "Fold Notes & Search Pane" : "Expand Notes & Search Pane")

            Toggle(isOn: Binding(
                get: { viewModel.paneVisibility.isConversationVisible },
                set: { viewModel.setWorkspacePaneVisible($0, for: .conversation) }
            )) {
                Label("Conversation", systemImage: "text.bubble")
            }
            .toggleStyle(MonochromeToggleButtonStyle())
            .disabled(viewModel.paneVisibility.isConversationVisible && !viewModel.paneVisibility.canFold(.conversation))
            .help((viewModel.paneVisibility.isConversationVisible ? "Fold Conversation Pane" : "Expand Conversation Pane") + viewModel.shortcutSuffix(for: .toggleConversationPane))
            .accessibilityLabel(viewModel.paneVisibility.isConversationVisible ? "Fold Conversation Pane" : "Expand Conversation Pane")

            Toggle(isOn: Binding(
                get: { viewModel.paneVisibility.isInspectorVisible },
                set: { viewModel.setWorkspacePaneVisible($0, for: .inspector) }
            )) {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .toggleStyle(MonochromeToggleButtonStyle())
            .disabled(viewModel.paneVisibility.isInspectorVisible && !viewModel.paneVisibility.canFold(.inspector))
            .help((viewModel.paneVisibility.isInspectorVisible ? "Fold Inspector Pane" : "Expand Inspector Pane") + viewModel.shortcutSuffix(for: .toggleInspectorPane))
            .accessibilityLabel(viewModel.paneVisibility.isInspectorVisible ? "Fold Inspector Pane" : "Expand Inspector Pane")
        }
        .labelStyle(.iconOnly)
        .padding(.horizontal, 2)
    }

    private func documentationSheetView(for sheet: ActiveDocumentationSheet) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(sheet.windowTitle)
                    .font(.headline)
                    .foregroundStyle(theme.foreground)
                Spacer()
                Button("Close") {
                    viewModel.activeDocSheet = nil
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minWidth: 44, minHeight: 28)
                .accessibilityLabel("Close Documentation Sheet")
            }
            MonochromeDivider()
            ScrollView {
                FormattedMarkdownDocumentView(
                    markdown: Self.loadBundledSheetMarkdown(for: sheet, shortcutPreferences: viewModel.shortcutPreferences),
                    suppressLeadingTitleMatching: sheet.windowTitle
                )
                .padding(10)
            }
            .monochromeCardOutline(theme, subtle: true)
        }
        .padding(20)
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .tint(.blue)
        .frame(minWidth: 640, minHeight: 460)
        .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
    }

    private var redactionPreviewSheetView: some View {
        let preview = viewModel.liveRedactionPreview
        return VStack(alignment: .leading, spacing: 12) {
            Text("Review What Will Be Sent")
                .font(.headline)
            Text(preview.limitationNotice)
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)
            ScrollView {
                Text(preview.redactedText.isEmpty ? "(Empty prompt)" : preview.redactedText)
                    .foregroundStyle(theme.foreground)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .monochromeCardOutline(theme)
                    .textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("Close Preview") {
                    viewModel.showingRedactionPreview = false
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minWidth: 64, minHeight: 28)

                Button(viewModel.isDeepResearchEnabled ? "Run Deep Research" : "Approve & Send") {
                    viewModel.showingRedactionPreview = false
                    if viewModel.isDeepResearchEnabled {
                        viewModel.runDeepResearchOnSelectedFolder()
                    } else {
                        viewModel.submitPromptPreview()
                    }
                }
                .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                .frame(minWidth: 110, minHeight: 28)
                .disabled(viewModel.promptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.isDeepResearchEnabled)
            }
        }
        .padding(20)
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .tint(.blue)
        .frame(minWidth: 540, minHeight: 340)
        .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
    }

    @ViewBuilder
    private var crisisNoticeSheetView: some View {
        if let notice = viewModel.pendingCrisisNotice {
            VStack(alignment: .leading, spacing: 12) {
                Text(notice.headline)
                    .font(.title3.weight(.bold))
                Text(notice.emergencyLine)
                    .font(.headline)
                Text(notice.crisisLifeline)
                    .font(.headline)
                Text(notice.limitationNote)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryForeground)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        viewModel.pendingCrisisNotice = nil
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minWidth: 64, minHeight: 28)
                    Button("Continue Sending") {
                        viewModel.approvePendingCrisisAndContinue()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                    .frame(minWidth: 120, minHeight: 28)
                }
            }
            .padding(20)
            .background(theme.surface)
            .foregroundStyle(theme.foreground)
            .tint(.blue)
            .frame(width: 480)
            .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
        }
    }

    @ViewBuilder
    private var hostConsentSheetView: some View {
        if let disclosure = viewModel.pendingHostConsentDisclosure {
            VStack(alignment: .leading, spacing: 12) {
                Text("Authorise External AI Host (\(disclosure.destinationHost))?")
                    .font(.headline)
                Text("Sheafmark will transmit only the following redacted payload categories directly from your Mac to \(disclosure.destinationHost):")
                    .font(.subheadline)
                ForEach(disclosure.payloadCategories, id: \.self) { category in
                    Text("• \(category)")
                        .font(.body)
                }
                if let freeWarning = disclosure.freeTierTrainingWarning {
                    Text(freeWarning)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .monochromeCardOutline(theme)
                }
                Text(disclosure.professionalPrivilegeWarning)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryForeground)
                Text(disclosure.revocationNotice)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryForeground)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        viewModel.pendingHostConsentDisclosure = nil
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minWidth: 64, minHeight: 28)
                    Button("Grant Consent & Continue") {
                        viewModel.approvePendingHostConsentAndContinue()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                    .frame(minWidth: 150, minHeight: 28)
                }
            }
            .padding(20)
            .background(theme.surface)
            .foregroundStyle(theme.foreground)
            .tint(.blue)
            .frame(width: 540)
            .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
        }
    }

    @ViewBuilder
    private var costConfirmationSheetView: some View {
        if let eval = viewModel.pendingCostConfirmation {
            VStack(alignment: .leading, spacing: 12) {
                Text("Confirm Paid Model Estimate (\(eval.modelID))")
                    .font(.headline)
                Text(String(format: "Estimated cost: USD %.4f (approx. AUD %.4f) • Monthly ceiling: AUD %.0f", eval.estimatedCostUSD, eval.estimatedCostAUD ?? (eval.estimatedCostUSD * 1.55), viewModel.monthlyAUDCeiling))
                    .font(.body)
                if eval.overrodeMistakenUserFreeToggle {
                    Text("Notice: This model is priced as Paid in the \(eval.catalogDateISO) catalog, overriding a Free Tier toggle for billing safety.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .monochromeCardOutline(theme)
                }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        viewModel.pendingCostConfirmation = nil
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minWidth: 64, minHeight: 28)
                    Button("Approve Cost & Send") {
                        viewModel.approvePendingCostAndContinue()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                    .frame(minWidth: 140, minHeight: 28)
                }
            }
            .padding(20)
            .background(theme.surface)
            .foregroundStyle(theme.foreground)
            .tint(.blue)
            .frame(width: 480)
            .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
        }
    }

    private var deleteConfirmationSheetView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete Note From Local Vault & Index?")
                .font(.headline)
            Text("This moves the selected Markdown file to your Mac's Trash, deletes its container SQLite FTS5 rows, and refreshes your AI memories overview.")
                .font(.body)
            if !viewModel.citingResearchReportsForPendingDelete.isEmpty {
                Text("Citing _research/ syntheses referencing this note:")
                    .font(.subheadline)
                ForEach(viewModel.citingResearchReportsForPendingDelete, id: \.self) { reportPath in
                    Text("• \(reportPath)").font(.caption)
                }
            }
            Text("Important: Local deletion cannot erase text previously transmitted to an external AI provider, cloud-drive version history, or Time Machine backups.")
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)
            HStack {
                Spacer()
                Button("Cancel") {
                    viewModel.showingDeleteConfirmation = false
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minWidth: 64, minHeight: 28)
                Button("Move Note to Trash") {
                    viewModel.confirmLocalTrashDeletion()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                .frame(minWidth: 120, minHeight: 28)
            }
        }
        .padding(20)
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .tint(.blue)
        .frame(width: 500)
        .preferredColorScheme(viewModel.preferredSwiftUIColorScheme)
    }

    private static func loadBundledSheetMarkdown(
        for sheet: ActiveDocumentationSheet,
        shortcutPreferences: AppShortcutPreferences
    ) -> String {
        switch sheet {
        case .featuresAndUsageGuide:
            return loadResourceMarkdown(named: "HelpHowToUse")
        case .legalAndLicenses:
            return loadResourceMarkdown(named: "LegalAndLicenses")
        case .privacyAndSecurity:
            return loadResourceMarkdown(named: "PrivacyPolicy") + "\n\n---\n\n" + Self.securityPolicySummaryMarkdown
        case .reportConcern:
            return Self.reportConcernMarkdown
        case .shortcutKeys:
            return shortcutPreferences.alphabeticalGuideMarkdown()
        case .thirdPartyNoticesAndConsent:
            return loadResourceMarkdown(named: "ThirdPartyNotices") + "\n\n---\n\n" + Self.externalHostConsentSummaryMarkdown
        }
    }

    private static func loadResourceMarkdown(named resourceName: String) -> String {
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Document unavailable."
        }
        return text
    }

    static let securityPolicySummaryMarkdown = """
    # Security Policy & Coordinated Disclosure

    - **App Sandbox & Least Privilege:** Sheafmark runs inside the macOS App Sandbox with zero microphone, camera, contacts, calendar, or location permissions and zero bundled external credentials.
    - **Private Vulnerability Reporting (EU CRA Art. 14):** Do not post security exploits publicly. Report vulnerabilities privately via GitHub Private Vulnerability Reporting (`Security > Advisories > Report a vulnerability`) per `SECURITY.md` (`24`-hour critical acknowledgement / `72`-hour standard acknowledgement).
    """

    static let externalHostConsentSummaryMarkdown = """
    # Third-Party AI Data Consent (Apple Guideline 5.1.2(i))

    - **Explicit Per-Host Opt-In:** Nothing leaves your Mac unless you choose an external AI endpoint and explicitly grant per-host consent after reviewing the payload categories and free-tier training notice.
    - **Revoke Anytime & Local-Only Override:** Withdraw consent for any external host at any time in **Settings > Vault & Privacy**, or enable **Cloud-Private Folder** in the Inspector to permanently block outbound transmission for that folder and its subfolders.
    """

    static let reportConcernMarkdown = """
    # Report a Concern

    - **Safety, AI Output, or Accessibility Issues:** Open an issue or advisory via the project's official repository support channel listed on the App Store product page.
    - **Security Vulnerabilities:** Do not post security exploits publicly. Submit a private report via GitHub Private Vulnerability Reporting (`Security > Advisories > Report a vulnerability`) per `SECURITY.md` (24-hour critical acknowledgement / 72-hour standard acknowledgement).
    """
}

struct FormattedMarkdownDocumentView: View {
    let markdown: String
    var suppressLeadingTitleMatching: String? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var theme: SheafmarkMonochromeTheme {
        SheafmarkMonochromeTheme(colorScheme: colorScheme)
    }

    private var visibleBlocks: [FormattedMarkdownBlock] {
        var blocks = MarkdownDocumentParser.parseBlocks(markdown)
        if let matchTitle = suppressLeadingTitleMatching,
           case .heading(_, 1, let headingText) = blocks.first,
           headingText.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(
               matchTitle.trimmingCharacters(in: .whitespacesAndNewlines)
           ) == .orderedSame {
            blocks.removeFirst()
        }
        return blocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(visibleBlocks) { block in
                switch block {
                case .heading(_, let level, let text):
                    Text(MarkdownDocumentParser.renderInlineAttributedString(text))
                        .font(fontForHeading(level: level))
                        .foregroundStyle(theme.foreground)
                        .padding(.top, level == 1 ? 2 : 8)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)

                case .paragraph(_, let text):
                    Text(MarkdownDocumentParser.renderInlineAttributedString(text))
                        .font(.body)
                        .foregroundStyle(theme.foreground)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                case .unorderedListItem(_, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.secondaryForeground)
                        Text(MarkdownDocumentParser.renderInlineAttributedString(text))
                            .font(.body)
                            .foregroundStyle(theme.foreground)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 8)

                case .orderedListItem(_, let number, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(number).")
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(theme.secondaryForeground)
                            .frame(minWidth: 20, alignment: .trailing)
                        Text(MarkdownDocumentParser.renderInlineAttributedString(text))
                            .font(.body)
                            .foregroundStyle(theme.foreground)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 4)

                case .divider:
                    MonochromeDivider()
                        .padding(.vertical, 6)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func fontForHeading(level: Int) -> Font {
        switch level {
        case 1:
            return .title2.weight(.bold)
        case 2:
            return .title3.weight(.semibold)
        default:
            return .headline
        }
    }
}

struct SheafmarkSettingsSheetView: View {
    @Bindable var viewModel: WorkspaceViewModel
    @Environment(\.colorScheme) private var environmentColorScheme

    private var effectiveIsDarkMode: Bool {
        viewModel.appearanceMode.effectiveIsDarkMode(systemIsDark: environmentColorScheme == .dark)
    }

    private var theme: SheafmarkMonochromeTheme {
        SheafmarkMonochromeTheme(colorScheme: effectiveIsDarkMode ? .dark : .light)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Sheafmark Settings")
                    .font(.headline)
                    .foregroundStyle(theme.foreground)
                Spacer()
                Button("Done") {
                    viewModel.showingSettingsSheet = false
                }
                .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                .frame(minWidth: 56, minHeight: 28)
                .accessibilityLabel("Close Settings")
            }

            TabView {
                appearanceSettingsTab
                    .tabItem { Text("Appearance") }
                aiModelsSettingsTab
                    .tabItem { Text("AI Models") }
                apiKeysSettingsTab
                    .tabItem { Text("API Keys (+)") }
                ShortcutKeysSettingsTabView(viewModel: viewModel, theme: theme)
                    .tabItem { Text("Shortcut Keys") }
                vaultPrivacySettingsTab
                    .tabItem { Text("Vault & Privacy") }
            }
        }
        .padding(20)
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .tint(.blue)
        .frame(minWidth: 640, minHeight: 480)
    }

    private var appearanceSettingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Switch Light/Dark modes")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.foreground)

                    HStack(spacing: 8) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            let isSelected = (viewModel.appearanceMode == mode)
                            Button(mode.menuLabel(isActive: isSelected)) {
                                viewModel.setAppearanceMode(mode)
                            }
                            .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: isSelected ? 1.5 : 1.0, prominentWeight: isSelected))
                            .frame(minHeight: 28)
                            .accessibilityLabel("Select \(mode.menuLabel)")
                        }
                    }

                    Toggle("Dark Mode", isOn: Binding(
                        get: { effectiveIsDarkMode },
                        set: { viewModel.setDarkModeEnabled($0) }
                    ))
                    .accessibilityLabel("Toggle Dark Mode")

                    Toggle("Auto mode (Match macOS System Appearance)", isOn: Binding(
                        get: { viewModel.appearanceMode == .system },
                        set: { viewModel.setMatchSystemAppearance($0) }
                    ))
                    .accessibilityLabel("Auto mode Match macOS System Appearance")

                    MonochromeDivider()

                    LabeledContent(
                        "Active Colour Scheme",
                        value: effectiveIsDarkMode
                            ? "Dark Mode (Black / White + Blue)"
                            : "Light Mode (White / Black + Blue)"
                    )
                    .foregroundStyle(theme.foreground)

                    Text(
                        viewModel.appearanceMode == .system
                            ? "Currently matching macOS System Settings automatically. Flip Dark Mode on or off anytime to switch directly between pure Black/White Dark and Light modes (with blue interactive accents)."
                            : "Using high-contrast \(effectiveIsDarkMode ? "Black & White Dark Mode" : "White & Black Light Mode") with crisp outlines and blue interactive accents across all panes, editors, and sheets."
                    )
                    .font(.caption)
                    .foregroundStyle(theme.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .monochromeCardOutline(theme)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Monochrome Surface & Outline Preview")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                    Text("Pure Black/White surfaces and crisp high-contrast outlines keep text, inputs, and buttons readable in both Light and Dark modes while keeping active interactive highlights blue.")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("Outlined Control")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.foreground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .monochromeCardOutline(theme)
                        Text("Active Blue Accent")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(theme.accentBlue)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .monochromeCardOutline(theme)
            }
            .padding(12)
        }
        .background(theme.surface)
    }

    private var aiModelsSettingsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Customize Model Dropdown Order (Top to Bottom)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.foreground)
            List {
                ForEach(viewModel.modelPreferences.orderedModelIDs, id: \.self) { modelID in
                    HStack {
                        Text(modelID)
                            .foregroundStyle(theme.foreground)
                        Spacer()
                        Button("Move Up") {
                            viewModel.moveModelUp(modelID)
                        }
                        .buttonStyle(MonochromeOutlinedButtonStyle())
                        .frame(minHeight: 24)
                        Button("Move Down") {
                            viewModel.moveModelDown(modelID)
                        }
                        .buttonStyle(MonochromeOutlinedButtonStyle())
                        .frame(minHeight: 24)
                    }
                    .padding(.vertical, 2)
                    .listRowBackground(theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.surface)
            .monochromeCardOutline(theme, subtle: true)
        }
        .padding()
        .background(theme.surface)
    }

    private var apiKeysSettingsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(APIKeyProfileRegistryActor.deviceOnlyKeychainDisclosure)
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)

            VStack(alignment: .leading, spacing: 8) {
                TextField("Nickname", text: $viewModel.newKeyNickname)
                    .monochromeFieldOutline(theme)
                Picker("Provider", selection: $viewModel.newKeyProvider) {
                    ForEach(ProviderPickerOption.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                if viewModel.newKeyProvider == .customHTTPS {
                    TextField("https://custom-host.example/v1", text: $viewModel.newKeyCustomHostURL)
                        .monochromeFieldOutline(theme)
                    Toggle("Confirm Custom Host Jurisdiction & Privacy Terms", isOn: $viewModel.newKeyCustomJurisdictionConfirmed)
                }
                SecureField("API Key (stored strictly in Keychain)", text: $viewModel.newKeySecretInput)
                    .monochromeFieldOutline(theme)
                Toggle("Free Tier (default OFF = Paid for cost safety)", isOn: $viewModel.newKeyDeclaredFreeTier)
                Button("+ Add API Key Row") {
                    viewModel.addPlusAPIKeyFromSettings()
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
            }
            .padding(10)
            .monochromeCardOutline(theme)

            List {
                ForEach(viewModel.apiKeyProfiles) { row in
                    HStack {
                        Text("\(row.nickname) (\(row.maskedKeySuffix))")
                            .foregroundStyle(theme.foreground)
                        Spacer()
                        Text(row.userDeclaredFreeTier ? "Free" : "Paid")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryForeground)
                        Button("Remove") {
                            viewModel.deleteAPIKeyProfile(row.id)
                        }
                        .buttonStyle(MonochromeOutlinedButtonStyle())
                        .frame(minHeight: 24)
                    }
                    .listRowBackground(theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.surface)
            .monochromeCardOutline(theme, subtle: true)
        }
        .padding()
        .background(theme.surface)
    }

    private var vaultPrivacySettingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    LabeledContent("Active Vault Folder", value: viewModel.vaultRootURL.lastPathComponent)
                    Button("Switch Vault Folder…") {
                        viewModel.switchVaultFolder()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 28)

                    MonochromeDivider()

                    Stepper(
                        "Monthly Paid Spending Ceiling: AUD \(Int(viewModel.monthlyAUDCeiling))",
                        value: $viewModel.monthlyAUDCeiling,
                        in: 5...500,
                        step: 5
                    )
                    .onChange(of: viewModel.monthlyAUDCeiling) { _, _ in
                        viewModel.applyMonthlyAUDCeilingChange()
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .monochromeCardOutline(theme)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Outbound Host Permissions (Guideline 5.1.2(i))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                    if viewModel.consentedHostsList.isEmpty {
                        Text("No external AI hosts authorised yet (100% local).")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryForeground)
                    } else {
                        ForEach(viewModel.consentedHostsList, id: \.self) { host in
                            HStack {
                                Text(host)
                                    .foregroundStyle(theme.foreground)
                                Spacer()
                                Button("Withdraw Consent") {
                                    viewModel.revokeHostConsent(host)
                                }
                                .buttonStyle(MonochromeOutlinedButtonStyle())
                                .frame(minHeight: 24)
                            }
                            .padding(6)
                            .monochromeCardOutline(theme, subtle: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .monochromeCardOutline(theme)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Privacy & Diagnostics")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                    Button("Wipe Transient Diagnostics Buffer") {
                        viewModel.wipeTransientDiagnostics()
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 28)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .monochromeCardOutline(theme)
            }
            .padding(12)
        }
        .background(theme.surface)
    }
}
