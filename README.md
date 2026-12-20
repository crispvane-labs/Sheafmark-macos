# Sheafmark

**Markdown Notes & Multi-AI Chat for macOS** (`Swift 6` | `SwiftUI` + `AppKit` | `macOS 15.0+` | `Mac App Store App Sandbox`)

Sheafmark is a single-window, pure-text macOS desktop workspace over a user-owned folder of plain Markdown (`.md`) notes and nested project directories.

## Core Architecture (`v3.1` Baseline)

- **Single-Window Native macOS Workspace & Monochrome Light/Dark Appearance:** Resizable 4-pane `NavigationSplitView` + 3-pane `HSplitView` over a user-selected vault directory (defaulting to `~/Documents/SheafmarkVault` via security-scoped bookmarks, switchable to iCloud Drive or local Google Drive for Desktop folders), where Folders Sidebar, Notes & Search, Conversation, and Inspector can each be folded or expanded independently. Includes a top-level **Settings** menu on the same menu bar row as **Help** (with all menus on the `Help` row sorted alphabetically: `Edit`, `File`, `Help`, `Settings`, `View`, `Window`) containing **Open Sheafmark Settings…** and **Switch Light/Dark modes** (**Auto mode**, **Light mode**, **Dark mode**), synchronized with **Settings > Appearance** and rendering high-contrast pure Black/White surfaces and crisp readability outlines while preserving native macOS blue interactive accents.
- **User-Configurable Shortcut Keys (Unassigned Vanilla Default) & Alphabetical `Help > Shortcut Keys` Guide:** Vanilla installation / first startup assigns **no shortcut keys by default** across all app elements (`AppShortcutPreferences.vanillaDefault`). Users can assign, reassign (with live conflict detection), or clear shortcut keys for every element across all parts of the app in **Settings > Shortcut Keys**, and view the live alphabetically sorted (`A–Z`) list of all app elements and shortcuts in **Help > Shortcut Keys**.
- **Boolean & Tag/Untagged Master Search:** Strict 4-rule CommonMark plain-text `#tag` (+ read-only YAML `tags:`) extractor and volatile-memory recursive-descent Boolean AST supporting `has:tag`, `-has:tag` / `is:untagged`, `tag:<name>` (`tag:prefix*`), `AND`, `OR`/`|`, `-`/`NOT`, `"exact phrase"`, `( )`, `prefix*`, `AROUND(N)`, `intitle:`/`inheader:`, `filename:`/`inpath:`, `after:`/`before:`, `is:pinned`, and `is:private`, documented offline in `Help > Features and Usage guide`.
- **Zero Bundled Keys & Zero Developer Servers:** Ships with zero preset external API keys and operates zero backend servers. User-supplied keys reside strictly in the local macOS Data-Protection Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, non-synchronizable, updated in place without delete-before-add).
- **Per-Turn Atomic Persistence & Live Finder Auto-Learning (`VaultActor` + `VaultFolderMonitor`):** Writes every turn atomically (`pending_response: true` before opening any network socket), enforces symlink-resolved vault containment, monitors the Vault Finder folder for newly added or edited `.md` files with re-entrancy-safe queue guards, and performs `size + mtime`-first scans that tolerate individual unreadable files without mass-downloading cloud-only stubs.
- **Unified `EgressGate`, Inherited `Cloud-Private` Seals & Cross-AI Hardened Defenses:** Enforces inherited `cloud_private: true` folder sealing across search, AI memories, cloud classification, and Deep Research checkpoints (with fail-closed frontmatter parsing for CRLF/BOM/truthy variants), Guideline `5.1.2(i)` per-host consent (awaited prior to dispatch, with Settings revocation), no-redirect provider HTTPS transport with destination-bound classification approvals and byte-level IPv4/IPv6 SSRF validation, `<untrusted_vault_context>` / `<untrusted_reference>` prompt-injection barriers, non-HTTPS Markdown link demotion, best-effort outbound PII/health/financial redaction + `Review Send` preview, offline pre-send Crisis Card (`000` / Lifeline `13 11 14`), dated Model-ID cost confirmation & monthly `AUD` spending ceiling, and a strict free-model hard-stop (never failing over automatically to paid models).
- **Sentence-First 4-Tier AI Memories & Local Index:** Canonical Markdown (`.md`) files added or edited in the Vault Finder folder are auto-learned into a container-isolated SQLite `FTS5` (`unicode61` + `trigram`) search index and analysed, categorised, grouped, sorted, and remembered at first touchpoint starting at the **sentence level** using a strict 4-tier context fallback hierarchy (`Tier 1: Encapsulated Paragraph` -> `Tier 2: Surrounding Paragraphs` -> `Tier 3: Entire Note` -> `Tier 4: Entire Dataset / Knowledge Base`), routed through `EgressGate` for opted-in cloud models (or strictly local for `cloud_private: true` folders). Generates a grouped Markdown overview (`AI memories/ai_memories_index.md`, with optional RFC 4180 CSV exports `ai_memories_catalog.csv` and `ai_memories_sentences.csv`) supporting `LCC`, `DECIMAL_1876_PD`, and `ANZSRC_2020_CCBY4`.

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
./scripts/package_dmg.sh 0.7.0
```

## Governance

- [PRIVACY.md](./PRIVACY.md)
- [SECURITY.md](./SECURITY.md)
- [TRADEMARK_NOTICE.md](./TRADEMARK_NOTICE.md)
- [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)
- [LICENSE](./LICENSE)

## Official Website & Legal Documentation

- **Official Website:** [https://www.crispvanelabs.com/](https://www.crispvanelabs.com/)
- **Privacy Policy:** [https://www.crispvanelabs.com/sheafmark-privacy](https://www.crispvanelabs.com/sheafmark-privacy)
