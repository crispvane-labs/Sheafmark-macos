# Sheafmark

**Markdown Notes & Multi-AI Chat for macOS** (`Swift 6` | `SwiftUI` + `AppKit` | `macOS 15.0+` | `Mac App Store App Sandbox`)

Sheafmark is a single-window, pure-text macOS desktop workspace over a user-owned folder of plain Markdown (`.md`) notes and nested project directories.

## Core Architecture (`v3.1` Baseline)

- **Single-Window Native macOS Workspace:** Resizable 4-pane `NavigationSplitView` + 3-pane `HSplitView` over a user-selected vault directory (defaulting to `~/Documents/SheafmarkVault` via security-scoped bookmarks, switchable to iCloud Drive or local Google Drive for Desktop folders), where Folders Sidebar, Notes & Search (`⌥⌘1`), Conversation (`⌥⌘2`), and Inspector (`⌥⌘3`) can each be folded or expanded independently (`⌥⌘0` expands all).
- **Boolean & Tag/Untagged Master Search (`⌘⇧F`):** Strict 4-rule CommonMark plain-text `#tag` (+ read-only YAML `tags:`) extractor and volatile-memory recursive-descent Boolean AST supporting `has:tag`, `-has:tag` / `is:untagged`, `tag:<name>` (`tag:prefix*`), `AND`, `OR`/`|`, `-`/`NOT`, `"exact phrase"`, `( )`, `prefix*`, `AROUND(N)`, `intitle:`/`inheader:`, `filename:`/`inpath:`, `after:`/`before:`, `is:pinned`, and `is:private`, documented offline in `Help > Search Operators & Commands Reference` and `Help > Insert Search Operator`.
- **Zero Bundled Keys & Zero Developer Servers:** Ships with zero preset external API keys and operates zero backend servers. User-supplied keys reside strictly in the local macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **Per-Turn Atomic Persistence & Live Finder Auto-Learning (`VaultActor` + `VaultFolderMonitor`):** Writes every turn atomically (`pending_response: true` before opening any network socket), monitors the Vault Finder folder for newly added or edited `.md` files, and performs `size + mtime`-first scans without mass-downloading cloud-only stubs.
- **Unified `EgressGate` & Live Safety Gates:** Enforces `cloud_private: true` folder exclusion, Guideline `5.1.2(i)` per-host consent (with Settings revocation), universal outbound PII/health/financial redaction + `Review Send` preview, offline pre-send Crisis Card (`000` / Lifeline `13 11 14`), dated Model-ID cost confirmation & monthly `AUD` spending ceiling, and a strict free-model hard-stop (never failing over automatically to paid models).
- **Markdown-First AI Memories & Local Index:** Canonical Markdown (`.md`) files added or edited in the Vault Finder folder are auto-learned into a container-isolated SQLite `FTS5` (`unicode61` + `trigram`) search index, generating a disposable Markdown overview (`AI memories/ai_memories_index.md`, with optional on-demand RFC 4180 CSV export) supporting `LCC`, `DECIMAL_1876_PD`, and `ANZSRC_2020_CCBY4`.

## Building, Packaging & Verification (Clean Out-of-Tree Build)

```bash
# Run full Swift unit test suite out-of-tree
swift test --scratch-path /tmp/sheafmark-swiftpm-build

# Run Release-Candidate zero-PII, privacy manifest, entitlements, and SBOM audit
python3 ./scripts/verify_rc_bundle.py

# Build local ad-hoc Hardened Runtime + App Sandbox bundle & run 7-point smoke test
sh ./scripts/package_macos_app.sh
./scripts/smoke_test_bundle.sh

# Package verified local UDZO .dmg installer into Git-ignored dist/
./scripts/package_dmg.sh 0.5.0
```

## Governance

- [PRIVACY.md](./PRIVACY.md)
- [SECURITY.md](./SECURITY.md)
- [TRADEMARK_NOTICE.md](./TRADEMARK_NOTICE.md)
- [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)
- [LICENSE](./LICENSE)
