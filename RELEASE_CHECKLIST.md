# Sheafmark — Release-Candidate & Pre-Submission Sign-Off Checklist (`v0.7.0` Baseline)

Execute `python3 ./scripts/verify_rc_bundle.py` and `swift test --scratch-path /tmp/sheafmark-swiftpm-build` before signing off on any external repository push or App Store Connect upload.

---

## 1. Automated Technical & Zero-PII Gates (Verified by `scripts/verify_rc_bundle.py`)

- [x] **Zero-PII Repository & History:** Neutral contributor identity (`Sheafmark Contributors <contributors@users.noreply.github.com>`), active `.githooks/pre-commit`, zero personal names/emails/OS paths/secrets across all files and commits (`0` errors, `0` warnings).
- [x] **Strict Mac App Store `App Sandbox`:** `Sheafmark.entitlements` declares `app-sandbox`, `network.client`, `files.user-selected.read-write`, and `files.bookmarks.app-scope` only—zero microphone, camera, contacts, location, calendars, Apple Events, or temporary-exception entitlements, and zero `stdio` subprocess execution.
- [x] **Signed Privacy Manifest (`PrivacyInfo.xcprivacy`), Export Compliance & Policy Parity:** `NSPrivacyTracking = false`, empty `NSPrivacyTrackingDomains` and `NSPrivacyCollectedDataTypes`, required-reason codes `C617.1` (`FileTimestamp`) and `CA92.1` (`UserDefaults`), `ITSAppUsesNonExemptEncryption = false` in `Info.plist`, and byte-identical parity between `PRIVACY.md` and bundled `PrivacyPolicy.md`.
- [x] **Single-Window "Invisible Window" Reopen Support:** Closing the main window via red `X` cleanly reopens via both Dock icon click (`applicationShouldHandleReopen(_:hasVisibleWindows:)`) and `Window > Show Sheafmark` without spawning duplicate windows.
- [x] **`100%` API-Key-Free In-App User Guide:** `HelpHowToUse.md` contains zero API-key procurement, developer-console, or billing instructions (Apple App Review Guideline `3.1.1`).
- [x] **Apple `TN3193` `4,096`-Token On-Device Safety:** `TN3193TokenBudget`, `ContextAssembler` (`<= 4,000`-token compact envelope), `CatalogClassifierActor` (`<= 2,500`-token head/tail sampler), and `DeepResearchActor` (`<= 2,200 + 600` stateless micro-batches) pass automated torture tests.
- [x] **Unified `EgressGate` & Free-Model Hard-Stop:** `cloud_private: true` inheritance block, Guideline `5.1.2(i)` per-host consent, always-on PII/Luhn redaction + pre-send review preview, offline pre-send Crisis Card (`000` / Lifeline `13 11 14`), dated Model-ID cost guard & monthly `AUD` ceiling, and immediate stop on free-model `429`/`503` without ever calling a paid model.
- [x] **EU Cyber Resilience Act (Article 14) & EU AI Act (Article 50):** `SECURITY.md` (`24h` early-warning / `72h` incident intake via GitHub Private Vulnerability Reporting), `sbom.cyclonedx.json` (`MIT` + `CC-BY-4.0`), in-app AI interaction notice, and `ai_generated` Markdown frontmatter.
- [x] **Zero-Prompt Redacted Diagnostics:** `RedactedDiagnosticsLoggerActor` strips credentials, PII, and local paths and supports transient memory wiping.
- [x] **3-Auditor Cross-AI Security & Concurrency Hardening (`69/69` Swift 6 XCTests):** Closed inherited `Cloud-Private` index sealing, fail-closed frontmatter parsing (CRLF/BOM/truthy variants), Deep Research checkpoint privacy/review guards, no-redirect provider HTTPS transport with destination-bound approvals, byte-level IPv4/IPv6 SSRF validation, `<untrusted_vault_context>` / `<untrusted_reference>` delimiter barriers, non-HTTPS Markdown link demotion, Data-Protection Keychain update-in-place storage, symlink vault containment, idempotent derived index export, OWASP CSV formula escaping, and folder-monitor queue re-entrancy safety.

---

## 2. Mandatory Human & Legal Sign-Offs Before TestFlight / Mac App Store Submission

| # | Sign-Off Domain | Required Pre-Submission Verification | Owner Sign-Off |
| :--- | :--- | :--- | :--- |
| **1** | **Australian Privacy Act (incl. `10 Dec 2026` APP 1.7–1.9 ADM) & GDPR** | Written legal review confirming APP-entity / GDPR-controller positioning for a zero-server local Mac app and approving hosted + in-app `PRIVACY.md` text and Australian Consumer Law statutory-guarantee preservation. | `[ ] Pending` |
| **2** | **TGA (`14B`/`14C`) & FDA General Productivity Positioning** | Confirm Tier 0 non-clinical refusal and neutral *Writing & Research* screenshots/store copy remain squarely outside medical-device, legal-advice, and financial-advice classifications. | `[ ] Pending` |
| **3** | **Apple App Review Guidelines `5.1.2(i)`, `3.1.1`, `2.1` & Age Signals** | Verify live Apple guideline wording on submission day; supply private reviewer walkthrough notes (and capped demo endpoint instructions if needed) strictly in App Store Connect *Review Notes*; complete 2026 unfiltered-AI age rating and OS Declared Age Range disclosures (`Texas SB 2420` / `California AB 1043`). | `[ ] Pending` |
| **4** | **Third-Party Provider Grounding & Free-Tier Training Terms** | Re-verify current per-search pricing, mandatory grounding attribution rules, and unpaid/free-tier prompt-training disclosures across supported provider endpoints. | `[ ] Pending` |
| **5** | **Classification Provenance & IP Australia Trademark Delta Check** | Confirm `THIRD_PARTY_NOTICES.md` and in-app *Third-Party & CC BY 4.0 Notices* display Commonwealth of Australia (ABS) and Stats NZ `ANZSRC 2020` (`CC BY 4.0`) attribution and `17 U.S.C. § 105` `LCC` provenance (with zero OCLC marks); run final live IP Australia ATMS (Classes `9` & `42`), ASIC, WIPO/USPTO, and App Store SKU name check. | `[ ] Pending` |
| **6** | **Live macOS VoiceOver, Keyboard & Hardware Matrix Pass** | Run a real-window macOS VoiceOver, full keyboard focus, and contrast pass (`WCAG 2.2 AA` / `EAA`), and smoke-test `macOS 15+` fallback alongside `macOS 26` Apple Silicon `FoundationModels` availability. | `[ ] Pending` |

---

## 3. Hardware-Authorized Release Gates (Phase 4 & Phase 5)

Every external or public release transition requires fresh biometric device-owner authorisation immediately prior to execution:

1. **Private GitHub RC Backup:** Push verified zero-PII tag to Private GitHub with Secret Scanning, Push Protection, Private Vulnerability Reporting, and CI provenance enabled.
2. **Hosted Static Privacy Policy & Staged TestFlight Upload:** Verify live `200 OK` hosted static Privacy Policy page, sign release archive with off-repo Developer certificates, and upload to TestFlight.
3. **Phased Public Mac App Store Rollout:** Promote approved build using phased release with rollback monitoring active.
4. **Optional Public GitHub Visibility Flip:** Re-verify `git log -p` zero-PII audit and `TRADEMARK_NOTICE.md` brand reservation before flipping repository visibility to Public.

---

## 4. Optional Off-Repo Developer ID Notarization (Direct `.dmg` Distribution Outside Mac App Store)

This repository intentionally tracks **zero** signing certificates, Apple IDs, Team IDs, `.p12` files, or `.p8` keys. Local builds via `sh scripts/package_macos_app.sh` default to ad-hoc Hardened Runtime + App Sandbox signing (`--sign -`).

To produce a signed, Apple-notarized, stapled, Gatekeeper-verified UDZO `.dmg` for direct distribution outside the Mac App Store using isolated local macOS Keychain credentials:

```sh
# One-time local Keychain profile setup (outside Git):
xcrun notarytool store-credentials "sheafmark-notary" \
  --apple-id "<your-apple-id>" \
  --team-id "<your-team-id>" \
  --password "<app-specific-password>"

# Build Sheafmark.app with Developer ID + Hardened Runtime + --timestamp, package UDZO .dmg,
# submit to Apple Notary Service, staple, verify with spctl, and refresh dist/SHA256SUMS.txt:
SHEAFMARK_CODESIGN_IDENTITY="Developer ID Application: <Isolated Off-Repo Identity>" \
SHEAFMARK_NOTARY_PROFILE="sheafmark-notary" \
  ./scripts/notarize_release.sh 0.7.0
```
