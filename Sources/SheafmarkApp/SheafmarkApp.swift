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
    var isCloudPrivateFolder: Bool = false
    var isDeepResearchEnabled: Bool = false
    var showingHelpSheet: Bool = false
    var showingDeleteConfirmation: Bool = false
    var statusBanner: String?

    func startNewConversation() {
        selectedNoteTitle = "Untitled Note"
        promptDraft = ""
        statusBanner = "Started a new conversation and scanned local folder metadata."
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
                    Label("Custom Instructions", systemImage: "pin")
                    Label("AI memories (CSV)", systemImage: "tablecells")
                }
                Section("Projects") {
                    Label("Writing & Research ▸ Essays", systemImage: "folder")
                }
            }
            .navigationTitle("Sheafmark")
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Vault Search (e.g. \"primary sources\" AND intitle:essay)", text: $viewModel.vaultSearchQuery)
                    .textFieldStyle(.roundedBorder)
                    .padding([.horizontal, .top], 10)

                List {
                    Text(viewModel.selectedNoteTitle ?? "Essay Structure Draft")
                }
            }
            .navigationTitle("Essays")
        } detail: {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    if let banner = viewModel.statusBanner {
                        Text(banner)
                            .font(.callout)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }

                    Spacer()

                    // Pure Text Composer Only (Zero Microphone / Voice UI per Canonical v3.1).
                    HStack(spacing: 8) {
                        Button("+ File / + Folder") {
                            viewModel.presentAttachmentPicker()
                        }
                        TextField("Type a message (use 'search:' on a new line for search operators)…", text: $viewModel.promptDraft)
                            .textFieldStyle(.roundedBorder)
                        Toggle("Deep Research", isOn: $viewModel.isDeepResearchEnabled)
                            .toggleStyle(.button)
                    }
                }
                .padding()

                Divider()

                Form {
                    Toggle("Cloud-Private Folder", isOn: $viewModel.isCloudPrivateFolder)
                    Text("Cloud-Private folders remain strictly on this Mac and never enter EgressGate.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(width: 250)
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
