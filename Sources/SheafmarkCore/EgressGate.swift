import Foundation
import NaturalLanguage

public struct ModelPricingRow: Sendable, Equatable {
    public let modelID: String
    public let inputUSDPerMillion: Double
    public let outputUSDPerMillion: Double
    public let cacheWriteUSDPerMillion: Double
    public let cacheReadUSDPerMillion: Double
    public let perSearchUSD: Double

    public init(
        modelID: String,
        inputUSDPerMillion: Double,
        outputUSDPerMillion: Double,
        cacheWriteUSDPerMillion: Double = 0,
        cacheReadUSDPerMillion: Double = 0,
        perSearchUSD: Double = 0
    ) {
        self.modelID = modelID
        self.inputUSDPerMillion = inputUSDPerMillion
        self.outputUSDPerMillion = outputUSDPerMillion
        self.cacheWriteUSDPerMillion = cacheWriteUSDPerMillion
        self.cacheReadUSDPerMillion = cacheReadUSDPerMillion
        self.perSearchUSD = perSearchUSD
    }

    public var isZeroCostRow: Bool {
        inputUSDPerMillion == 0 &&
        outputUSDPerMillion == 0 &&
        cacheWriteUSDPerMillion == 0 &&
        cacheReadUSDPerMillion == 0 &&
        perSearchUSD == 0
    }
}

public struct CrisisSupportNotice: Sendable, Equatable {
    public let headline: String
    public let emergencyLine: String
    public let crisisLifeline: String
    public let limitationNote: String

    public static let australianDefault = CrisisSupportNotice(
        headline: "Immediate Support Is Available",
        emergencyLine: "Emergency Services (Australia): 000",
        crisisLifeline: "Lifeline Australia (24/7): 13 11 14",
        limitationNote: "Local keyword detection is limited and may miss paraphrases. Confirm only if you still wish to send this prompt."
    )
}

public enum OutboundRedactor {
    private static let patterns: [(placeholder: String, regex: NSRegularExpression)] = {
        let specs: [(String, String)] = [
            ("[REDACTED_SECRET]", #"\b(?:sk-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{35}|xai-[A-Za-z0-9_-]{20,}|gsk_[A-Za-z0-9_-]{20,})\b"#),
            ("[REDACTED_EMAIL]", #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,64}"#),
            ("[REDACTED_MEDICARE]", #"\b[2-6]\d{3}[\s-]?\d{5}[\s-]?\d\b"#),
            ("[REDACTED_DOB]", #"\b(?:DOB|Date of Birth)[:\s]+\d{1,2}[/-]\d{1,2}[/-]\d{2,4}\b"#),
            ("[REDACTED_PHONE]", #"(?:\+?61|0)[2-478](?:[\s-]?\d){8}\b"#),
            ("[REDACTED_TFN]", #"\bTFN[:\s]*\d{3}[\s-]?\d{3}[\s-]?\d{3}\b"#)
        ]
        return specs.compactMap { placeholder, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                return nil
            }
            return (placeholder, regex)
        }
    }()

    private static let candidateDigitsRegex = try? NSRegularExpression(
        pattern: #"\b(?:\d[ -]*?){13,19}\b"#,
        options: []
    )

    /// Scrubs common PII, healthcare, tax, payment-card (Luhn), and secret patterns on every outbound cloud string.
    public static func redact(_ input: String, redactPersonalNames: Bool = true) -> String {
        var working = input
        for (placeholder, regex) in patterns {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = regex.stringByReplacingMatches(in: working, options: [], range: range, withTemplate: placeholder)
        }

        if let cardRegex = candidateDigitsRegex {
            let matches = cardRegex.matches(
                in: working,
                options: [],
                range: NSRange(working.startIndex..<working.endIndex, in: working)
            ).reversed()
            for match in matches {
                if let swiftRange = Range(match.range, in: working) {
                    let candidate = String(working[swiftRange])
                    if passesLuhnCheck(candidate) {
                        working.replaceSubrange(swiftRange, with: "[REDACTED_CARD]")
                    }
                }
            }
        }

        if redactPersonalNames {
            working = redactNamesWithNaturalLanguage(working)
        }
        return working
    }

    private static func passesLuhnCheck(_ raw: String) -> Bool {
        let digits = raw.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (idx, digit) in digits.reversed().enumerated() {
            if idx % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? (doubled - 9) : doubled
            } else {
                sum += digit
            }
        }
        return sum > 0 && sum % 10 == 0
    }

    private static func redactNamesWithNaturalLanguage(_ text: String) -> String {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var replacements: [Range<String.Index>] = []
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, tokenRange in
            if tag == .personalName {
                replacements.append(tokenRange)
            }
            return true
        }
        var output = text
        for range in replacements.reversed() {
            output.replaceSubrange(range, with: "[REDACTED_NAME]")
        }
        return output
    }
}

public enum EgressError: Error, Equatable, Sendable {
    case cloudPrivateFolderBlocked
    case hostConsentRequired(host: String)
    case crisisConfirmationRequired(CrisisSupportNotice)
    case unpricedModelBlocked(modelID: String)
    case monthlySpendingCeilingExceeded(projectedAUD: Double, ceilingAUD: Double)
    case hardStopFreeModelBusyOrExhausted(statusCode: Int)
}

public struct ApprovedEgressPayload: Sendable, Equatable {
    public let destinationHost: String
    public let modelID: String
    public let redactedText: String
    public let isPaidSend: Bool
    public let estimatedCostAUD: Double
}

/// Single mandatory network choke point enforcing Canonical v3.1 safety, Guideline 5.1.2(i) consent, redaction, and billing rules.
public actor EgressGate {
    private var consentedHosts: Set<String> = []
    private var priceTable: [String: ModelPricingRow] = [:]
    private var explicitFreeModelAllowlist: Set<String> = []
    private var usdToAUDRate: Double
    private var monthlyCeilingAUD: Double
    private var runningMonthSpendAUD: Double = 0
    private var redactPersonalNames: Bool = true

    private static let selfHarmIndicators: [String] = [
        "kill myself", "end my life", "suicide", "want to die", "self-harm", "hurt myself"
    ]

    public init(
        priceTable: [ModelPricingRow] = [],
        explicitFreeModelAllowlist: Set<String> = [],
        usdToAUDRate: Double = 1.55,
        monthlyCeilingAUD: Double = 20.0,
        redactPersonalNames: Bool = true
    ) {
        for row in priceTable {
            self.priceTable[row.modelID] = row
        }
        self.explicitFreeModelAllowlist = explicitFreeModelAllowlist
        self.usdToAUDRate = usdToAUDRate
        self.monthlyCeilingAUD = monthlyCeilingAUD
        self.redactPersonalNames = redactPersonalNames
    }

    public func grantConsent(forHost host: String) {
        consentedHosts.insert(host.lowercased())
    }

    public func withdrawConsent(forHost host: String) {
        consentedHosts.remove(host.lowercased())
    }

    public func hasConsent(forHost host: String) -> Bool {
        consentedHosts.contains(host.lowercased())
    }

    public func allConsentedHosts() -> [String] {
        consentedHosts.sorted()
    }

    public func updateMonthlyCeilingAUD(_ newCeilingAUD: Double) {
        monthlyCeilingAUD = max(0, newCeilingAUD)
    }

    /// Evaluates offline self-harm/crisis indicators locally before any network request or consent dialog.
    public static func detectOfflineCrisisNotice(in rawText: String) -> CrisisSupportNotice? {
        let lowered = rawText.lowercased()
        if selfHarmIndicators.contains(where: { lowered.contains($0) }) {
            return .australianDefault
        }
        return nil
    }

    /// Evaluates every outbound cloud request before any socket is permitted to open.
    public func prepareCloudEgress(
        destinationHost: String,
        modelID: String,
        rawText: String,
        isCloudPrivateFolder: Bool,
        estimatedInputTokens: Int,
        maxOutputTokens: Int = 2048,
        webSearchCount: Int = 0,
        observedRecentCacheHit: Bool = false,
        userConfirmedCrisisProceed: Bool = false
    ) throws -> ApprovedEgressPayload {
        if isCloudPrivateFolder {
            throw EgressError.cloudPrivateFolderBlocked
        }

        let normalizedHost = destinationHost.lowercased()
        guard consentedHosts.contains(normalizedHost) else {
            throw EgressError.hostConsentRequired(host: normalizedHost)
        }

        let lowered = rawText.lowercased()
        if !userConfirmedCrisisProceed && Self.selfHarmIndicators.contains(where: { lowered.contains($0) }) {
            throw EgressError.crisisConfirmationRequired(.australianDefault)
        }

        guard let priceRow = priceTable[modelID] else {
            throw EgressError.unpricedModelBlocked(modelID: modelID)
        }

        // Paid wins whenever the price table row is non-zero OR the model ID is absent from the explicit free list.
        let isFree = priceRow.isZeroCostRow && explicitFreeModelAllowlist.contains(modelID)
        let isPaid = !isFree

        var estimatedAUD = 0.0
        if isPaid {
            let inputRate = observedRecentCacheHit && priceRow.cacheReadUSDPerMillion > 0
                ? priceRow.cacheReadUSDPerMillion
                : max(priceRow.inputUSDPerMillion, priceRow.cacheWriteUSDPerMillion)
            let inputUSD = (Double(max(0, estimatedInputTokens)) / 1_000_000.0) * inputRate
            let outputUSD = (Double(max(0, maxOutputTokens)) / 1_000_000.0) * priceRow.outputUSDPerMillion
            let searchUSD = Double(max(0, webSearchCount)) * priceRow.perSearchUSD
            estimatedAUD = (inputUSD + outputUSD + searchUSD) * usdToAUDRate

            if runningMonthSpendAUD + estimatedAUD > monthlyCeilingAUD {
                throw EgressError.monthlySpendingCeilingExceeded(
                    projectedAUD: runningMonthSpendAUD + estimatedAUD,
                    ceilingAUD: monthlyCeilingAUD
                )
            }
            runningMonthSpendAUD += estimatedAUD
        }

        let redacted = OutboundRedactor.redact(rawText, redactPersonalNames: redactPersonalNames)
        return ApprovedEgressPayload(
            destinationHost: normalizedHost,
            modelID: modelID,
            redactedText: redacted,
            isPaidSend: isPaid,
            estimatedCostAUD: estimatedAUD
        )
    }

    /// Enforces `ZeroAutoPaidFailoverGuard`: when a Free model is exhausted or busy, stop immediately and never switch to Paid.
    public nonisolated func handleUpstreamHTTPFailure(statusCode: Int, isFreeModel: Bool) -> EgressError? {
        guard isFreeModel else { return nil }
        if statusCode == 429 || statusCode == 408 || statusCode == 503 || statusCode == 529 || statusCode == 504 {
            return .hardStopFreeModelBusyOrExhausted(statusCode: statusCode)
        }
        return nil
    }
}
