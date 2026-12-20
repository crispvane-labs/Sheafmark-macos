# Sheafmark — Mac App Store Metadata & App Review Notes Pack (`v0.7.0`)

> **Zero-PII Submission Template:** This repository-tracked pack contains zero personal contact details, zero Apple IDs/Team IDs, zero API keys, and zero third-party trademarks. Fill in your verified public Support URL, live `200 OK` hosted Privacy Policy URL, and any optional capped reviewer test-endpoint notes directly inside **App Store Connect** prior to human submission.

---

## 1. App Information & Store Listing Copy

| Field | Value / Character Budget |
| :--- | :--- |
| **App Name** (`<= 30` chars) | `Sheafmark` (`9` chars) |
| **Subtitle** (`<= 30` chars) | `Markdown Notes & Multi-AI Chat` (`30` chars) |
| **Bundle Identifier** | `au.com.sheafmark.macos` |
| **Primary Category** | `Productivity` (`public.app-category.productivity`) |
| **Secondary Category** | `Reference` |
| **Minimum OS** | `macOS 15.0+` |
| **App Sandbox** | Enabled (`app-sandbox`, `network.client`, `files.user-selected.read-write`, `files.bookmarks.app-scope` only) |
| **Monetization Model** | Paid upfront or Free download (zero in-app purchases, zero developer subscriptions, zero external payment links — Apple Guideline `3.1.1`) |

### Promotional Text (`148 / 170` chars)

```text
Pure-text Markdown notes, instant Boolean search, and privacy-first multi-AI chat in one calm macOS window—zero developer servers and zero accounts.
```

### Keywords (`95 / 100` chars — zero third-party trademarks)

```text
markdown,notes,writing,research,boolean search,local,privacy,vault,plain text,knowledge,ai,chat
```

### Full Description (Neutral *Writing & Research* Positioning)

```text
Sheafmark is a calm, single-window macOS workspace for plain Markdown (.md) notes, structured project folders, and user-controlled AI assistance—built local-first so your writing always stays in ordinary files you own.

OWN YOUR NOTES IN PLAIN MARKDOWN
• Works directly over any local folder you choose (such as ~/Documents/SheafmarkVault, iCloud Drive, or a synced folder) using macOS security-scoped access.
• Every conversation turn saves atomically as plain Markdown with readable YAML frontmatter—no proprietary database lock-in, no developer accounts, and no developer servers.
• Monitors your chosen vault folder for newly added or edited Markdown notes and keeps a disposable local SQLite FTS5 search index inside the macOS App Sandbox container.

CALM SINGLE-WINDOW LAYOUT WITH FOLDABLE SPACES
• Four-pane native macOS layout with independent foldable spaces for Notes & Search, Conversation, and Scoped Inspector, plus keyboard shortcuts for distraction-free writing.
• Organise long-running writing and research projects with scoped instructions (Pinned, Project Folder, and Chat) and optional library classification catalogues (Library of Congress Classification, 1876 Public-Domain Decimal, and ANZSRC 2020 under CC BY 4.0).

INSTANT BOOLEAN & TAG MASTER SEARCH
• Full Boolean search across your vault with AND, OR, NOT/-, exact phrases, prefix wildcards, proximity AROUND(N), intitle:/inheader:, filename:/inpath:, after:/before:, is:pinned, is:private, has:tag, is:untagged, and tag:<name>—documented right inside the offline Help menu.

PRIVACY-FIRST BY DESIGN
• Zero Developer Servers & Zero Telemetry: Sheafmark collects no personal data, notes, prompts, analytics, crash logs, or advertising identifiers.
• Explicit Per-Host Consent: Nothing leaves your Mac unless you choose an external AI endpoint and grant permission for that host. Revoke any host permission at any time in Settings.
• Cloud-Private Folder Protection: Mark any project folder Cloud-Private to block its contents from all external AI requests.
• Pre-Send Review & Best-Effort Redaction: Review outbound payloads before sending with local pattern and named-entity redaction for common personal, health, and financial identifiers, plus upfront cost warnings and monthly spending ceilings.
• Local Keychain Storage: Any user-supplied endpoint credentials remain strictly in your Mac's local Keychain and are never written to your Markdown vault.

ACCESSIBLE & NATIVE TO MACOS
• Built with Swift 6, SwiftUI, and AppKit for macOS 15+, supporting full keyboard navigation, macOS VoiceOver labels, Light/Dark Appearance, Increase Contrast, and Reduce Motion.

GENERAL WRITING & RESEARCH NOTICE
Sheafmark is a personal writing, research, and note-taking workspace. It does not provide medical, legal, or financial advice. AI outputs are clearly labelled and should be verified independently. Nothing in this description limits any non-excludable statutory consumer guarantee under applicable law.
```

### What's New in Version `0.7.0`

```text
Release 0.7.0 of Sheafmark for macOS:
• Single-window local Markdown vault with atomic per-turn saving, foldable workspace panes, and Dock/Window reopen support.
• Sentence-first 4-tier AI memories across LCC (Default), 1876 Decimal, and ANZSRC 2020 (CC BY 4.0) with optional RFC 4180 CSV export.
• High-contrast Black/White + Blue monochrome Light & Dark modes, alphabetical top-level menu bar, and customizable Shortcut Keys (unassigned by default on fresh install).
• Fast container-isolated SQLite FTS5 Boolean & tag search, scoped Custom Instructions (Pinned, Project, Chat), and Deep Research synthesis.
• Privacy-first egress controls: Cloud-Private folder inheritance, Guideline 5.1.2(i) per-host consent, pre-send PII redaction review, upfront cost confirmation, and local macOS Keychain storage.
```

---

## 2. App Store Connect Privacy & Manifest Parity

Confirm App Store Connect **App Privacy** answers match `Sources/SheafmarkApp/Resources/PrivacyInfo.xcprivacy` exactly:

| Declaration | Setting | Backing Evidence |
| :--- | :--- | :--- |
| **Do you or your third-party partners collect data from this app?** | **No** (`Data Not Collected`) | `NSPrivacyCollectedDataTypes = []`, zero backend servers, zero analytics/crash SDKs |
| **App Tracking Transparency (`NSPrivacyTracking`)** | **No** (`false`) | `NSPrivacyTracking = false`, `NSPrivacyTrackingDomains = []` |
| **Required Reason API — File Timestamps** | `C617.1` | `NSPrivacyAccessedAPICategoryFileTimestamp` (vault file `mtime` indexing) |
| **Required Reason API — User Defaults** | `CA92.1` | `NSPrivacyAccessedAPICategoryUserDefaults` (workspace pane/appearance preferences; zero secrets) |
| **Third-Party AI Data Sharing (`Guideline 5.1.2(i)`)** | Explicit runtime per-host disclosure + opt-in consent + revocable in Settings | `EgressGate` + `HostConsentDisclosure` sheet prior to any outbound request |
| **Hosted Privacy Policy URL** | `https://www.crispvanelabs.com/sheafmark-privacy` (verify live `200 OK` prior to submission) | Byte-identical to `PRIVACY.md` and bundled in-app `PrivacyPolicy.md` |
| **Export Compliance (`Info.plist`)** | `ITSAppUsesNonExemptEncryption = false` | Standard OS HTTPS/TLS (`URLSession`) and macOS Keychain storage only |

---

## 3. 2026 Age Rating, AI Transparency & Regulatory Questionnaire Notes

Verify live App Store Connect questionnaire wording on submission day (`RELEASE_CHECKLIST.md` Section 2):

1. **Unfiltered AI / User-Supplied Endpoints:** Disclose that users may optionally connect external third-party AI endpoints via Settings; Sheafmark itself hosts no models, serves no social feed, and displays explicit AI-generated labels (`EU AI Act Art. 50`, `ai_generated` frontmatter).
2. **Age Rating & OS Declared Age Range (`Texas SB 2420` / `California AB 1043`):** Confirm current Apple age-rating guidance for general-purpose AI-capable productivity apps and verify zero-PII OS `DeclaredAgeBracket` handling requires no manual birthdate collection.
3. **Export Compliance (Encryption):** Answer accurately for standard OS HTTPS/TLS networking (`URLSession`) and macOS Keychain storage only (no proprietary or custom cryptographic algorithms).
4. **EU Digital Services Act (DSA) & EU Cyber Resilience Act (CRA):** Complete trader-status disclosure in App Store Connect if distributing in the EU; vulnerability intake policy (`24h`/`72h`) is documented in `SECURITY.md` with CycloneDX SBOM in `sbom.cyclonedx.json`.
5. **Non-Clinical / General Productivity Positioning:** Confirm screenshots (`docs/VISUAL_ASSETS_SPEC.md`) and copy depict *Writing & Research* notes only—no clinical diagnosis, treatment, legal advice, or financial advice workflows (TGA / FDA scope boundary).

---

## 4. App Store Connect — Private *App Review Information* Walkthrough Template

Paste and adapt the following into App Store Connect's private **Notes** field for Apple App Review (never put credentials or personal contacts in Git):

```text
Thank you for reviewing Sheafmark.

ARCHITECTURE & DESIGN NOTES
1. Single-Window Workspace & Reopen Support: Sheafmark is intentionally designed as a calm single-window macOS app (File > New Window is deliberately omitted). Closing the window with the red X and clicking the Dock icon or Window > Show Sheafmark cleanly reopens the single workspace window.
2. Zero Bundled API Keys & Zero Developer Servers (Guidelines 2.1 / 3.1.1): Sheafmark ships with zero bundled API keys and connects to no developer backend. All core Markdown note-taking, vault folder organisation, live folder indexing, Boolean search, sentence-first local AI memories, and offline Help features work immediately with zero network access or account sign-in.
3. Strict App Sandbox & Standard Encryption: Only app-sandbox, network.client, files.user-selected.read-write, and files.bookmarks.app-scope are requested, and ITSAppUsesNonExemptEncryption is set to false. No microphone, camera, contacts, calendars, location, Apple Events, or temporary-exception entitlements are used.
4. Vanilla Unassigned Shortcut Keys: Fresh installs intentionally assign zero shortcut keys by default to avoid keyboard conflicts; reviewers or users can inspect all app elements alphabetically in Help > Shortcut Keys and assign custom shortcuts in Settings > Shortcut Keys.

RECOMMENDED 3-MINUTE REVIEW WALKTHROUGH
1. Launch Sheafmark and select or create a local Vault folder (default ~/Documents/SheafmarkVault) via the standard macOS open panel.
2. Click File > New Conversation and + New Project Folder from the left sidebar, then toggle the top-right foldable pane buttons (or View menu) to inspect the responsive layout. Close the window with the red X and click the Dock icon (or Window > Show Sheafmark) to confirm clean single-window reopen.
3. Click into the Vault Search box to test local Boolean search operators (for example: has:tag, is:untagged, or "phrase") and open the offline Help sheets (100% key-free and formatted without raw Markdown).
4. Mark a project folder Cloud-Private in the right-hand Inspector and observe that external sending is blocked for notes inside that folder.
5. Open Review Send with synthetic text (e.g., an example email address) to verify local pre-send PII redaction preview and explicit per-host consent disclosure (Guideline 5.1.2(i)).
6. Open Settings > Open Sheafmark Settings… to inspect Appearance (Light/Dark monochrome modes), AI Models ordering, masked macOS Keychain API Keys (+), Shortcut Keys customization, per-host consent revocation, and transient diagnostics wiping.

[Optional — fill only in App Store Connect if supplying a capped demo endpoint for live cloud-send verification:
Demo endpoint host: <fill in App Store Connect only>
Temporary reviewer test key (capped & rotated post-review): <fill in App Store Connect only>]
```

---

## 5. Pre-Submission Cross-Checks (Human Sign-Off Required)

Before clicking **Submit for Review** manually in App Store Connect:

- [ ] Complete all 6 human/legal sign-offs in `RELEASE_CHECKLIST.md` Section 2.
- [ ] Complete hands-on VoiceOver, keyboard navigation, and `macOS 15` / `macOS 26` checks in `docs/ACCESSIBILITY_QA_RUNBOOK.md`.
- [ ] Capture and strip metadata from all 5 `16:10` screenshots per `docs/VISUAL_ASSETS_SPEC.md`.
- [ ] Publish and verify `200 OK` on the hosted static Privacy Policy page (`docs/PRIVACY_POLICY_STATIC_PAGE_DRAFT.html`).
- [ ] Run `swift test --scratch-path /tmp/sheafmark-swiftpm-build`, `python3 ./scripts/verify_rc_bundle.py`, and `./scripts/smoke_test_bundle.sh` with `0` errors.
