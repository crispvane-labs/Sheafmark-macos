# Security Policy — Sheafmark

## Supported Versions
Security updates are provided for the latest published release of Sheafmark.

## Reporting a Vulnerability (Coordinated Disclosure)
Please **do not** disclose security vulnerabilities in public issues or public store reviews.

1. Report vulnerabilities privately via **GitHub Private Vulnerability Reporting** (`Security` -> `Advisories` -> `Report a vulnerability`) on the official project repository.
2. Include the affected version, macOS version, minimal reproduction steps, and potential security impact.

## Response & EU CRA Incident Timelines
- **Acknowledgement:** Within 24 hours for actively exploited or critical vulnerabilities (supporting EU Cyber Resilience Act Article 14 early-warning timelines) and within 72 hours for standard reports.
- **Remediation:** Confirmed vulnerabilities are patched on a priority track, verified for zero regressions and zero PII leakage, and shipped with updated SBOM metadata.

## Defense-in-Depth Controls (`v0.7.0`)
- **Fail-Closed `Cloud-Private` Isolation:** Ancestor `_project.md` seals propagate into the SQLite index across retrieval, sentence-level AI memories, background classification, and Deep Research resume checks; non-canonical truthy `cloud_private` values, CRLF/BOM frontmatter, and unreadable `_project.md` files fail closed.
- **Transport, SSRF & Credential Hardening:** Provider HTTPS sessions refuse automatic 3xx redirects, re-validate public HTTPS destinations via byte-level IPv4/IPv6 classification (`inet_aton` / `inet_pton`), stream-cap response bodies, bind classification approvals to destination host and model ID, sanitize Gemini URL model IDs, and store optional user API keys in the non-synchronizable macOS Data-Protection Keychain using update-in-place semantics.
- **Injection, Link & Vault Containment:** Untrusted vault passages, attachments, sentence batches, and fetched page excerpts are escaped against prompt-delimiter and attribute breakouts; rendered Markdown demotes non-`https` and credential-bearing links to inert text; `VaultActor` enforces symlink-resolved containment inside the chosen vault root; and CSV exports apply OWASP formula-injection escaping across all metadata cells.
