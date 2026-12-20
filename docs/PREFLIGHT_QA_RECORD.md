# Sheafmark — 3-Stage macOS Pre-Flight & Release QA Record (`v0.7.0`)

Use this structured, zero-PII evidence worksheet to track the 3-stage macOS test plan (Pre-Flight Clean Account → TestFlight Beta → Paid Independent Audit) and close **Sign-Off #6** in `RELEASE_CHECKLIST.md` before final human submission in App Store Connect.

> **Zero-PII Rule:** Do not paste real personal email addresses, Apple IDs, local OS usernames, API keys, or tester personally identifying information into this tracked repository file.

---

## Build Metadata

| Field | Value |
| :--- | :--- |
| **Application & Bundle ID** | `Sheafmark` (`au.com.sheafmark.macos`) |
| **Version / Build** | `0.7.0` (`7`) |
| **Git Commit / Tag Tested** | `________________` *(e.g. `v0.7.0-cross-ai-hardened`)* |
| **Automated XCTest Suite** | `[x] 69/69 Passed` (`swift test --scratch-path /tmp/sheafmark-swiftpm-build`) |
| **Automated RC & Smoke Checks** | `[x] PASS` (`verify_rc_bundle.py` `0` errors + `7/7` `smoke_test_bundle.sh`) |
| **Entitlements Minimised** | `[x] Verified` (`app-sandbox`, `network.client`, `files.user-selected.read-write`, `files.bookmarks.app-scope` only; `0` unused/forbidden keys; `ITSAppUsesNonExemptEncryption = false`) |

---

## Stage 1 — Pre-Flight Check (`$0`, Brand-New Clean macOS User Account)

Install and launch the **Release**, **App Sandbox–enabled** `Sheafmark.app` on a **brand-new clean macOS Standard user account** (catches missing defaults/caches, security-scoped bookmark prompts, and sandbox rejections):

| # | Clean-Account Pre-Flight Check | Expected Outcome | Result | Notes |
| :--- | :--- | :--- | :--- | :--- |
| **1.1** | **First Launch, App Icon & Dock Reopen** | Launches cleanly without crash or missing-file dialog; slate-indigo sheaf-and-ribbon icon renders crisply in Dock & menu switcher; opens single window (`>= 960 × 640`); closing via red `X` and clicking Dock or `Window > Show Sheafmark` reopens cleanly without duplicates. | `[ ] Pass` | |
| **1.2** | **Vault Selection, Switching & Persistence** | Selecting synthetic `~/Documents/SheafmarkQAVault` via `NSOpenPanel` succeeds; switching vaults resets prior state and retains security-scoped access; quitting and relaunching reopens the selected Vault automatically via security-scoped bookmark. | `[ ] Pass` | |
| **1.3** | **Sandbox Console Audit** | macOS `Console.app` shows zero unexpected `Sandbox: SheafmarkApp deny(...)` violations during note creation, folder creation, Boolean search, and Help viewing. | `[ ] Pass` | |
| **1.4** | **Single-Window, Alphabetical Menus & Key-Free Help** | `Edit`, `File`, `Help`, `Settings`, `View`, `Window` sit alphabetically on the `Help` row; `File` omits `New Window`; `Help` lists the 6 standardized items strictly `A–Z` below `Search Help`, never spawns duplicate windows, renders zero raw Markdown markers (`#`, `**`, `` ` ``, `---`), and contains zero API-key procurement or billing steps. | `[ ] Pass` | |
| **1.5** | **Vanilla Shortcuts, Appearance Modes & Boolean Search** | Vanilla install assigns zero default shortcuts; `Settings > Shortcut Keys` records and detects conflicts cleanly; `Settings → Switch Light/Dark modes` (`Auto mode` / `Light mode` / `Dark mode`) syncs with `Settings > Appearance`; `Vault Search` has no placeholder text and resolves `has:tag`, `is:untagged`, `tag:research*`, `"primary sources" AND intitle:essay`, and `is:private`. | `[ ] Pass` | |
| **1.6** | **Privacy & Safety Gates (`EgressGate`)** | Sealed `Cloud-Private` folder (and nested child notes) block outbound cloud chat, AI memory recall, classification, and Deep Research even when another folder is selected; `Review Send` redacts synthetic `@example.com` placeholder and shows Guideline `5.1.2(i)` host consent; offline Crisis Card displays `000` / Lifeline `13 11 14` with zero network traffic; `File > Delete Note…` moves only the target note to Trash. | `[ ] Pass` | |

### Sign-Off #6 — VoiceOver (`⌘F5`), Full Keyboard & Hardware Matrix (`docs/ACCESSIBILITY_QA_RUNBOOK.md`)

| Check | Scope | Result | Date (`YYYY-MM-DD`) |
| :--- | :--- | :--- | :--- |
| **Keyboard-Only 4-Pane Traversal** | Full `Tab` / arrow navigation across Sidebar, Search/List, Note/Composer, Inspector, and `Settings` with zero focus traps and clear focus rings (`>= 28 pt` controls). | `[ ] Pass` | |
| **VoiceOver (`⌘F5`) Screen Reader** | Meaningful labels/roles announced on sidebar items, blank search field, search notices, `Review Send`, offline Crisis Card, `Delete Note…`, and masked Keychain form in Settings. | `[ ] Pass` | |
| **Appearance & Accessibility Modes** | `Auto mode`, `Light mode`, `Dark mode`, **Increase Contrast** (`>= 4.5:1` body, `>= 3:1` controls), and **Reduce Motion** verified with zero clipping at `960 × 640`. | `[ ] Pass` | |
| **`macOS 15+` Fallback Verification** | Graceful messaging when Apple Intelligence / `FoundationModels` is unavailable; zero crashes and zero silent paid-cloud fallbacks. | `[ ] Pass` | |
| **`macOS 26` Apple Silicon `TN3193` Check** | `4,096`-token compact on-device envelope stays within budget on long notes with explicit truncation banner. | `[ ] Pass` | |

---

## Stage 2 — TestFlight Beta (`$0`, Volunteer Mac Testers)

| Milestone | Verification Target | Status | Date (`YYYY-MM-DD`) |
| :--- | :--- | :--- | :--- |
| **Hosted Static Privacy Policy Live** | Static page (`https://www.crispvanelabs.com/sheafmark-privacy`) returns HTTP `200 OK` and matches in-app `Help > Privacy & Security`. | `[x] Live 200 OK` | `2026-12-20` |
| **5 Retina Screenshots Sanitized** | Captured `2880×1800` / `2560×1600` opaque RGB PNGs verified `0` errors by `python3 scripts/prepare_store_screenshots.py --check-only`. | `[ ] Pending` | |
| **TestFlight Build Uploaded** | Release archive verified and uploaded to App Store Connect (Touch-ID-gated); Beta App Review approved. | `[ ] Pending` | |
| **Volunteer Mac Wave** | Small wave of volunteer Mac testers (trusted peers / `r/macapps` / `r/AlphaAndBetaUsers`) completed smoke run; all crashers fixed. | `[ ] Pending` | |

---

## Stage 3 — Paid Independent Audit (`~$100–$200`, 5 Mac Testers Under Private NDA)

| Milestone | Verification Target | Status | Date (`YYYY-MM-DD`) |
| :--- | :--- | :--- | :--- |
| **BetaTesting.com NDA Run Configured** | 5 independent Mac testers enrolled under private NDA installing strictly via the **TestFlight link**. | `[ ] Pending` | |
| **UX Walkthroughs & Bug Reports Triaged** | All 5 recorded UX walkthroughs and structured bug reports reviewed; P0/P1 defects resolved and re-verified on TestFlight. | `[ ] Pending` | |
| **Final Pre-Submission Gate** | All 6 `RELEASE_CHECKLIST.md` Section 2 sign-offs complete; synthetic `~/Documents/SheafmarkQAVault` deleted; ready for manual human click on **Submit for Review** in App Store Connect. | `[ ] Pending` | |

---

## Defect & Resolution Log

| ID | Stage (`1`/`2`/`3`) | Severity (`P0`–`P3`) | Summary (Zero-PII) | Fix Commit SHA | Verified |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `XAI-01` | `1` (Cross-AI Audit) | `P0` / `P1` | Closed 3-auditor Cross-AI findings: inherited `Cloud-Private` index sealing, fail-closed CRLF/BOM frontmatter parsing, Deep Research checkpoint privacy/review guards, no-redirect provider HTTPS + SSRF byte classification, prompt-injection barriers, non-HTTPS Markdown link demotion, Data-Protection Keychain update-in-place, symlink vault containment, idempotent index export, OWASP CSV escaping, folder-monitor re-entrancy, and vault-switch/consent-restore hardening. | `local-rc-hardened` | `[x]` |
