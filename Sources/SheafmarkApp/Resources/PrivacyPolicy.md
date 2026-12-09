# Privacy Policy — Sheafmark

**Effective Date:** 2026-12-09  
**Publisher:** Sheafmark Contributors

## 1. Zero-Server Local-First Architecture
Sheafmark operates locally on your Mac. The developer operates no backend server and does not collect, store, sell, or receive your personal data, Personal Identifying Information (PII), Markdown notes, prompts, search index data, API keys, analytics, advertising identifiers, or third-party crash telemetry.

## 2. Data Stored Locally on Your Mac
- **Plain Markdown Vault:** Your canonical notes, AI memory files, project folders, and disposable Markdown overview (`AI memories/ai_memories_index.md`, plus optional CSV export) remain plain text files inside the local folder you choose via macOS `NSOpenPanel` (such as `~/Documents/SheafmarkVault`, iCloud Drive, or a local cloud-synced folder). Protection at rest relies on macOS FileVault and your chosen storage provider; enabling macOS FileVault is recommended.
- **Container Search Index:** A disposable SQLite search index is stored locally inside Sheafmark's macOS App Sandbox container and can be deleted or rebuilt at any time.
- **macOS Keychain:** Any API keys you enter are stored exclusively in your Mac's local Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) and are never written to your Markdown vault.

## 3. User-Authorized Third-Party AI Requests, Consent & Redaction
- **Explicit Per-Host Consent:** Nothing leaves your Mac unless you select an external AI endpoint and grant explicit permission for that host. You may withdraw permission for any host at any time in Settings, and you may mark any project folder `Cloud-Private` so its contents are excluded from all external requests.
- **Best-Effort Pre-Send Redaction:** Before sending text to an external AI host, Sheafmark applies local pattern and named-entity redaction for common personal, medical, and financial identifiers, and provides a pre-send review screen. Pattern matching is best-effort: it cannot inspect images or scanned PDFs and cannot guarantee complete de-identification.
- **Deleting Notes & External Copies:** Using `File > Delete Note…` moves the local Markdown file to the macOS Trash and removes its local search index and derived catalogue rows. Local deletion cannot erase data previously transmitted to your chosen external AI provider, cloud-drive version history, or Time Machine backups.

## 4. Automated Decision-Making & AI Transparency
- Sheafmark collects no personal data on developer servers and performs no server-side automated decision-making affecting individual rights or interests.
- Within the app, direct AI model responses and provider-returned web sources are clearly labelled. Sheafmark is a personal writing and notes workspace and does not provide medical, legal, or financial advice.

## 5. Statutory Consumer Guarantees
Nothing in this Privacy Policy excludes, restricts, or modifies any non-excludable consumer guarantee or statutory right under the Australian Consumer Law or other applicable law.

## 6. Contact & Updates
For privacy questions or concerns, use `Help > Report a Concern` or the official support channel listed on the App Store product page. Material updates will be published with an updated Effective Date.
