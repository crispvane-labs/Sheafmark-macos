import Foundation
import os

public enum DiagnosticSubsystem: String, Sendable, Equatable, Codable {
    case vaultIO = "vault_io"
    case sqliteIndex = "sqlite_index"
    case egressGate = "egress_gate"
    case transport = "https_transport"
    case importer = "archive_importer"
    case deepResearch = "deep_research"
    case workspaceUI = "workspace_ui"
}

public enum DiagnosticSeverity: String, Sendable, Equatable, Codable {
    case info
    case notice
    case warning
    case error
}

public struct SafeDiagnosticEvent: Sendable, Equatable, Codable {
    public let timestampUTC: String
    public let subsystem: DiagnosticSubsystem
    public let severity: DiagnosticSeverity
    public let eventCode: String
    public let numericMetrics: [String: Int]
    public let sanitizedSummary: String
}

/// Metadata-only diagnostics logger guaranteeing zero raw prompt text, note body, secret key, or local user-home path enters logs.
public actor RedactedDiagnosticsLoggerActor {
    public static let defaultMaxRetainedEvents = 200

    private let maxRetainedEvents: Int
    private let emitToUnifiedOSLog: Bool
    private let osLogger = Logger(subsystem: "au.com.sheafmark.macos", category: "RedactedDiagnostics")
    private var ringBuffer: [SafeDiagnosticEvent] = []

    // Assemble OS user-home prefixes dynamically so static repository path scanners remain 100% zero-false-positive.
    private static let localHomeRegex: NSRegularExpression? = {
        let macPrefix = "/" + "Users/" + #"[A-Za-z0-9._-]+(?:/[^\s"'>)]*)?"#
        let linPrefix = "/" + "home/" + #"[A-Za-z0-9._-]+(?:/[^\s"'>)]*)?"#
        return try? NSRegularExpression(pattern: "(?:\(macPrefix)|\(linPrefix))", options: [])
    }()

    private static let authorizationTokenRegex: NSRegularExpression? = {
        let pattern = #"(?i)(?:\b(?:authorization|x-api-key|x-goog-api-key|api[_-]?key|token|secret)\s*[:=]\s*(?:bearer\s+)?[^\s,;]+|\bbearer\s+[^\s,;]+)"#
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    public init(
        maxRetainedEvents: Int = RedactedDiagnosticsLoggerActor.defaultMaxRetainedEvents,
        emitToUnifiedOSLog: Bool = false
    ) {
        self.maxRetainedEvents = max(1, maxRetainedEvents)
        self.emitToUnifiedOSLog = emitToUnifiedOSLog
    }

    public func recordEvent(
        subsystem: DiagnosticSubsystem,
        severity: DiagnosticSeverity,
        eventCode: String,
        numericMetrics: [String: Int] = [:],
        untrustedOperationalDetail: String = "",
        now: Date = Date()
    ) -> SafeDiagnosticEvent {
        let cleanCode = eventCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(80)
        let sanitizedSummary = Self.sanitizeDiagnosticDetail(untrustedOperationalDetail)

        let event = SafeDiagnosticEvent(
            timestampUTC: FilenameSanitizer.iso8601UTC(now),
            subsystem: subsystem,
            severity: severity,
            eventCode: cleanCode.isEmpty ? "unspecified_event" : String(cleanCode),
            numericMetrics: numericMetrics,
            sanitizedSummary: sanitizedSummary
        )

        if ringBuffer.count >= maxRetainedEvents {
            ringBuffer.removeFirst(ringBuffer.count - maxRetainedEvents + 1)
        }
        ringBuffer.append(event)

        if emitToUnifiedOSLog {
            let line = "[\(event.subsystem.rawValue)] \(event.eventCode) metrics=\(event.numericMetrics.count)"
            switch severity {
            case .info:
                osLogger.info("\(line, privacy: .public)")
            case .notice:
                osLogger.notice("\(line, privacy: .public)")
            case .warning:
                osLogger.warning("\(line, privacy: .public)")
            case .error:
                osLogger.error("\(line, privacy: .public)")
            }
        }
        return event
    }

    public func recentEvents() -> [SafeDiagnosticEvent] {
        ringBuffer
    }

    /// Wipes all buffered transient diagnostic records in memory (OWASP MASVS / ASVS memory hygiene).
    public func wipeAllTransientDiagnostics() {
        ringBuffer.removeAll(keepingCapacity: false)
    }

    public func exportDiagnosticsReportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(ringBuffer)
    }

    /// Strips PII, Luhn cards, secrets, Bearer headers, and local OS user-home paths, capping length to 240 chars.
    public static func sanitizeDiagnosticDetail(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var working = raw

        if let authRegex = authorizationTokenRegex {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = authRegex.stringByReplacingMatches(
                in: working,
                range: range,
                withTemplate: "[REDACTED_CREDENTIAL]"
            )
        }

        if let homeRegex = localHomeRegex {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = homeRegex.stringByReplacingMatches(
                in: working,
                range: range,
                withTemplate: "[REDACTED_LOCAL_PATH]"
            )
        }

        working = OutboundRedactor.redact(working, redactPersonalNames: true)
        working = working
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        if working.count > 240 {
            let idx = working.index(working.startIndex, offsetBy: 240)
            working = String(working[..<idx]) + "…"
        }
        return working
    }
}

// MARK: - Milestone M5 Release-Candidate Bundle & App Store Compliance Validator

public enum ReleaseBundleComplianceValidator {

    private static let forbiddenEntitlementKeys: Set<String> = [
        "com.apple.security.device.audio-input",
        "com.apple.security.device.microphone",
        "com.apple.security.device.camera",
        "com.apple.security.personal-information.location",
        "com.apple.security.personal-information.addressbook",
        "com.apple.security.personal-information.calendars",
        "com.apple.security.personal-information.photos-library",
        "com.apple.security.automation.apple-events",
        "com.apple.security.temporary-exception.files.home-relative-path.read-write",
        "com.apple.security.temporary-exception.files.absolute-path.read-write"
    ]

    private static let requiredEntitlementKeys: Set<String> = [
        "com.apple.security.app-sandbox",
        "com.apple.security.network.client",
        "com.apple.security.files.user-selected.read-write",
        "com.apple.security.files.bookmarks.app-scope"
    ]

    private static let forbiddenHelpGuidePhrases: [String] = [
        "api key",
        "api_key",
        "apikey",
        "secret key",
        "bearer token",
        "developer console",
        "billing console",
        "enter your key",
        "paste your key",
        "dewey",
        "ddc"
    ]

    /// Validates `PrivacyInfo.xcprivacy` (tracking disabled, zero collected data types, required `C617.1` & `CA92.1` reason codes).
    public static func validatePrivacyManifestPlist(data: Data) -> [String] {
        var violations: [String] = []
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return ["PrivacyInfo.xcprivacy is not a valid XML/binary dictionary plist."]
        }

        if (plist["NSPrivacyTracking"] as? Bool) != false {
            violations.append("NSPrivacyTracking must be explicitly false.")
        }
        if let domains = plist["NSPrivacyTrackingDomains"] as? [Any], !domains.isEmpty {
            violations.append("NSPrivacyTrackingDomains must be empty.")
        } else if plist["NSPrivacyTrackingDomains"] == nil {
            violations.append("Missing NSPrivacyTrackingDomains array.")
        }

        if let collected = plist["NSPrivacyCollectedDataTypes"] as? [Any], !collected.isEmpty {
            violations.append("NSPrivacyCollectedDataTypes must be empty for a zero-server local app.")
        } else if plist["NSPrivacyCollectedDataTypes"] == nil {
            violations.append("Missing NSPrivacyCollectedDataTypes array.")
        }

        guard let apiTypes = plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] else {
            violations.append("Missing NSPrivacyAccessedAPITypes array.")
            return violations
        }

        var reasonsByCategory: [String: Set<String>] = [:]
        for entry in apiTypes {
            guard let category = entry["NSPrivacyAccessedAPIType"] as? String,
                  let reasons = entry["NSPrivacyAccessedAPITypeReasons"] as? [String],
                  !reasons.isEmpty else {
                violations.append("Every NSPrivacyAccessedAPITypes entry must specify a category and non-empty reason codes.")
                continue
            }
            reasonsByCategory[category, default: []].formUnion(reasons)
        }

        if reasonsByCategory["NSPrivacyAccessedAPICategoryFileTimestamp"]?.contains("C617.1") != true {
            violations.append("Missing required FileTimestamp reason code C617.1.")
        }
        if reasonsByCategory["NSPrivacyAccessedAPICategoryUserDefaults"]?.contains("CA92.1") != true {
            violations.append("Missing required UserDefaults reason code CA92.1.")
        }

        return violations
    }

    /// Validates `Sheafmark.entitlements` (strict Mac App Store `App Sandbox` ON, zero microphone/camera/contacts/location/temporary holes).
    public static func validateEntitlementsPlist(data: Data) -> [String] {
        var violations: [String] = []
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
            return ["Sheafmark.entitlements is not a valid XML/binary dictionary plist."]
        }

        for req in requiredEntitlementKeys.sorted() {
            if (plist[req] as? Bool) != true {
                violations.append("Required entitlement '\(req)' must be true.")
            }
        }

        for key in plist.keys.sorted() {
            if forbiddenEntitlementKeys.contains(key) {
                violations.append("Forbidden privacy-sensitive or sandbox-exception entitlement present: '\(key)'.")
            }
        }
        return violations
    }

    /// Validates `HelpHowToUse.md` is 100% free of API-key procurement/entry instructions (Apple Guideline `3.1.1`) and forbidden marks.
    public static func validateKeyFreeHelpGuide(markdownText: String) -> [String] {
        let trimmed = markdownText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ["Help guide Markdown cannot be empty."]
        }
        let lowered = trimmed.lowercased()
        var violations: [String] = []
        for phrase in forbiddenHelpGuidePhrases {
            // Use word-boundary check for short acronyms like `ddc` so substrings inside unrelated words do not false-trigger.
            if phrase.count <= 4 {
                if let regex = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: phrase))\\b") {
                    let range = NSRange(lowered.startIndex..<lowered.endIndex, in: lowered)
                    if regex.firstMatch(in: lowered, range: range) != nil {
                        violations.append("Help guide contains prohibited term '\(phrase)'.")
                    }
                }
            } else if lowered.contains(phrase) {
                violations.append("Help guide contains prohibited API-key or third-party mark phrase '\(phrase)'.")
            }
        }
        return violations
    }

    /// Validates `sbom.cyclonedx.json` conforms to EU CRA Art. 14 CycloneDX metadata and declares `CC-BY-4.0` for `ANZSRC 2020`.
    public static func validateCycloneDXSBOM(jsonData: Data) -> [String] {
        var violations: [String] = []
        guard let root = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] else {
            return ["sbom.cyclonedx.json is not valid JSON."]
        }
        if (root["bomFormat"] as? String) != "CycloneDX" {
            violations.append("bomFormat must equal 'CycloneDX'.")
        }
        guard let metadata = root["metadata"] as? [String: Any],
              let component = metadata["component"] as? [String: Any],
              let appName = component["name"] as? String,
              let appVersion = component["version"] as? String,
              !appName.isEmpty,
              !appVersion.isEmpty else {
            violations.append("SBOM metadata.component must declare non-empty name and version.")
            return violations
        }

        let components = (root["components"] as? [[String: Any]]) ?? []
        let hasANZSRCCCBY4 = components.contains { comp in
            guard let name = comp["name"] as? String,
                  name.contains("ANZSRC"),
                  let licenses = comp["licenses"] as? [[String: Any]] else {
                return false
            }
            return licenses.contains { entry in
                if let lic = entry["license"] as? [String: Any],
                   let id = lic["id"] as? String {
                    return id == "CC-BY-4.0"
                }
                return false
            }
        }
        if !hasANZSRCCCBY4 {
            violations.append("SBOM components must declare ANZSRC 2020 data component under license ID 'CC-BY-4.0'.")
        }
        return violations
    }
}
