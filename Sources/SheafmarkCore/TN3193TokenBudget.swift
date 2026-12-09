import Foundation

/// Enforces Apple Technical Note TN3193 (`4,096`-token combined input + output session window) when the on-device model is selected.
public struct TN3193TokenBudget: Sendable, Equatable {
    public static let hardOnDeviceSessionLimit = 4096
    public static let compactSafeBudget = 4000
    public static let maxTier0Tokens = 250
    public static let maxCustomInstructionTokens = 650
    public static let maxRetrievedPassageTokens = 900
    public static let maxRecentChatAndPromptTokens = 1200
    public static let reservedOutputTokens = 1000

    public let tier0Tokens: Int
    public let instructionTokens: Int
    public let retrievedPassageTokens: Int
    public let promptAndHistoryTokens: Int
    public let reservedOutputTokens: Int
    public let didTruncateInstructions: Bool

    public var totalPlannedTokens: Int {
        tier0Tokens + instructionTokens + retrievedPassageTokens + promptAndHistoryTokens + reservedOutputTokens
    }

    public static func clampForOnDevice(
        requestedTier0: Int,
        requestedInstructions: Int,
        requestedPassages: Int,
        requestedPromptAndHistory: Int
    ) -> TN3193TokenBudget {
        let t0 = min(max(0, requestedTier0), maxTier0Tokens)
        let inst = min(max(0, requestedInstructions), maxCustomInstructionTokens)
        let pass = min(max(0, requestedPassages), maxRetrievedPassageTokens)
        let prompt = min(max(0, requestedPromptAndHistory), maxRecentChatAndPromptTokens)
        return TN3193TokenBudget(
            tier0Tokens: t0,
            instructionTokens: inst,
            retrievedPassageTokens: pass,
            promptAndHistoryTokens: prompt,
            reservedOutputTokens: reservedOutputTokens,
            didTruncateInstructions: requestedInstructions > maxCustomInstructionTokens
        )
    }
}

public enum ClassificationScheme: String, CaseIterable, Sendable, Codable {
    case lcc = "LCC"
    case decimal1876PD = "DECIMAL_1876_PD"
    case anzsrc2020CCBY4 = "ANZSRC_2020_CCBY4"
    case none = "NONE"
}
