# Sheafmark

**Markdown Notes & Multi-AI Chat for macOS** (`Swift 6` | `SwiftUI` + `AppKit` | `macOS 15.0+` | `Mac App Store App Sandbox`)

Sheafmark is a single-window, pure-text macOS desktop workspace over a user-owned folder of plain Markdown (`.md`) notes and nested project directories.

## Core Architecture (`v3.1` Baseline)

- **Single-Window Native macOS Workspace:** Four-pane `NavigationSplitView` + `AppKit` outline tree over a user-selected vault directory (defaulting to `~/Documents/SheafmarkVault` via security-scoped bookmarks, switchable to iCloud Drive or local Google Drive for Desktop folders).
- **Zero Bundled Keys & Zero Developer Servers:** Ships with zero preset external API keys and operates zero backend servers. User-supplied keys reside strictly in the local macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **Per-Turn Atomic Persistence (`VaultActor`):** Writes every turn atomically (`pending_response: true` written before opening any network socket) and performs `size + mtime`-first external scans on launch, `Cmd+N`, and conversation selection without mass-downloading cloud-only stubs.
- **Unified `EgressGate`:** Enforces `cloud_private: true` folder exclusion, per-host explicit consent (Apple App Review Guideline `5.1.2(i)`), universal outbound PII/health/financial redaction, offline pre-send crisis support resources, a dated Model-ID price table with a monthly `AUD` spending ceiling, and a strict free-model hard-stop (never failing over automatically to paid models).
- **Markdown-First AI Memories & Local Index:** Canonical Markdown (`.md`) files added or edited in the Vault Finder folder are auto-learned into a container-isolated SQLite `FTS5` (`unicode61` + `trigram`) search index, generating a disposable Markdown overview (`AI memories/ai_memories_index.md`, with optional on-demand RFC 4180 CSV export) supporting `LCC`, `DECIMAL_1876_PD`, and `ANZSRC_2020_CCBY4`.

## Building & Testing (Clean Out-of-Tree Build)

```bash
swift test --scratch-path /tmp/sheafmark-swiftpm-build
```

## Governance

- [PRIVACY.md](./PRIVACY.md)
- [SECURITY.md](./SECURITY.md)
- [TRADEMARK_NOTICE.md](./TRADEMARK_NOTICE.md)
- [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)
- [LICENSE](./LICENSE)
