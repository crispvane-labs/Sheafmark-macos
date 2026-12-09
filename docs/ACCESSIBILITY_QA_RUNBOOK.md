# Sheafmark — VoiceOver, Keyboard Focus & macOS 15/26 Hardware QA Runbook (`v0.5.0`)

Use this hands-on verification runbook to complete **Sign-Off #6** in `RELEASE_CHECKLIST.md` (`WCAG 2.2 AA` / European Accessibility Act `EAA` + `macOS 15+` / `macOS 26` hardware matrix) prior to TestFlight submission.

---

## 1. Pre-Test Setup (Isolated Synthetic Vault)

1. Build or refresh the locally sandboxed bundle via `sh scripts/package_macos_app.sh` (outputs to Git-ignored `dist/Sheafmark.app`).
2. Create an empty synthetic vault folder (e.g. `~/Documents/SheafmarkQAVault`) containing 2–3 non-sensitive Markdown notes, including one folder marked `cloud_private: true` and one test note with a synthetic email-formatted string to exercise pre-send redaction preview.
3. Verify **System Settings > Keyboard > Keyboard navigation** is enabled (`Full Keyboard Access` / `Tab` moves focus between all controls).
4. Record your test environment before starting:
   - macOS Version & Architecture: `[ ] macOS 15.x` / `[ ] macOS 26.x Apple Silicon`
   - Appearance Modes Tested: `[ ] Light` / `[ ] Dark` / `[ ] Increase Contrast` / `[ ] Reduce Motion`

---

## 2. Single-Window Architecture & Menu Bar Verification

| Check | Expected Behaviour | Result |
| :--- | :--- | :--- |
| **Launch Icon & Single Window** | `Sheafmark.app` displays the native slate-indigo sheaf-and-ribbon icon in Dock and Finder; opens a single window (`minWidth: 960`, `minHeight: 640`). | `[ ] Pass` |
| **No `File > New Window`** | Inspect the `File` menu: `New Conversation` (`⌘N`), `Attach Files or Add Folders…` (`⌘O`), `Import External AI History…`, and `Delete Note…` exist; `New Window` is intentionally omitted. | `[ ] Pass` |
| **Settings Shortcut (`⌘,`)** | Pressing `⌘,` opens the `Settings` sheet cleanly and returns focus to the triggering element on `Esc` / Close. | `[ ] Pass` |
| **Help Menu & Zero-Key Compliance** | Open `Help > How to Use Sheafmark`, `Help > Privacy Policy`, `Help > Third-Party & CC BY 4.0 Notices` (confirm ABS/Stats NZ `ANZSRC 2020` `CC BY 4.0` + `17 U.S.C. § 105` `LCC` attribution), and `Help > Report a Concern`. Verify `How to Use Sheafmark` contains zero API-key procurement or billing instructions. | `[ ] Pass` |

---

## 3. Full Keyboard Navigation & Four-Pane Traversal (`WCAG 2.2 AA`)

Navigate the entire app without touching the trackpad/mouse:

1. **Pane 1 — Sidebar (`Workspace` & `Projects`):**
   - [ ] `Tab` / Arrow keys move cleanly between `Inbox`, `Custom Instructions`, `AI memories (CSV)`, and project folders under `Projects/`.
   - [ ] `+ New Project Folder` and `Reveal Vault Folder in Finder` buttons are focusable, show a clear focus ring, and measure `>= 28 pt` in height.
2. **Pane 2 — Vault Search & Note List:**
   - [ ] `Tab` reaches `Vault Search Field`; typing `"primary sources" AND intitle:essay` filters notes live; entering an unsupported operator displays an orange inline notice readable by VoiceOver.
   - [ ] `Deep Research Folder` button is keyboard-activatable and triggers pre-run gates (confirming `Cloud-Private` exclusion and cloud-stub skip).
3. **Pane 3 — Active Markdown Note & Chat Composer:**
   - [ ] Note preview / transcript scrolls cleanly via keyboard and supports standard text selection and copy.
   - [ ] Prompt composer, model selector dropdown, `+` Reference URL input, and `Review Send` / Send controls are reachable in logical top-to-bottom tab order with zero focus traps.
4. **Pane 4 — Scoped Inspector (`Pinned` / `Project` / `Chat`):**
   - [ ] Segmented scope picker (`Pinned`, `Project`, `Chat`), `Cloud-Private` toggle, classification scheme selector (`LCC` / `1876 PD` / `ANZSRC 2020`), and instruction editor respond to keyboard input cleanly.

---

## 4. VoiceOver (`⌘F5`) Screen Reader Pass

Enable macOS VoiceOver (`⌘F5`) and confirm every critical control announces a meaningful label, role, and state (no unlabeled `"button"` or raw SF Symbol names):

- [ ] **Sidebar Labels:** Announces `"Inbox Unfiled Notes"`, `"Custom Instructions Pinned Notes Folder"`, `"AI Memories Derived CSV Catalogue"`, `"Project Folder ..."`, `"Create New Project Folder"`, and `"Reveal Vault Folder in Finder"`.
- [ ] **Search & Content:** Announces `"Vault Search Field"` and reads note titles, folder context, and unsupported-operator notices clearly.
- [ ] **Pre-Send Redaction Sheet (`Review Send`):** VoiceOver moves focus into the modal sheet on open, reads redacted spans and outbound host consent notice (`Guideline 5.1.2(i)`), allows `Esc` to cancel without sending, and restores focus on close.
- [ ] **Offline Crisis Card (`EgressGate`):** Entering a crisis test phrase locally triggers the offline Crisis Card (`000` / Lifeline `13 11 14`) before any network activity; VoiceOver reads the emergency numbers immediately.
- [ ] **Delete Note Sheet (`File > Delete Note…`):** Announces note title, local-Trash scope warning, and any citing `_research/` reports before confirmation; `Esc` cancels cleanly.
- [ ] **Settings Sheet (`⌘,`):** VoiceOver announces `AI Models` order controls, `+` Keychain API Key form (confirming `Declared Free Tier` defaults to unchecked/Paid and secret field is masked as a secure field), per-host consent revocation buttons, and `Wipe Transient Diagnostics`.

---

## 5. Contrast, Scaling & macOS 15 / 26 Hardware Matrix

- [ ] **Contrast Ratios (`WCAG 2.2 AA`):** Spot-check text and interactive buttons in Light Mode, Dark Mode, and **System Settings > Accessibility > Display > Increase contrast** (`>= 4.5:1` body text, `>= 3:1` UI controls and focus rings).
- [ ] **Minimum Target Size (`>= 28 pt`):** Confirm primary sidebar, toolbar, sheet, and inspector buttons maintain `>= 28 pt` height at minimum window size (`960 × 640`) with no clipped labels.
- [ ] **Reduce Motion:** Enable **Reduce motion** and verify sheets, pane collapses, and transitions remain comfortable with zero disorienting animations.
- [ ] **macOS 15+ Fallback Check:** Launch on `macOS 15.x` (or when Apple Intelligence / `FoundationModels` is disabled) and verify graceful fallback messaging without crashes and zero silent calls to paid cloud endpoints.
- [ ] **macOS 26 Apple Silicon On-Device Check:** Verify `TN3193` `4,096`-token compact envelope stays within budget on long notes and truncates instructions cleanly with an explicit warning banner.
- [ ] **Post-QA Cleanup:** Delete the synthetic `~/Documents/SheafmarkQAVault` test folder and record the pass date & hardware details in `RELEASE_CHECKLIST.md` Sign-Off #6.
