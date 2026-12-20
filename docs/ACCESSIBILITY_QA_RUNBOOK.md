# Sheafmark — VoiceOver, Keyboard Focus & macOS 15/26 Hardware QA Runbook (`v0.7.0`)

Use this hands-on verification runbook to complete **Sign-Off #6** in `RELEASE_CHECKLIST.md` (`WCAG 2.2 AA` / European Accessibility Act `EAA` + `macOS 15+` / `macOS 26` hardware matrix) prior to TestFlight submission.

---

## 1. Pre-Test Setup (Isolated Synthetic Vault)

1. Build or refresh the locally sandboxed bundle via `./scripts/package_macos_app.sh` (outputs to Git-ignored `dist/Sheafmark.app`).
2. Create an empty synthetic vault folder (e.g. `~/Documents/SheafmarkQAVault`) containing 2–3 non-sensitive Markdown notes, including one folder marked `cloud_private: true` (via `_project.md`) and one test note with a synthetic email-formatted string to exercise pre-send redaction preview.
3. Verify **System Settings > Keyboard > Keyboard navigation** is enabled (`Full Keyboard Access` / `Tab` moves focus between all controls).
4. Record your test environment before starting:
   - macOS Version & Architecture: `[ ] macOS 15.x` / `[ ] macOS 26.x Apple Silicon`
   - Appearance Modes Tested: `[ ] Auto mode` / `[ ] Light mode` / `[ ] Dark mode` / `[ ] Increase Contrast` / `[ ] Reduce Motion`

---

## 2. Single-Window Architecture, Menu Bar & Unassigned Vanilla Shortcuts

| Check | Expected Behaviour | Result |
| :--- | :--- | :--- |
| **Launch Icon & Single Window** | `Sheafmark.app` displays the native slate-indigo sheaf-and-ribbon icon in Dock and Finder; opens a single window (`minWidth: 960`, `minHeight: 640`). | `[ ] Pass` |
| **Dock Reopen & `Window > Show Sheafmark`** | Closing the main window with the red `X` and clicking the Dock icon or selecting `Window > Show Sheafmark` cleanly reopens the single main window without spawning duplicates. | `[ ] Pass` |
| **Alphabetical Top-Level Menus & No `File > New Window`** | Menu bar items on the `Help` row are sorted alphabetically (`Edit`, `File`, `Help`, `Settings`, `View`, `Window`); `File` exposes `New Conversation`, `Attach Files or Add Folders…`, and `Delete Note…` and intentionally omits `New Window`. | `[ ] Pass` |
| **Unassigned Vanilla Shortcuts & Custom Recorder** | On a vanilla install, no shortcut keys are pre-assigned across any app element. Open `Settings > Open Sheafmark Settings… > Shortcut Keys`, assign custom shortcuts (confirming live conflict detection and reassignment), and verify `Help > Shortcut Keys` lists all elements strictly `A–Z`. | `[ ] Pass` |
| **Appearance Mode Sync (`Settings → Switch Light/Dark modes`)** | Selecting `Auto mode`, `Light mode`, or `Dark mode` under `Settings → Switch Light/Dark modes` updates the active `✓ ` prefix and stays 1:1 synchronized with `Settings > Appearance` while preserving pure Black/White + Blue monochrome contrast. | `[ ] Pass` |
| **Standardized Alphabetical `Help` Menu & Window Isolation** | Below macOS native `Search Help`, `Help` lists strictly alphabetically: `Features and Usage guide`, `Legal & Licenses`, `Privacy & Security`, `Report a Concern`, `Shortcut Keys`, and `Third Party Notices & Consent` (no `Insert Search Operator` or `Search Operators & Commands Reference`; `About Sheafmark` stays under the leading `Sheafmark` menu). Clicking any `Help` item opens only that Help sheet without spawning a duplicate main window, renders zero raw Markdown markers (`#`, `**`, `` ` ``, `---`), and contains zero API-key procurement or billing steps. | `[ ] Pass` |
| **Foldable Panes & Search Focus** | Native toolbar toggle buttons (with clear visual gap between buttons) and `View` menu fold/expand **Notes & Search**, **Conversation**, and **Inspector** independently, refusing to fold the last remaining open pane; **Expand All Workspace Panes** restores all three. | `[ ] Pass` |

---

## 3. Full Keyboard Navigation & Four-Pane Traversal (`WCAG 2.2 AA`)

Navigate the entire app without touching the trackpad/mouse:

1. **Pane 1 — Sidebar (`Workspace` & `Projects`):**
   - [ ] `Tab` / Arrow keys move cleanly between `Inbox`, `Custom Instructions`, `AI memories`, and project folders under `Projects/`.
   - [ ] `+ New Project Folder` and `Reveal Vault Folder in Finder` buttons are focusable, show a clear focus ring, and measure `>= 28 pt` in height.
2. **Pane 2 — Vault Search & Note List:**
   - [ ] `Tab` reaches `Vault Search Field` (visibly clean with zero visual helper placeholder text, while announcing `"Vault Search Field"` to VoiceOver); typing `has:tag`, `is:untagged` / `-has:tag`, `tag:prefix*`, `(essay OR notes) -draft`, or `"primary sources" AND intitle:essay` filters notes live; unsupported operators display an inline notice readable by VoiceOver.
   - [ ] `Deep Research Folder`, `Refresh Index`, and optional `Export CSV` buttons are keyboard-activatable and trigger pre-run gates (confirming inherited `Cloud-Private` exclusion and cloud-stub skip).
3. **Pane 3 — Active Markdown Note & Chat Composer:**
   - [ ] Note preview / transcript renders formatted Markdown, demotes non-`https` links to inert text, scrolls cleanly via keyboard, and supports standard text selection and copy.
   - [ ] Prompt composer, model selector dropdown, `+ File / + Folder`, `Review Send`, `Send` / `Stop`, and `Deep Research` controls are reachable in logical tab order with zero focus traps; pressing Return while a turn is already in flight does not double-send; sending to a new external host triggers Guideline `5.1.2(i)` per-host consent and upfront paid-model cost confirmation sheets cleanly.
4. **Pane 4 — Resizable Scoped Inspector (`Pinned` / `Project` / `Chat`):**
   - [ ] Vertical `HSplitView` divider drags smoothly; segmented scope picker (`Pinned`, `Project`, `Chat`), `Cloud-Private` toggle, classification scheme selector (`LCC` / `1876 Decimal` / `ANZSRC 2020`), `References (+ URL)`, and instruction editor show zero horizontal clipping at `960 × 640` and respond cleanly to keyboard input.

---

## 4. VoiceOver (`⌘F5`) Screen Reader Pass

Enable macOS VoiceOver (`⌘F5`) and confirm every critical control announces a meaningful label, role, and state (no unlabeled `"button"` or raw SF Symbol names):

- [ ] **Sidebar Labels:** Announces `"Inbox Unfiled Notes"`, `"Custom Instructions Pinned Notes Folder"`, `"AI Memories Markdown Overview"`, `"Project Folder ..."`, `"Create New Project Folder"`, and `"Reveal Vault Folder in Finder"`.
- [ ] **Search & Content:** Announces `"Vault Search Field"` and reads note titles, folder context, and unsupported-operator notices clearly.
- [ ] **Pre-Send Redaction Sheet (`Review Send`):** VoiceOver moves focus into the modal sheet on open, reads redacted spans and outbound host consent notice (`Guideline 5.1.2(i)`), allows `Esc` to cancel without sending, and restores focus on close.
- [ ] **Offline Crisis Card (`EgressGate`):** Entering a crisis test phrase locally triggers the offline Crisis Card (`000` / Lifeline `13 11 14`) before any network activity; VoiceOver reads the emergency numbers immediately.
- [ ] **Delete Note Sheet (`File > Delete Note…`):** Announces note title, local-Trash scope warning, and any citing `_research/` reports before confirmation; `Esc` cancels cleanly.
- [ ] **Settings Sheet (`Settings > Open Sheafmark Settings…`):** VoiceOver announces `Appearance`, `Shortcut Keys`, `AI Models` order controls, `+` Keychain API Key form (confirming `Declared Free Tier` defaults to unchecked/Paid and secret field is masked as a secure field), per-host consent revocation buttons, and `Wipe Transient Diagnostics`.

---

## 5. Contrast, Scaling & macOS 15 / 26 Hardware Matrix

- [ ] **Contrast Ratios (`WCAG 2.2 AA`):** Spot-check monochrome Black/White text, outlines, and blue interactive controls in Light Mode, Dark Mode, and **System Settings > Accessibility > Display > Increase contrast** (`>= 4.5:1` body text, `>= 3:1` UI controls and focus rings).
- [ ] **Minimum Target Size (`>= 28 pt`):** Confirm primary sidebar, toolbar, sheet, and inspector buttons maintain `>= 28 pt` height at minimum window size (`960 × 640`) with no clipped labels.
- [ ] **Reduce Motion:** Enable **Reduce motion** and verify sheets, pane collapses, and transitions remain comfortable with zero disorienting animations.
- [ ] **macOS 15+ Fallback Check:** Launch on `macOS 15.x` (or when Apple Intelligence / `FoundationModels` is disabled) and verify graceful fallback messaging without crashes and zero silent calls to paid cloud endpoints.
- [ ] **macOS 26 Apple Silicon On-Device Check:** Verify `TN3193` `4,096`-token compact envelope stays within budget on long notes and truncates instructions cleanly with an explicit warning banner.
- [ ] **Post-QA Cleanup:** Delete the synthetic `~/Documents/SheafmarkQAVault` test folder and record the pass date & hardware details in `RELEASE_CHECKLIST.md` Sign-Off #6.
