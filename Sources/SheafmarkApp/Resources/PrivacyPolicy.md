# Privacy Policy — Sheafmark

**Effective Date:** 2026-12-20  
**Application:** Sheafmark (`au.com.sheafmark.macos`)  
**Publisher:** Sheafmark Contributors

## 1. Zero-Server Local-First Architecture
Sheafmark operates locally on your Mac. The publisher operates no backend server and does not collect, store, sell, rent, or receive your personal data, Personal Identifying Information (PII), Markdown notes, chat prompts, search index data, API keys, usage analytics, advertising identifiers, or third-party crash telemetry.

In Apple's App Privacy manifest (`PrivacyInfo.xcprivacy`), Sheafmark declares `NSPrivacyTracking` as `false`, `NSPrivacyTrackingDomains` as empty, and `NSPrivacyCollectedDataTypes` as empty. Required-reason macOS API declarations are strictly limited to local file timestamps (`C617.1`) and local app preferences (`CA92.1`).

## 2. Data Stored Locally on Your Mac
- **Plain Markdown Vault:** Your canonical notes, AI memory files, project folders, research syntheses, and disposable Markdown overview (`AI memories/ai_memories_index.md`, plus optional RFC 4180 CSV export) remain plain text files inside the local folder you choose via macOS `NSOpenPanel` (such as `~/Documents/SheafmarkVault`, iCloud Drive, or a local cloud-synced folder). Protection at rest relies on macOS FileVault and your chosen storage provider; enabling macOS FileVault is recommended.
- **App Sandbox Container Index:** A disposable local SQLite search index and crash-safe research checkpoints are stored inside Sheafmark's macOS App Sandbox container and can be deleted or rebuilt at any time.
- **macOS Keychain:** Any third-party API keys you optionally enter are stored exclusively in your Mac's local Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, non-synchronizable, preferring the macOS Data-Protection Keychain) and are never written to your Markdown vault or synced by Sheafmark.
- **Transient Diagnostics:** Diagnostic events are scrubbed of credentials, personal identifiers, and local file paths, held in a bounded in-memory ring buffer, and can be wiped at any time in Settings.

## 3. User-Authorised Third-Party AI Requests, Consent & Redaction
- **Explicit Per-Host Consent & Inherited `Cloud-Private` Seals:** Nothing leaves your Mac unless you explicitly choose an external AI endpoint and grant per-host outbound permission in Sheafmark. You may withdraw permission for any host at any time in Settings, and you may mark any project folder `Cloud-Private` so its notes and nested subfolders are blocked from all external chat, AI memory, classification, and Deep Research requests.
- **Best-Effort Pre-Send Redaction:** Before sending text to an external AI host, Sheafmark applies local pattern and named-entity redaction for common personal, medical, and financial identifiers, and displays a pre-send `Review Send` preview. Local redaction is best-effort: it cannot inspect image or scanned PDF contents and cannot guarantee complete de-identification.
- **Direct HTTPS Transport:** When you authorise an external AI provider, your request travels directly from your Mac to that provider's endpoint over HTTPS using ephemeral, zero-cookie, no-redirect sessions. Handling of those prompts is governed by your direct agreement and privacy terms with that chosen provider.

## 4. Deleting Notes & Scope of Local Deletion
Using `File > Delete Note…` moves the selected local Markdown file to the macOS Trash, purges its local SQLite search index and derived catalogue rows, and flags any local Deep Research reports that cited the note. Local deletion cannot erase data previously transmitted to a third-party AI provider, cloud-drive version history, or Time Machine backups.

## 5. Automated Decision-Making (APP 1.7–1.9) & AI Transparency
In accordance with the Australian Privacy Act 1988 (including Australian Privacy Principles 1.7 to 1.9 effective 10 December 2026) and the EU AI Act (Article 50), Sheafmark collects no personal information on developer servers and performs no server-side automated decision-making that could reasonably be expected to significantly affect individual rights or interests.

Within the app, direct AI model responses and provider-returned web sources are clearly labelled in the interface and recorded with `ai_generated` metadata in Markdown frontmatter. Sheafmark is a general writing and research workspace and does not provide medical, legal, or financial advice.

## 6. Children's Privacy & Operating System Age Signals
Sheafmark does not ask for, collect, or store dates of birth, identity documents, or children's personal information. Where supported by macOS, Sheafmark evaluates operating-system declared age-bracket signals strictly on-device without transmitting age data to external servers.

## 7. Statutory Consumer Guarantees & International Rights
Nothing in this Privacy Policy excludes, restricts, or modifies any non-excludable consumer guarantee or statutory right under the Australian Consumer Law, GDPR, UK GDPR, or other applicable privacy and consumer protection legislation. Because all note data remains solely on your device under your direct file-system control, you can access, export (plain Markdown and RFC 4180 CSV), or delete your data locally at any time.

## 8. Contact, Security Reporting & Policy Updates
For privacy questions or concerns, open `Help > Report a Concern` inside Sheafmark or contact the official support channel listed on the Mac App Store product page. Security vulnerabilities are handled under our 24-hour early-warning and 72-hour disclosure schedule documented in `SECURITY.md`. Material updates will be published on the hosted Privacy Policy page and reflected inside the app with an updated Effective Date.

## Official Website & Legal Documentation

- **Official Website:** [https://www.crispvanelabs.com/](https://www.crispvanelabs.com/)
- **Privacy Policy:** [https://www.crispvanelabs.com/sheafmark-privacy](https://www.crispvanelabs.com/sheafmark-privacy)
