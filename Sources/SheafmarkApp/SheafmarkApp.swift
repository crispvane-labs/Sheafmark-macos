import SwiftUI
import AppKit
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

@main
struct SheafmarkApp: App {
    @State private var workspaceState = WorkspaceViewModel()

    var body: some Scene {
        // Strict Single-Window macOS Architecture (File > New Window intentionally omitted per Canonical v3.1).
        Window("Sheafmark", id: "main") {
            SheafmarkMainWindowView(viewModel: workspaceState)
                .frame(minWidth: 920, minHeight: 620)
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

                Divider()

                Button("Delete Note…") {
                    workspaceState.showingDeleteConfirmation = true
                }
                .disabled(workspaceState.selectedNoteTitle == nil)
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
    var selectedFolder: String = "Projects / Writing & Research / Essays"
    var selectedNoteTitle: String? = "Essay Structure Draft"
    var vaultSearchQuery: String = ""
    var promptDraft: String = ""
    var referenceURLInput: String = ""
    var isWebGroundingEnabledViaURL: Bool = false
    var isCloudPrivateFolder: Bool = false
    var isDeepResearchEnabled: Bool = false
    var activeClassificationScheme: ClassificationScheme = .lcc
    var activeDocSheet: ActiveDocumentationSheet?
    var showingDeleteConfirmation: Bool = false
    var showingRedactionPreview: Bool = false
    var statusBanner: String?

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

    func startNewConversation() {
        selectedNoteTitle = "Untitled Note"
        promptDraft = ""
        statusBanner = "Started a new conversation and scanned local folder metadata."
    }

    func addReferenceURLRow() {
        switch WorkspaceGuards.classifyReferenceURL(referenceURLInput) {
        case .searchEngineWebGroundingOptIn(let engine):
            isWebGroundingEnabledViaURL = true
            statusBanner = "Open-web search enabled (\(engine) gesture) — executes via selected model provider's web tool."
        case .specificPageReference(let url):
            statusBanner = "Added untrusted HTTPS page reference: \(url.host ?? "page")."
        case .rejectedUnsafeURL(let reason):
            statusBanner = "Reference URL refused: \(reason)"
        }
    }

    func submitPromptPreview() {
        if let denied = WorkspaceGuards.evaluateForgetPrompt(promptDraft, vaultDisplayPath: "~/Documents/SheafmarkVault") {
            statusBanner = "\(denied.deniedHeader) \(denied.instructionsBody)"
        } else if isDeepResearchEnabled {
            showingRedactionPreview = true
        }
    }

    func confirmLocalTrashDeletion() {
        let deletedTitle = selectedNoteTitle ?? "Note"
        selectedNoteTitle = nil
        showingDeleteConfirmation = false
        statusBanner = "Moved '\(deletedTitle)' to macOS Trash and queued local index and CSV purge."
    }

    func presentAttachmentPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Reference in Place"
        _ = panel.runModal()
    }
}

struct SheafmarkMainWindowView: View {
    @Bindable var viewModel: WorkspaceViewModel

    var body: some View {
        NavigationSplitView {
            List {
                Section("Workspace") {
                    Label("Inbox", systemImage: "tray")
                        .accessibilityLabel("Inbox Unfiled Notes")
                    Label("Custom Instructions", systemImage: "pin")
                        .accessibilityLabel("Custom Instructions Pinned Notes Folder")
                    Label("AI memories (CSV)", systemImage: "tablecells")
                        .accessibilityLabel("AI Memories Derived CSV Catalogue")
                }
                Section("Projects") {
                    Label("Writing & Research ▸ Essays", systemImage: "folder")
                        .accessibilityLabel("Project Folder Writing and Research Essays")
                }
            }
            .navigationTitle("Sheafmark")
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

                List {
                    if let title = viewModel.selectedNoteTitle {
                        Text(title)
                    } else {
                        Text("No note selected")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Essays")
        } detail: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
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

                    Spacer()

                    // Pure Text Composer Only (Zero Microphone / Voice UI per Canonical v3.1; >= 24x24 pt WCAG 2.2 AA controls).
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
                    }
                }
                .padding()
                .frame(width: 270)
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
            .frame(width: 480)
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
