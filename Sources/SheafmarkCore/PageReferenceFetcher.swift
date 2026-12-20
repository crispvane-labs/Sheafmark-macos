import Foundation
import Darwin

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

/// Refuses automatic HTTP redirect following. Shared by the page fetcher (every `Location` hop is re-validated by
/// `PageReferenceFetcher.validatePublicHTTPSURL`) and the provider wire client (a redirect must never forward the
/// redacted prompt or the API-key headers to a host the user did not consent to).
public final class NoAutoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    public override init() {
        super.init()
    }

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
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

        // Stream the body so an oversized (or endless) response is abandoned at the cap instead of being buffered whole.
        let (byteStream, response) = try await session.bytes(for: req)
        if response.expectedContentLength > Int64(maxBytes) {
            byteStream.task.cancel()
            throw PageReferenceError.payloadExceedsMaximumBytes(limitBytes: maxBytes)
        }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(Int(response.expectedContentLength))
        }
        for try await byte in byteStream {
            data.append(byte)
            if data.count > maxBytes {
                byteStream.task.cancel()
                throw PageReferenceError.payloadExceedsMaximumBytes(limitBytes: maxBytes)
            }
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
            <untrusted_reference url="\(UntrustedContentBarrier.escapeAttribute(currentURL.absoluteString))" fetched_utc="\(UntrustedContentBarrier.escapeAttribute(fetchedUTC))">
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

        var host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost
        // A fully-qualified trailing dot (`localhost.`, `127.0.0.1.`) resolves identically to the undotted name.
        while host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else {
            return "Missing URL host."
        }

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

        // IPv6 literals: parse to 16 bytes so every textual spelling of a loopback, link-local, unique-local,
        // multicast, IPv4-mapped/compatible, NAT64, or 6to4 address is classified (not just a few string prefixes).
        if host.contains(":") {
            if host.contains("%") {
                return "IPv6 zone identifiers are refused."
            }
            guard let bytes = parseIPv6Literal(host) else {
                return "Malformed IPv6 host literals are refused."
            }
            if let reason = classifyIPv6Bytes(bytes) {
                return reason
            }
            return nil
        }

        // IPv4 literals: Darwin's resolver accepts short (`127.1`, `127.0.1`), octal (`0177.0.0.1`), and hex (`0x7f.1`)
        // spellings, so anything that parses as an IPv4 address but is not a canonical dotted quad is refused outright.
        if let octets = parseLenientIPv4Literal(host) {
            let canonical = octets.map(String.init).joined(separator: ".")
            if canonical != host {
                return "Numeric/hex IP host encodings are refused."
            }
            if isPrivateOrReservedIPv4Octets(octets) {
                return "Loopback, link-local, private RFC 1918, CGNAT, or reserved IPv4 hosts are refused."
            }
        }

        return nil
    }

    private static func parseIPv6Literal(_ host: String) -> [UInt8]? {
        var address = in6_addr()
        guard host.withCString({ inet_pton(AF_INET6, $0, &address) }) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    /// Mirrors `inet_aton` so the validator sees an IPv4 literal exactly as the system resolver would.
    private static func parseLenientIPv4Literal(_ host: String) -> [Int]? {
        guard !host.isEmpty,
              host.unicodeScalars.allSatisfy({ $0.isASCII }),
              host.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == "x" || $0 == "X" }) else {
            return nil
        }
        var address = in_addr()
        guard host.withCString({ inet_aton($0, &address) }) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { $0.map(Int.init) }
    }

    private static func classifyIPv6Bytes(_ b: [UInt8]) -> String? {
        guard b.count == 16 else { return "Malformed IPv6 host literals are refused." }
        let privateReason = "Private, loopback, or link-local IPv6 hosts are refused."
        let mappedReason = "IPv4-mapped private or loopback IPv6 hosts are refused."

        if b.allSatisfy({ $0 == 0 }) { return privateReason }                           // ::
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return privateReason }     // ::1
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return privateReason }               // fe80::/10 link-local
        if b[0] == 0xfe && (b[1] & 0xc0) == 0xc0 { return privateReason }               // fec0::/10 site-local
        if (b[0] & 0xfe) == 0xfc { return privateReason }                               // fc00::/7 unique-local
        if b[0] == 0xff { return privateReason }                                        // ff00::/8 multicast

        func embeddedIPv4(_ start: Int) -> [Int] { b[start..<(start + 4)].map(Int.init) }

        // ::ffff:a.b.c.d (IPv4-mapped) and deprecated ::a.b.c.d (IPv4-compatible) forms.
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {
            return isPrivateOrReservedIPv4Octets(embeddedIPv4(12)) ? mappedReason : nil
        }
        if b[0..<12].allSatisfy({ $0 == 0 }) {
            return mappedReason
        }
        // 64:ff9b::/96 (NAT64) and 2002::/16 (6to4) embed an IPv4 destination.
        if b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b[4..<12].allSatisfy({ $0 == 0 }) {
            return isPrivateOrReservedIPv4Octets(embeddedIPv4(12)) ? mappedReason : nil
        }
        if b[0] == 0x20 && b[1] == 0x02 {
            return isPrivateOrReservedIPv4Octets(embeddedIPv4(2)) ? mappedReason : nil
        }
        return nil
    }

    private static func isPrivateOrReservedIPv4Octets(_ octets: [Int]) -> Bool {
        guard octets.count == 4 else { return true }
        let a = octets[0], b = octets[1], c = octets[2]
        if a == 0 || a == 10 || a == 127 { return true }
        if a == 169 && b == 254 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 192 && b == 0 && c == 0 { return true }
        if a == 198 && (18...19).contains(b) { return true }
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
        //    `&amp;` is decoded last so `&amp;lt;` stays literal `&lt;` instead of being double-decoded.
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&amp;", "&")
        ]
        for (entity, replacement) in entities {
            working = working.replacingOccurrences(of: entity, with: replacement)
        }
        //    Entity decoding runs after tag stripping, so an encoded `&lt;/untrusted_reference&gt;` would otherwise
        //    re-materialise as a real closing barrier tag inside the excerpt (prompt-injection breakout).
        working = UntrustedContentBarrier.neutralizeBody(working)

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
