import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SheafmarkCore

enum ActiveDocumentationSheet: String, Identifiable {
    case howToUse
    case privacyPolicy
    case thirdPartyNotices
    case reportConcern

    var id: String { rawValue }

    var windowTitle: String {
        switch self {
        case .howToUse:
            return "Help > How to Use Sheafmark"
        case .privacyPolicy:
            return "Help > Privacy Policy"
        case .thirdPartyNotices:
            return "About & Third-Party Notices (CC BY 4.0 Attribution)"
        case .reportConcern:
            return "Help > Report a Concern"
        }
    }
}

enum InspectorInstructionScope: String, CaseIterable, Identifiable {
    case pinned = "Pinned"
    case project = "Project"
    case chat = "Chat"

    var id: String { rawValue }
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

@main
struct SheafmarkApp: App {
    @State private var workspaceState = WorkspaceViewModel()

    var body: some Scene {
        // Strict Single-Window macOS Architecture (File > New Window intentionally omitted per Canonical v3.1).
        Window("Sheafmark", id: "main") {
            SheafmarkMainWindowView(viewModel: workspaceState)
                .frame(minWidth: 960, minHeight: 640)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Conversation") {
                    workspaceState.startNewConversation()
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Attach Files or Add Folders…") {
                    workspaceState.presentAttachmentPicker()
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button("Import External AI History…") {
                    workspaceState.presentHistoryImportPicker()
                }

                Divider()

                Button("Delete Note…") {
                    workspaceState.prepareDeleteSelectedNote()
                }
                .disabled(workspaceState.selectedNoteRecord == nil)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    workspaceState.showingSettingsSheet = true
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(replacing: .help) {
                Button("How to Use Sheafmark") {
                    workspaceState.activeDocSheet = .howToUse
                }
                Divider()
                Button("Privacy Policy") {
                    workspaceState.activeDocSheet = .privacyPolicy
                }
                Button("Third-Party & CC BY 4.0 Notices") {
                    workspaceState.activeDocSheet = .thirdPartyNotices
                }
                Button("Report a Concern") {
                    workspaceState.activeDocSheet = .reportConcern
                }
            }
        }
    }
}

@MainActor
@Observable
final class WorkspaceViewModel {
    // Vault & Container Roots
    var vaultRootURL: URL
    private let containerRootURL: URL

    // Core Actors (Milestones M1–M5A)
    private var vaultActor: VaultActor
    private var vaultIndexActor: VaultIndexActor?
    private var deepResearchActor: DeepResearchActor?
    private let egressGate: EgressGate
    private let catalogClassifier = CatalogClassifierActor()
    private let archiveImporter = ArchiveImporterActor()
    private let attachmentCoordinator = AttachmentBookmarkCoordinator()
    private let apiKeyRegistry = APIKeyProfileRegistryActor()
    private let diagnosticsLogger = RedactedDiagnosticsLoggerActor(emitToUnifiedOSLog: false)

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

    // Search, Composer & Inspector Controls
    var vaultSearchQuery: String = ""
    var promptDraft: String = ""
    var referenceURLInput: String = ""
    var activeReferenceURLs: [String] = []
    var attachedItemDescriptions: [String] = []
    var inspectorScope: InspectorInstructionScope = .project
    var scopedInstructionText: String = "Write in concise Australian English with short paragraphs and active verbs."
    var isWebGroundingEnabledViaURL: Bool = false
    var isCloudPrivateFolder: Bool = false
    var isDeepResearchEnabled: Bool = false
    var activeClassificationScheme: ClassificationScheme = .lcc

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

    // Sheets & Status Banners
    var activeDocSheet: ActiveDocumentationSheet?
    var showingSettingsSheet: Bool = false
    var showingDeleteConfirmation: Bool = false
    var showingRedactionPreview: Bool = false
    var citingResearchReportsForPendingDelete: [String] = []
    var statusBanner: String?

    init() {
        let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let defaultVault = docsDir.appendingPathComponent("SheafmarkVault", isDirectory: true)
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let containerDir = appSupport.appendingPathComponent("au.com.sheafmark.macos", isDirectory: true)

        self.vaultRootURL = defaultVault
        self.containerRootURL = containerDir
        self.vaultActor = VaultActor(vaultRootURL: defaultVault)
        self.egressGate = EgressGate(
            priceTable: Array(ModelPriceCatalog.baseline2026Dec09.rowsByModelID.values),
            explicitFreeModelAllowlist: ModelPriceCatalog.baseline2026Dec09.verifiedZeroCostModelIDs,
            monthlyCeilingAUD: 20.0
        )

        let dbURL = containerDir.appendingPathComponent("Index/default-vault.sqlite")
        let ckptURL = containerDir.appendingPathComponent("ResearchCheckpoints", isDirectory: true)
        self.vaultIndexActor = try? VaultIndexActor(vaultRootURL: defaultVault, databaseURL: dbURL)
        self.deepResearchActor = try? DeepResearchActor(vaultRootURL: defaultVault, checkpointDirectoryURL: ckptURL)
    }

    var effectiveActiveModelID: String {
        modelPreferences.resolveActiveModelID(
            conversationModelOverride: selectedConversationModelID,
            projectFolderPath: selectedFolderPath
        )
    }

    var visibleNotesInSelectedFolder: [IndexedNoteRecord] {
        let query = vaultSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return indexedNotes.filter { note in
            let matchesFolder = selectedFolderPath == "AI memories"
                || note.folderPath == selectedFolderPath
                || note.relativePath.hasPrefix(selectedFolderPath + "/")
            guard matchesFolder else { return false }
            if query.isEmpty { return true }
            return note.title.localizedCaseInsensitiveContains(query)
                || note.relativePath.localizedCaseInsensitiveContains(query)
        }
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

    func scanVaultOnLifecycleEvent(reason: String) {
        let index = vaultIndexActor
        let logger = diagnosticsLogger
        Task {
            guard let index else { return }
            do {
                let report = try await index.scanVault()
                let notes = try await index.allIndexedNotes()
                self.indexedNotes = notes
                _ = await logger.recordEvent(
                    subsystem: .sqliteIndex,
                    severity: .info,
                    eventCode: "vault_scan_\(reason)",
                    numericMetrics: [
                        "updated": report.indexedOrUpdatedCount,
                        "skipped_stubs": report.skippedCloudOnlyStubCount
                    ]
                )
            } catch {
                self.statusBanner = "Vault scan skipped until a local folder is selected."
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

        vaultRootURL = chosenURL
        vaultActor = VaultActor(vaultRootURL: chosenURL)
        let dbURL = containerRootURL.appendingPathComponent("Index/\(UUID().uuidString).sqlite")
        let ckptURL = containerRootURL.appendingPathComponent("ResearchCheckpoints", isDirectory: true)
        vaultIndexActor = try? VaultIndexActor(vaultRootURL: chosenURL, databaseURL: dbURL)
        deepResearchActor = try? DeepResearchActor(vaultRootURL: chosenURL, checkpointDirectoryURL: ckptURL)
        statusBanner = "Switched Vault folder to '\(chosenURL.lastPathComponent)'."
        scanVaultOnLifecycleEvent(reason: "switch_vault")
    }

    func revealVaultInFinder() {
        try? FileManager.default.createDirectory(at: vaultRootURL, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([vaultRootURL])
    }

    func startNewConversation() {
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

    func rebuildDerivedCatalogCSV() {
        guard let index = vaultIndexActor else { return }
        let vault = vaultActor
        let scheme = activeClassificationScheme
        let classifier = catalogClassifier
        Task {
            do {
                let result = try await classifier.rebuildAndExportCatalogCSV(
                    vault: vault,
                    index: index,
                    scheme: scheme
                )
                self.statusBanner = "Rebuilt AI memories/ai_memories_catalog.csv (\(result.rows.count) notes, scheme: \(scheme.rawValue))."
            } catch {
                self.statusBanner = "Catalogue rebuild deferred until notes exist in the Vault."
            }
        }
    }

    // MARK: - Composer, References, Attachments, Import, Deep Research & Delete Note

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

    func submitPromptPreview() {
        if let denied = WorkspaceGuards.evaluateForgetPrompt(promptDraft, vaultDisplayPath: "~/Documents/SheafmarkVault") {
            statusBanner = "\(denied.deniedHeader) \(denied.instructionsBody)"
            return
        }
        if isDeepResearchEnabled {
            showingRedactionPreview = true
            return
        }
        let vault = vaultActor
        let relPath = selectedNoteRecord?.relativePath ?? "Inbox/active_conversation.md"
        let prompt = promptDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }

        Task {
            do {
                let pending = try await vault.beginTurnWrite(
                    relativePath: relPath,
                    existingExpectedRevision: nil,
                    userPrompt: prompt
                )
                self.activeNoteBodyPreview = pending.body
                self.promptDraft = ""
                self.statusBanner = "Saved turn atomically (model: \(self.effectiveActiveModelID))."
                self.scanVaultOnLifecycleEvent(reason: "turn_saved")
            } catch {
                self.statusBanner = "Unable to persist turn atomically to Vault."
            }
        }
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
                if let ref = try? await coordinator.referenceInPlace(url: url),
                   case .referencedInPlace(_, let name, let isDir) = ref {
                    added.append(isDir ? "[Folder] \(name) (In-Place)" : "[File] \(name) (In-Place)")
                }
            }
            self.attachedItemDescriptions.append(contentsOf: added)
            self.statusBanner = "Referenced \(added.count) item(s) in place via security-scoped bookmarks."
        }
    }

    func presentHistoryImportPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip, .json, .html]
        panel.prompt = "Import History"
        guard panel.runModal() == .OK, let selectedURL = panel.url else { return }

        let importer = archiveImporter
        let vault = vaultActor
        let index = vaultIndexActor
        Task {
            do {
                let report = try await importer.importArchiveOrFile(
                    at: selectedURL,
                    vault: vault,
                    index: index
                )
                self.statusBanner = "Imported \(report.createdNotePaths.count) new, \(report.updatedUneditedNotePaths.count) updated, \(report.preservedUserEditedSidecarPaths.count) preserved sidecar note(s) (skipped \(report.skippedMalformedRecordCount) malformed)."
                self.scanVaultOnLifecycleEvent(reason: "import_history")
            } catch {
                self.statusBanner = "Import blocked for safety: \(error)"
            }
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
            _ = try? await vault.moveNoteToTrash(relativePath: selected.relativePath)
            try? await index?.deleteNote(noteID: selected.noteID)
            self.selectedNoteRecord = nil
            self.activeNoteBodyPreview = ""
            self.citingResearchReportsForPendingDelete = []
            self.showingDeleteConfirmation = false
            self.statusBanner = "Moved '\(selected.title)' to macOS Trash and purged local SQLite index rows."
            self.scanVaultOnLifecycleEvent(reason: "delete_note")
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
        }
    }

    func revokeHostConsent(_ host: String) {
        let gate = egressGate
        Task {
            await gate.withdrawConsent(forHost: host)
            self.consentedHostsList.removeAll { $0 == host }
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

struct SheafmarkMainWindowView: View {
    @Bindable var viewModel: WorkspaceViewModel

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: $viewModel.selectedFolderPath) {
                    Section("Workspace") {
                        Label("Inbox", systemImage: "tray")
                            .tag("Inbox")
                            .accessibilityLabel("Inbox Unfiled Notes")
                        Label("Custom Instructions", systemImage: "pin")
                            .tag("Custom Instructions")
                            .accessibilityLabel("Custom Instructions Pinned Notes Folder")
                        Label("AI memories (CSV)", systemImage: "tablecells")
                            .tag("AI memories")
                            .accessibilityLabel("AI Memories Derived CSV Catalogue")
                    }
                    Section("Projects") {
                        ForEach(viewModel.projectFolders.filter { $0.hasPrefix("Projects/") }, id: \.self) { folder in
                            Label(folder.replacingOccurrences(of: "Projects/", with: ""), systemImage: "folder")
                                .tag(folder)
                                .accessibilityLabel("Project Folder \(folder)")
                        }
                    }
                }
                .navigationTitle("Sheafmark")

                Divider()

                VStack(spacing: 6) {
                    Button("+ New Project Folder") {
                        viewModel.createNewProjectFolder()
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .accessibilityLabel("Create New Project Folder")

                    Button("Reveal Vault Folder in Finder") {
                        viewModel.revealVaultInFinder()
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .accessibilityLabel("Reveal Vault Folder in Finder")
                }
                .padding(8)
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Vault Search (e.g. \"primary sources\" AND intitle:essay)", text: $viewModel.vaultSearchQuery)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Vault Search Field")
                    .padding([.horizontal, .top], 10)

                ForEach(viewModel.searchOperatorNotices, id: \.self) { notice in
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                }

                HStack(spacing: 6) {
                    Button("Deep Research Folder") {
                        viewModel.runDeepResearchOnSelectedFolder()
                    }
                    .frame(minHeight: 28)
                    .accessibilityLabel("Run Deep Research Across Selected Project Folder")

                    if viewModel.selectedFolderPath == "AI memories" {
                        Button("Rebuild CSV") {
                            viewModel.rebuildDerivedCatalogCSV()
                        }
                        .frame(minHeight: 28)
                        .accessibilityLabel("Rebuild Derived AI Memories CSV Catalogue")
                    }
                }
                .padding(.horizontal, 10)

                List {
                    if viewModel.visibleNotesInSelectedFolder.isEmpty {
                        Text("No notes yet — press ⌘N to start a conversation.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.visibleNotesInSelectedFolder, id: \.noteID) { record in
                            Button(record.title) {
                                viewModel.selectNote(record)
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .accessibilityLabel("Open Note \(record.title)")
                        }
                    }
                }
            }
            .navigationTitle(viewModel.selectedFolderPath.components(separatedBy: "/").last ?? "Workspace")
        } detail: {
            HStack(spacing: 0) {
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
                        .frame(minHeight: 28)
                        .accessibilityLabel("Switch Local Vault Storage Folder")

                        Button("Settings") {
                            viewModel.showingSettingsSheet = true
                        }
                        .frame(minHeight: 28)
                        .accessibilityLabel("Open Sheafmark Settings")
                    }

                    Text("AI Workspace Notice: Responses are generated by your selected AI model and are not clinical, legal, or financial advice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("AI Interaction Disclosure")

                    if let banner = viewModel.statusBanner {
                        Text(banner)
                            .font(.callout)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }

                    ScrollView {
                        Text(viewModel.activeNoteBodyPreview.isEmpty ? "Select a note or type a message below to begin." : viewModel.activeNoteBodyPreview)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }

                    // Pure Text Composer Only (Zero Microphone / Voice UI per Canonical v3.1; >= 28 pt WCAG 2.2 AA controls).
                    HStack(spacing: 8) {
                        Button("+ File / + Folder") {
                            viewModel.presentAttachmentPicker()
                        }
                        .frame(minHeight: 28)
                        .accessibilityLabel("Attach Files or Add Folders")

                        TextField("Type a message (use 'search:' on a new line for search operators)…", text: $viewModel.promptDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                viewModel.submitPromptPreview()
                            }
                            .accessibilityLabel("Message Prompt Text Field")

                        Button("Review Send") {
                            viewModel.showingRedactionPreview = true
                        }
                        .frame(minHeight: 28)
                        .disabled(viewModel.isCloudPrivateFolder || viewModel.promptDraft.isEmpty)
                        .accessibilityLabel("Review Redacted Payload Before Sending")

                        Toggle("Deep Research", isOn: $viewModel.isDeepResearchEnabled)
                            .toggleStyle(.button)
                            .frame(minHeight: 28)
                            .accessibilityLabel("Toggle Deep Research Mode")
                    }
                }
                .padding()

                Divider()

                Form {
                    Picker("Instructions Scope", selection: $viewModel.inspectorScope) {
                        ForEach(InspectorInstructionScope.allCases) { scope in
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextEditor(text: $viewModel.scopedInstructionText)
                        .frame(height: 76)
                        .accessibilityLabel("Natural Language Custom Instructions")

                    Toggle("Cloud-Private Folder", isOn: $viewModel.isCloudPrivateFolder)
                        .accessibilityLabel("Seal Folder as Cloud-Private")
                    Text("Cloud-Private folders remain strictly on this Mac and never enter EgressGate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("Catalogue Scheme", selection: $viewModel.activeClassificationScheme) {
                        Text("LCC (Default)").tag(ClassificationScheme.lcc)
                        Text("1876 Decimal").tag(ClassificationScheme.decimal1876PD)
                        Text("ANZSRC 2020").tag(ClassificationScheme.anzsrc2020CCBY4)
                    }

                    Section("References (+ URL)") {
                        TextField("https://…", text: $viewModel.referenceURLInput)
                            .textFieldStyle(.roundedBorder)
                        Button("+ Add Reference URL") {
                            viewModel.addReferenceURLRow()
                        }
                        .frame(minHeight: 28)
                        Text(viewModel.isWebGroundingEnabledViaURL ? "Web Search: ON (Provider Tool)" : "Web Search: OFF (Vault Only)")
                            .font(.caption)
                        ForEach(viewModel.activeReferenceURLs, id: \.self) { url in
                            HStack {
                                Text(url)
                                    .font(.caption2)
                                    .lineLimit(1)
                                Spacer()
                                Button("Remove") {
                                    viewModel.removeReferenceURL(url)
                                }
                                .frame(minHeight: 24)
                            }
                        }
                    }

                    if !viewModel.attachedItemDescriptions.isEmpty {
                        Section("Attachments (In-Place)") {
                            ForEach(viewModel.attachedItemDescriptions, id: \.self) { item in
                                Text(item).font(.caption2)
                            }
                        }
                    }
                }
                .padding()
                .frame(width: 285)
            }
        }
        .sheet(item: $viewModel.activeDocSheet) { sheet in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(sheet.windowTitle)
                        .font(.headline)
                    Spacer()
                    Button("Close") {
                        viewModel.activeDocSheet = nil
                    }
                    .frame(minWidth: 44, minHeight: 28)
                    .accessibilityLabel("Close Documentation Sheet")
                }
                ScrollView {
                    Text(Self.loadBundledSheetMarkdown(for: sheet))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .padding(20)
            .frame(minWidth: 640, minHeight: 460)
        }
        .sheet(isPresented: $viewModel.showingSettingsSheet) {
            SheafmarkSettingsSheetView(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showingRedactionPreview) {
            let preview = viewModel.liveRedactionPreview
            VStack(alignment: .leading, spacing: 12) {
                Text("Review What Will Be Sent")
                    .font(.headline)
                Text(preview.limitationNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(preview.redactedText.isEmpty ? "(Empty prompt)" : preview.redactedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }
                HStack {
                    Spacer()
                    Button("Close Preview") {
                        viewModel.showingRedactionPreview = false
                    }
                    .frame(minWidth: 64, minHeight: 28)
                }
            }
            .padding(20)
            .frame(minWidth: 540, minHeight: 340)
        }
        .sheet(isPresented: $viewModel.showingDeleteConfirmation) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Delete Note From Local Vault & Index?")
                    .font(.headline)
                Text("This moves the selected Markdown file to your Mac's Trash, deletes its container SQLite FTS5 rows, and removes its derived CSV entry.")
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
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") {
                        viewModel.showingDeleteConfirmation = false
                    }
                    .frame(minWidth: 64, minHeight: 28)
                    Button("Move Note to Trash", role: .destructive) {
                        viewModel.confirmLocalTrashDeletion()
                    }
                    .frame(minWidth: 120, minHeight: 28)
                }
            }
            .padding(20)
            .frame(width: 500)
        }
    }

    private static func loadBundledSheetMarkdown(for sheet: ActiveDocumentationSheet) -> String {
        let resourceName: String
        switch sheet {
        case .howToUse:
            resourceName = "HelpHowToUse"
        case .privacyPolicy:
            resourceName = "PrivacyPolicy"
        case .thirdPartyNotices:
            resourceName = "ThirdPartyNotices"
        case .reportConcern:
            return """
            # Report a Concern

            - **Safety, AI Output, or Accessibility Issues:** Open an issue or advisory via the project's official repository support channel listed on the App Store product page.
            - **Security Vulnerabilities:** Do not post security exploits publicly. Submit a private report via GitHub Private Vulnerability Reporting (`Security > Advisories > Report a vulnerability`) per `SECURITY.md` (24-hour critical acknowledgement / 72-hour standard acknowledgement).
            """
        }
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Document unavailable."
        }
        return text
    }
}

struct SheafmarkSettingsSheetView: View {
    @Bindable var viewModel: WorkspaceViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Sheafmark Settings")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    viewModel.showingSettingsSheet = false
                }
                .frame(minWidth: 56, minHeight: 28)
                .accessibilityLabel("Close Settings")
            }

            TabView {
                // Tab 1: Customizable AI Model Dropdown Order
                VStack(alignment: .leading, spacing: 10) {
                    Text("Customize Model Dropdown Order (Top to Bottom)")
                        .font(.subheadline)
                    List {
                        ForEach(viewModel.modelPreferences.orderedModelIDs, id: \.self) { modelID in
                            HStack {
                                Text(modelID)
                                Spacer()
                                Button("Move Up") {
                                    viewModel.modelPreferences.moveUp(modelID: modelID)
                                }
                                .frame(minHeight: 24)
                                Button("Move Down") {
                                    viewModel.modelPreferences.moveDown(modelID: modelID)
                                }
                                .frame(minHeight: 24)
                            }
                        }
                    }
                }
                .padding()
                .tabItem { Text("AI Models") }

                // Tab 2: Unlimited `+` API Key Vault (Zero Preset Keys, Default Paid, This-Device-Only Keychain)
                VStack(alignment: .leading, spacing: 10) {
                    Text(APIKeyProfileRegistryActor.deviceOnlyKeychainDisclosure)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Form {
                        TextField("Nickname", text: $viewModel.newKeyNickname)
                        Picker("Provider", selection: $viewModel.newKeyProvider) {
                            ForEach(ProviderPickerOption.allCases) { opt in
                                Text(opt.rawValue).tag(opt)
                            }
                        }
                        if viewModel.newKeyProvider == .customHTTPS {
                            TextField("https://custom-host.example/v1", text: $viewModel.newKeyCustomHostURL)
                            Toggle("Confirm Custom Host Jurisdiction & Privacy Terms", isOn: $viewModel.newKeyCustomJurisdictionConfirmed)
                        }
                        SecureField("API Key (stored strictly in Keychain)", text: $viewModel.newKeySecretInput)
                        Toggle("Free Tier (default OFF = Paid for cost safety)", isOn: $viewModel.newKeyDeclaredFreeTier)
                        Button("+ Add API Key Row") {
                            viewModel.addPlusAPIKeyFromSettings()
                        }
                        .frame(minHeight: 28)
                    }

                    List {
                        ForEach(viewModel.apiKeyProfiles) { row in
                            HStack {
                                Text("\(row.nickname) (\(row.maskedKeySuffix))")
                                Spacer()
                                Text(row.userDeclaredFreeTier ? "Free" : "Paid")
                                    .font(.caption)
                                Button("Remove") {
                                    viewModel.deleteAPIKeyProfile(row.id)
                                }
                                .frame(minHeight: 24)
                            }
                        }
                    }
                }
                .padding()
                .tabItem { Text("API Keys (+)") }

                // Tab 3: Vault, Spending Ceiling, Guideline 5.1.2(i) Consent & Diagnostics
                Form {
                    LabeledContent("Active Vault Folder", value: viewModel.vaultRootURL.lastPathComponent)
                    Button("Switch Vault Folder…") {
                        viewModel.switchVaultFolder()
                    }
                    .frame(minHeight: 28)

                    Stepper(
                        "Monthly Paid Spending Ceiling: AUD \(Int(viewModel.monthlyAUDCeiling))",
                        value: $viewModel.monthlyAUDCeiling,
                        in: 5...500,
                        step: 5
                    )

                    Section("Privacy & Diagnostics") {
                        Button("Wipe Transient Diagnostics Buffer") {
                            viewModel.wipeTransientDiagnostics()
                        }
                        .frame(minHeight: 28)
                    }
                }
                .padding()
                .tabItem { Text("Vault & Privacy") }
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 480)
    }
}
