import Foundation

public enum PageReferenceError: Error, Equatable, Sendable {
    case rejectedBySSRFGuard(reason: String)
    case redirectTargetRejectedBySSRFGuard(redirectURL: String, reason: String)
    case tooManyRedirects(limit: Int)
    case payloadExceedsMaximumBytes(limitBytes: Int)
    case httpError(statusCode: Int)
    case undecodableTextPayload
}

public struct RawPageHTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let headers: [String: String]
    public let bodyData: Data

    public init(statusCode: Int, headers: [String: String] = [:], bodyData: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.bodyData = bodyData
    }
}

public protocol PageHTTPFetchTransport: Sendable {
    /// Performs a single non-redirect-following HTTPS GET so `PageReferenceFetcher` validates every redirect hop against SSRF.
    func fetchSingleHop(url: URL, timeoutSeconds: TimeInterval, maxBytes: Int) async throws -> RawPageHTTPResponse
}

private final class NoAutoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Refuse automatic redirect following so every `Location` header passes through `PageReferenceFetcher.validatePublicHTTPSURL`.
        completionHandler(nil)
    }
}

public struct EphemeralSingleHopPageTransport: PageHTTPFetchTransport {
    public init() {}

    public func fetchSingleHop(url: URL, timeoutSeconds: TimeInterval, maxBytes: Int) async throws -> RawPageHTTPResponse {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds

        let delegate = NoAutoRedirectSessionDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("text/html, text/plain, text/markdown;q=0.9", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: req)
        if data.count > maxBytes {
            throw PageReferenceError.payloadExceedsMaximumBytes(limitBytes: maxBytes)
        }

        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        var normalizedHeaders: [String: String] = [:]
        if let all = http?.allHeaderFields {
            for (key, value) in all {
                if let k = key as? String, let v = value as? String {
                    normalizedHeaders[k.lowercased()] = v
                }
            }
        }
        return RawPageHTTPResponse(statusCode: status, headers: normalizedHeaders, bodyData: data)
    }
}

public struct SanitizedPageReferenceSnapshot: Sendable, Equatable {
    public let finalURL: URL
    public let fetchedUTC: String
    public let plainExcerptText: String
    public let wrappedUntrustedBlock: String
    public let strippedRemoteImageCount: Int
}

/// Fetches specific `https://` page references with hop-by-hop SSRF validation, `5 MB` / `10 s` caps, and remote-image stripping.
public actor PageReferenceFetcher {
    public static let defaultMaxPayloadBytes = 5 * 1_024 * 1_024
    public static let defaultTimeoutSeconds: TimeInterval = 10
    public static let defaultMaxRedirects = 3
    public static let defaultMaxExcerptCharacters = 6_000

    private let transport: any PageHTTPFetchTransport

    public init(transport: any PageHTTPFetchTransport = EphemeralSingleHopPageTransport()) {
        self.transport = transport
    }

    public func fetchAndSanitizeReference(
        initialURL: URL,
        maxPayloadBytes: Int = PageReferenceFetcher.defaultMaxPayloadBytes,
        timeoutSeconds: TimeInterval = PageReferenceFetcher.defaultTimeoutSeconds,
        maxRedirects: Int = PageReferenceFetcher.defaultMaxRedirects,
        maxExcerptCharacters: Int = PageReferenceFetcher.defaultMaxExcerptCharacters,
        now: Date = Date()
    ) async throws -> SanitizedPageReferenceSnapshot {
        if let reason = Self.validatePublicHTTPSURL(initialURL) {
            throw PageReferenceError.rejectedBySSRFGuard(reason: reason)
        }

        var currentURL = initialURL
        var redirectCount = 0

        while true {
            let response = try await transport.fetchSingleHop(
                url: currentURL,
                timeoutSeconds: timeoutSeconds,
                maxBytes: maxPayloadBytes
            )
            if response.bodyData.count > maxPayloadBytes {
                throw PageReferenceError.payloadExceedsMaximumBytes(limitBytes: maxPayloadBytes)
            }

            if (300...399).contains(response.statusCode),
               let locationHeader = response.headers.first(where: { $0.key.lowercased() == "location" })?.value {
                redirectCount += 1
                if redirectCount > maxRedirects {
                    throw PageReferenceError.tooManyRedirects(limit: maxRedirects)
                }
                guard let resolvedRedirect = URL(string: locationHeader, relativeTo: currentURL)?.absoluteURL else {
                    throw PageReferenceError.redirectTargetRejectedBySSRFGuard(
                        redirectURL: locationHeader,
                        reason: "Malformed redirect Location header."
                    )
                }
                if let unsafeRedirectReason = Self.validatePublicHTTPSURL(resolvedRedirect) {
                    throw PageReferenceError.redirectTargetRejectedBySSRFGuard(
                        redirectURL: resolvedRedirect.absoluteString,
                        reason: unsafeRedirectReason
                    )
                }
                currentURL = resolvedRedirect
                continue
            }

            guard (200...299).contains(response.statusCode) else {
                throw PageReferenceError.httpError(statusCode: response.statusCode)
            }

            guard let rawString = String(data: response.bodyData, encoding: .utf8) ??
                                  String(data: response.bodyData, encoding: .isoLatin1) else {
                throw PageReferenceError.undecodableTextPayload
            }

            let fetchedUTC = FilenameSanitizer.iso8601UTC(now)
            let (cleanText, strippedImages) = Self.sanitizeRawWebContent(
                rawString,
                maxCharacters: maxExcerptCharacters
            )
            let wrapped = """
            <untrusted_reference url="\(currentURL.absoluteString)" fetched_utc="\(fetchedUTC)">
            \(cleanText)
            </untrusted_reference>
            """
            return SanitizedPageReferenceSnapshot(
                finalURL: currentURL,
                fetchedUTC: fetchedUTC,
                plainExcerptText: cleanText,
                wrappedUntrustedBlock: wrapped,
                strippedRemoteImageCount: strippedImages
            )
        }
    }

    // MARK: - Strict Public HTTPS & Private-IP SSRF Validator

    /// Returns `nil` when `url` is a safe public `https://` URL, or a rejection reason string when unsafe.
    public static func validatePublicHTTPSURL(_ url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return "Malformed URL."
        }
        guard components.scheme?.lowercased() == "https" else {
            return "Only https:// URLs are permitted."
        }
        if components.user != nil || components.password != nil {
            return "Embedded URL credentials are refused."
        }
        guard let rawHost = components.host?.lowercased(), !rawHost.isEmpty else {
            return "Missing URL host."
        }

        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost

        if host == "localhost" ||
           host.hasSuffix(".localhost") ||
           host.hasSuffix(".local") ||
           host.hasSuffix(".internal") ||
           host == "metadata.google.internal" {
            return "Loopback, local-service, and cloud-metadata hosts are refused."
        }

        // Block single-integer or hex IPv4 obfuscations (e.g. `https://2130706433` or `https://0x7f000001`).
        if host.allSatisfy(\.isNumber) || host.hasPrefix("0x") {
            return "Numeric/hex IP host encodings are refused."
        }

        // IPv6 loopback, unspecified, link-local, ULA, and IPv4-mapped private addresses.
        if host.contains(":") {
            if host == "::1" || host == "0:0:0:0:0:0:0:1" || host == "::" ||
               host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
                return "Private, loopback, or link-local IPv6 hosts are refused."
            }
            if host.hasPrefix("::ffff:") {
                let mappedIPv4 = String(host.dropFirst("::ffff:".count))
                if isPrivateOrReservedIPv4(mappedIPv4) {
                    return "IPv4-mapped private or loopback IPv6 hosts are refused."
                }
            }
        }

        if isPrivateOrReservedIPv4(host) {
            return "Loopback, link-local, private RFC 1918, CGNAT, or reserved IPv4 hosts are refused."
        }

        return nil
    }

    private static func isPrivateOrReservedIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
              let a = Int(parts[0]),
              let b = Int(parts[1]),
              let c = Int(parts[2]),
              let d = Int(parts[3]),
              (0...255).contains(a),
              (0...255).contains(b),
              (0...255).contains(c),
              (0...255).contains(d) else {
            return false
        }
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true }
        if a >= 224 { return true }
        return false
    }

    // MARK: - HTML & Remote-Markdown-Image Sanitization

    /// Strips active HTML blocks/tags and neutralizes remote Markdown images (`![alt](http...)`) so external beacons never auto-load.
    public static func sanitizeRawWebContent(
        _ raw: String,
        maxCharacters: Int = defaultMaxExcerptCharacters
    ) -> (sanitizedText: String, strippedRemoteImageCount: Int) {
        var working = raw
        var strippedImages = 0

        // 1. Strip `<script>`, `<style>`, `<iframe>`, `<object>`, `<noscript>`, `<svg>`, and `<img>` elements.
        let blockPatterns = [
            #"<script\b[^>]*>[\s\S]*?</script>"#,
            #"<style\b[^>]*>[\s\S]*?</style>"#,
            #"<iframe\b[^>]*>[\s\S]*?</iframe>"#,
            #"<object\b[^>]*>[\s\S]*?</object>"#,
            #"<noscript\b[^>]*>[\s\S]*?</noscript>"#,
            #"<svg\b[^>]*>[\s\S]*?</svg>"#,
            #"<!--[\s\S]*?-->"#
        ]
        for pat in blockPatterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                let range = NSRange(working.startIndex..<working.endIndex, in: working)
                working = regex.stringByReplacingMatches(in: working, range: range, withTemplate: " ")
            }
        }

        if let imgTagRegex = try? NSRegularExpression(pattern: #"<img\b[^>]*>"#, options: [.caseInsensitive]) {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            strippedImages += imgTagRegex.numberOfMatches(in: working, range: range)
            working = imgTagRegex.stringByReplacingMatches(in: working, range: range, withTemplate: " [Remote image omitted] ")
        }

        // 2. Neutralize Markdown remote images `![alt](https://...)` / `![alt](http://...)`.
        if let mdImgRegex = try? NSRegularExpression(
            pattern: #"!\[([^\]]*)\]\(\s*https?://[^)]+\)"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            strippedImages += mdImgRegex.numberOfMatches(in: working, range: range)
            working = mdImgRegex.stringByReplacingMatches(
                in: working,
                range: range,
                withTemplate: "[Remote image omitted: $1]"
            )
        }

        // 3. Convert block breaks to newlines, then strip remaining HTML tags.
        if let brRegex = try? NSRegularExpression(pattern: #"</?(?:p|div|br|li|h[1-6]|tr)\b[^>]*>"#, options: [.caseInsensitive]) {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = brRegex.stringByReplacingMatches(in: working, range: range, withTemplate: "\n")
        }
        if let tagRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#, options: []) {
            let range = NSRange(working.startIndex..<working.endIndex, in: working)
            working = tagRegex.stringByReplacingMatches(in: working, range: range, withTemplate: " ")
        }

        // 4. Decode basic HTML entities and collapse excessive whitespace.
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'")
        ]
        for (entity, replacement) in entities {
            working = working.replacingOccurrences(of: entity, with: replacement)
        }

        let cleanedLines = working
            .components(separatedBy: .newlines)
            .map { line in
                line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
            .filter { !$0.isEmpty }
        var normalized = cleanedLines.joined(separator: "\n")

        if normalized.count > maxCharacters {
            let endIdx = normalized.index(normalized.startIndex, offsetBy: maxCharacters)
            normalized = String(normalized[..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return (normalized, strippedImages)
    }
}
