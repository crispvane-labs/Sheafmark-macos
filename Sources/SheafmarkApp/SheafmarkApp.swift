import SwiftUI
import AppKit
import SheafmarkCore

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
                    workspaceState.showingHelpSheet = true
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
    var showingHelpSheet: Bool = false
    var showingDeleteConfirmation: Bool = false
    var statusBanner: String?

    var searchOperatorNotices: [String] {
        guard !vaultSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return SearchOperatorParser.parseSearchField(vaultSearchQuery).unsupportedNotices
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
        }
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
                    Text(viewModel.selectedNoteTitle ?? "Essay Structure Draft")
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
        .sheet(isPresented: $viewModel.showingHelpSheet) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Help > How to Use Sheafmark")
                        .font(.headline)
                    Spacer()
                    Button("Close") {
                        viewModel.showingHelpSheet = false
                    }
                    .frame(minWidth: 44, minHeight: 28)
                }
                ScrollView {
                    Text(Self.loadBundledHelpMarkdown())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .padding(20)
            .frame(minWidth: 640, minHeight: 460)
        }
    }

    private static func loadBundledHelpMarkdown() -> String {
        guard let url = Bundle.module.url(forResource: "HelpHowToUse", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "Help guide unavailable."
        }
        return text
    }
}
