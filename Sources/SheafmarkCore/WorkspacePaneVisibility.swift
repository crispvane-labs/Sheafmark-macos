import Foundation

public enum WorkspaceSpacePane: String, CaseIterable, Sendable, Equatable, Identifiable {
    case notesList
    case conversation
    case inspector

    public var id: String { rawValue }
}

/// Manages independent fold/expand visibility for the three main workspace spaces
/// (Notes & Search, Main Conversation, and Inspector) while guaranteeing at least one space stays open.
public struct WorkspacePaneVisibilityState: Sendable, Equatable {
    public var isNotesListVisible: Bool
    public var isConversationVisible: Bool
    public var isInspectorVisible: Bool

    public init(
        isNotesListVisible: Bool = true,
        isConversationVisible: Bool = true,
        isInspectorVisible: Bool = true
    ) {
        if !isNotesListVisible && !isConversationVisible && !isInspectorVisible {
            self.isNotesListVisible = false
            self.isConversationVisible = true
            self.isInspectorVisible = false
        } else {
            self.isNotesListVisible = isNotesListVisible
            self.isConversationVisible = isConversationVisible
            self.isInspectorVisible = isInspectorVisible
        }
    }

    public var visibleCount: Int {
        (isNotesListVisible ? 1 : 0)
            + (isConversationVisible ? 1 : 0)
            + (isInspectorVisible ? 1 : 0)
    }

    public func isVisible(_ pane: WorkspaceSpacePane) -> Bool {
        switch pane {
        case .notesList: return isNotesListVisible
        case .conversation: return isConversationVisible
        case .inspector: return isInspectorVisible
        }
    }

    /// Returns `false` only if `pane` is currently the sole remaining open workspace space.
    public func canFold(_ pane: WorkspaceSpacePane) -> Bool {
        isVisible(pane) && visibleCount > 1
    }

    @discardableResult
    public mutating func setVisible(_ visible: Bool, for pane: WorkspaceSpacePane) -> Bool {
        if !visible && !canFold(pane) {
            return false
        }
        switch pane {
        case .notesList: isNotesListVisible = visible
        case .conversation: isConversationVisible = visible
        case .inspector: isInspectorVisible = visible
        }
        return true
    }

    @discardableResult
    public mutating func toggle(_ pane: WorkspaceSpacePane) -> Bool {
        setVisible(!isVisible(pane), for: pane)
    }

    public mutating func ensureVisible(_ pane: WorkspaceSpacePane) {
        _ = setVisible(true, for: pane)
    }

    public mutating func expandAll() {
        isNotesListVisible = true
        isConversationVisible = true
        isInspectorVisible = true
    }
}
