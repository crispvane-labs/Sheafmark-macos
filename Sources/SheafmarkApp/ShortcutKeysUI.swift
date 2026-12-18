import SwiftUI
import AppKit
import SheafmarkCore

extension View {
    @ViewBuilder
    func optionalKeyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View {
        if let shortcut {
            self.keyboardShortcut(shortcut)
        } else {
            self
        }
    }
}

extension KeyboardShortcutBinding {
    /// Converts a persisted `KeyboardShortcutBinding` into a native SwiftUI `KeyboardShortcut` for menu bar items.
    var swiftUIKeyboardShortcut: KeyboardShortcut? {
        guard isValid, let equivalent = Self.swiftUIKeyEquivalent(for: key) else {
            return nil
        }
        var swiftModifiers: EventModifiers = []
        if modifiers.contains(.command) { swiftModifiers.insert(.command) }
        if modifiers.contains(.option) { swiftModifiers.insert(.option) }
        if modifiers.contains(.control) { swiftModifiers.insert(.control) }
        if modifiers.contains(.shift) { swiftModifiers.insert(.shift) }
        return KeyboardShortcut(equivalent, modifiers: swiftModifiers)
    }

    private static func swiftUIKeyEquivalent(for canonicalKey: String) -> KeyEquivalent? {
        switch canonicalKey {
        case "return": return .return
        case "tab": return .tab
        case "space": return .space
        case "delete": return .delete
        case "up": return .upArrow
        case "down": return .downArrow
        case "left": return .leftArrow
        case "right": return .rightArrow
        case "f1": return KeyEquivalent(Character(UnicodeScalar(NSF1FunctionKey)!))
        case "f2": return KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!))
        case "f3": return KeyEquivalent(Character(UnicodeScalar(NSF3FunctionKey)!))
        case "f4": return KeyEquivalent(Character(UnicodeScalar(NSF4FunctionKey)!))
        case "f5": return KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!))
        case "f6": return KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!))
        case "f7": return KeyEquivalent(Character(UnicodeScalar(NSF7FunctionKey)!))
        case "f8": return KeyEquivalent(Character(UnicodeScalar(NSF8FunctionKey)!))
        case "f9": return KeyEquivalent(Character(UnicodeScalar(NSF9FunctionKey)!))
        case "f10": return KeyEquivalent(Character(UnicodeScalar(NSF10FunctionKey)!))
        case "f11": return KeyEquivalent(Character(UnicodeScalar(NSF11FunctionKey)!))
        case "f12": return KeyEquivalent(Character(UnicodeScalar(NSF12FunctionKey)!))
        default:
            guard canonicalKey.count == 1, let firstChar = canonicalKey.first else {
                return nil
            }
            return KeyEquivalent(firstChar)
        }
    }

    /// Parses a live macOS `NSEvent` keyDown into a canonical `KeyboardShortcutBinding`, or `nil` for bare/unsupported keys.
    static func fromNSEvent(_ event: NSEvent) -> KeyboardShortcutBinding? {
        let rawFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var parsedModifiers: ShortcutModifierFlags = []
        if rawFlags.contains(.command) { parsedModifiers.insert(.command) }
        if rawFlags.contains(.option) { parsedModifiers.insert(.option) }
        if rawFlags.contains(.control) { parsedModifiers.insert(.control) }
        if rawFlags.contains(.shift) { parsedModifiers.insert(.shift) }

        guard let canonicalKey = canonicalKeyFromNSEvent(event) else {
            return nil
        }
        let candidate = KeyboardShortcutBinding(key: canonicalKey, modifiers: parsedModifiers)
        return candidate.isValid ? candidate : nil
    }

    private static func canonicalKeyFromNSEvent(_ event: NSEvent) -> String? {
        switch event.keyCode {
        case 36, 76: return "return"
        case 48: return "tab"
        case 49: return "space"
        case 51, 117: return "delete"
        case 53: return "escape"
        case 126: return "up"
        case 125: return "down"
        case 123: return "left"
        case 124: return "right"
        case 122: return "f1"
        case 120: return "f2"
        case 99: return "f3"
        case 118: return "f4"
        case 96: return "f5"
        case 97: return "f6"
        case 98: return "f7"
        case 100: return "f8"
        case 101: return "f9"
        case 109: return "f10"
        case 103: return "f11"
        case 111: return "f12"
        default:
            break
        }
        guard let chars = event.charactersIgnoringModifiers?.lowercased(),
              chars.count == 1,
              let scalar = chars.unicodeScalars.first,
              scalar.value >= 0x21 && scalar.value <= 0x7E else {
            return nil
        }
        return chars
    }
}

struct PendingShortcutConflict {
    let targetAction: AppShortcutAction
    let attemptedBinding: KeyboardShortcutBinding
    let existingAction: AppShortcutAction
}

struct ShortcutKeysSettingsTabView: View {
    @Bindable var viewModel: WorkspaceViewModel
    let theme: SheafmarkMonochromeTheme

    @State private var filterText: String = ""
    @State private var recordingAction: AppShortcutAction?
    @State private var pendingConflict: PendingShortcutConflict?
    @State private var feedbackMessage: String?
    @State private var keyMonitorToken: Any?

    private var filteredActions: [AppShortcutAction] {
        let trimmed = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sorted = AppShortcutAction.alphabeticalActions
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter { action in
            action.displayTitle.localizedCaseInsensitiveContains(trimmed)
                || action.appArea.localizedCaseInsensitiveContains(trimmed)
                || action.summary.localizedCaseInsensitiveContains(trimmed)
                || viewModel.shortcutPreferences.displayLabel(for: action).localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerControls
            statusAndConflictBanners
            shortcutListSection
        }
        .padding(12)
        .background(theme.surface)
        .foregroundStyle(theme.foreground)
        .onDisappear {
            stopRecording()
        }
    }

    private var headerControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom Shortcut Keys (A–Z)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                    Text("Vanilla default assigns no shortcut keys. Click Assign or Change on any app element, then press a modifier shortcut (⌘, ⌥, ⌃, or F1–F12).")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Clear All Shortcuts") {
                    stopRecording()
                    pendingConflict = nil
                    viewModel.clearAllShortcuts()
                    feedbackMessage = "Cleared all shortcut keys back to vanilla unassigned defaults."
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .disabled(viewModel.shortcutPreferences.assignedCount == 0)
                .accessibilityLabel("Clear All Assigned Shortcut Keys")
            }

            HStack(spacing: 8) {
                TextField("", text: $filterText)
                    .monochromeFieldOutline(theme)
                    .accessibilityLabel("Filter Shortcut Keys List")

                if !filterText.isEmpty {
                    Button("Clear") {
                        filterText = ""
                    }
                    .buttonStyle(MonochromeOutlinedButtonStyle())
                    .frame(minHeight: 28)
                }

                Text("\(viewModel.shortcutPreferences.assignedCount) / \(AppShortcutAction.allCases.count) assigned")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(theme.secondaryForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .monochromeCardOutline(theme, subtle: true)
            }
        }
        .padding(10)
        .monochromeCardOutline(theme)
    }

    @ViewBuilder
    private var statusAndConflictBanners: some View {
        if let conflict = pendingConflict {
            HStack(spacing: 10) {
                Text("\(conflict.attemptedBinding.displayString) is already assigned to \(conflict.existingAction.displayTitle).")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reassign Here") {
                    _ = viewModel.assignShortcut(conflict.attemptedBinding, to: conflict.targetAction, reassignConflicts: true)
                    feedbackMessage = "Reassigned \(conflict.attemptedBinding.displayString) from \(conflict.existingAction.displayTitle) to \(conflict.targetAction.displayTitle)."
                    pendingConflict = nil
                }
                .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: 1.5, prominentWeight: true))
                .frame(minHeight: 28)

                Button("Cancel") {
                    pendingConflict = nil
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
            }
            .padding(9)
            .monochromeCardOutline(theme)
        } else if let feedbackMessage {
            Text(feedbackMessage)
                .font(.caption)
                .foregroundStyle(theme.secondaryForeground)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .monochromeCardOutline(theme, subtle: true)
        }
    }

    private var shortcutListSection: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(filteredActions) { action in
                    shortcutRow(for: action)
                }
            }
            .padding(4)
        }
        .monochromeCardOutline(theme, subtle: true)
    }

    private func shortcutRow(for action: AppShortcutAction) -> some View {
        let currentBinding = viewModel.shortcutPreferences.binding(for: action)
        let isRecordingThisRow = (recordingAction == action)

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(action.displayTitle)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(theme.foreground)
                    Text(action.appArea)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryForeground)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .monochromeCardOutline(theme, subtle: true)
                }
                Text(action.summary)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryForeground)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            Text(isRecordingThisRow ? "Press keys… (Esc cancels)" : (currentBinding?.displayString ?? "Not assigned"))
                .font(.caption.monospaced().weight(currentBinding != nil || isRecordingThisRow ? .semibold : .regular))
                .foregroundStyle(isRecordingThisRow || currentBinding != nil ? Color.white : theme.secondaryForeground)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isRecordingThisRow || currentBinding != nil ? theme.accentBlue : theme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isRecordingThisRow || currentBinding != nil ? theme.accentBlue : theme.subtleOutline, lineWidth: 1)
                )
                .accessibilityLabel("Current shortcut for \(action.displayTitle): \(currentBinding?.displayString ?? "Not assigned")")

            Button(isRecordingThisRow ? "Cancel" : (currentBinding == nil ? "Assign…" : "Change…")) {
                if isRecordingThisRow {
                    stopRecording()
                    feedbackMessage = "Cancelled shortcut recording."
                } else {
                    startRecording(for: action)
                }
            }
            .buttonStyle(MonochromeOutlinedButtonStyle(lineWidth: isRecordingThisRow ? 1.5 : 1.0, prominentWeight: isRecordingThisRow))
            .frame(minHeight: 28)
            .accessibilityLabel(isRecordingThisRow ? "Cancel recording shortcut for \(action.displayTitle)" : "Change shortcut for \(action.displayTitle)")

            if currentBinding != nil {
                Button("Clear") {
                    stopRecording()
                    pendingConflict = nil
                    _ = viewModel.assignShortcut(nil, to: action, reassignConflicts: false)
                    feedbackMessage = "Cleared shortcut for \(action.displayTitle)."
                }
                .buttonStyle(MonochromeOutlinedButtonStyle())
                .frame(minHeight: 28)
                .accessibilityLabel("Clear shortcut for \(action.displayTitle)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(theme.surface)
        .monochromeCardOutline(theme, subtle: true)
    }

    private func startRecording(for action: AppShortcutAction) {
        stopRecording()
        pendingConflict = nil
        recordingAction = action
        viewModel.isRecordingShortcut = true
        feedbackMessage = "Press the new shortcut combination for \(action.displayTitle) (use ⌘, ⌥, ⌃, or F1–F12; press Esc to cancel)."

        keyMonitorToken = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels recording immediately without dismissing the Settings sheet.
            if event.keyCode == 53 {
                DispatchQueue.main.async {
                    stopRecording()
                    feedbackMessage = "Cancelled shortcut recording."
                }
                return nil
            }

            guard let parsed = KeyboardShortcutBinding.fromNSEvent(event) else {
                DispatchQueue.main.async {
                    feedbackMessage = "Shortcut must include ⌘, ⌥, or ⌃ (or use a Function key F1–F12) so normal typing is unaffected."
                }
                return nil
            }

            DispatchQueue.main.async {
                guard let target = recordingAction else { return }
                let outcome = viewModel.assignShortcut(parsed, to: target, reassignConflicts: false)
                stopRecording()
                switch outcome {
                case .assigned(let bound):
                    feedbackMessage = "Assigned \(bound.displayString) to \(target.displayTitle)."
                case .reassigned(let bound, let previous):
                    feedbackMessage = "Reassigned \(bound.displayString) from \(previous.displayTitle) to \(target.displayTitle)."
                case .conflict(let existing):
                    pendingConflict = PendingShortcutConflict(
                        targetAction: target,
                        attemptedBinding: parsed,
                        existingAction: existing
                    )
                    feedbackMessage = nil
                case .invalidKeyCombination:
                    feedbackMessage = "Invalid shortcut combination. Include ⌘, ⌥, or ⌃ (or F1–F12)."
                case .cleared:
                    feedbackMessage = "Cleared shortcut for \(target.displayTitle)."
                }
            }
            return nil
        }
    }

    private func stopRecording() {
        if let token = keyMonitorToken {
            NSEvent.removeMonitor(token)
            keyMonitorToken = nil
        }
        recordingAction = nil
        viewModel.isRecordingShortcut = false
    }
}
