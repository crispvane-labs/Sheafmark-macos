# Sheafmark — Visual Assets & Mac App Store Screenshot Specification (`v0.5.0`)

This document specifies the native macOS application icon and Mac App Store / TestFlight screenshot requirements for **Sheafmark** (`au.com.sheafmark.macos`, subtitle: `Markdown Notes & Multi-AI Chat`), aligned with Apple Human Interface Guidelines (HIG), `WCAG 2.2 AA` / European Accessibility Act (EAA) contrast standards, and neutral *Writing & Research* product positioning.

---

## 1. Native macOS Application Icon (`AppIcon.icns`)

- **Repository Location:** `Sources/SheafmarkApp/Resources/AppIcon.icns` (bundled into `Contents/Resources/AppIcon.icns` by `scripts/package_macos_app.sh` with `CFBundleIconFile = AppIcon`).
- **Original Artwork Design:** Slate-to-indigo macOS squircle tile (`824×824` inside `1024×1024` HIG grid margin) framing a fanned sheaf of three plain Markdown sheets, a minimalist cyan quote bar, and a sky-to-indigo notched bookmark ribbon. Zero text, zero third-party logos, zero OCLC / AI-vendor marks.
- **Included Representations (`11` PNG OSTypes):** `16×16` (`1x`/`2x`), `32×32` (`1x`/`2x`), `64×64`, `128×128` (`1x`/`2x`), `256×256` (`1x`/`2x`), `512×512` (`1x`/`2x` = `1024×1024`).
- **Zero-Metadata Guarantee:** Every embedded PNG contains strictly `IHDR`, `IDAT`, and `IEND` chunks — zero `eXIf`, `tEXt`, `zTXt`, `iTXt`, `tIME`, or local color-profile path leakage.

---

## 2. Mac App Store Screenshot Dimensions & Composition

Apple App Store Connect accepts macOS screenshots in `16:10` aspect ratio (RGB PNG or JPEG, zero transparency):

| Priority | Resolution (`16:10`) | Recommended Usage |
| :--- | :--- | :--- |
| **Primary (Retina)** | `2880 × 1800` px | MacBook Pro / Studio Display crisp Retina capture |
| **Alternative (Retina)** | `2560 × 1600` px | Standard 13"/14" MacBook Retina capture |
| **Minimum Accepted** | `1280 × 800` px | Fallback only — prefer `2880 × 1800` or `2560 × 1600` |

### Required `5`-Shot Neutral *Writing & Research* Storyboard

Capture every screenshot from a dedicated **synthetic demo vault** (`~/Documents/SheafmarkDemoVault`) containing **zero real personal data, zero real API keys, zero personal OS usernames in visible titlebars/paths, and zero medical/legal/financial advice scenarios** (keeping Sheafmark squarely in general productivity outside TGA/FDA classifications):

1. **Shot 1 — Four-Pane Single-Window Workspace:** Show `Projects/Writing & Research/Essays`, a clean Markdown note with YAML frontmatter (`ai_generated`), active chat stream, and the right-hand `Custom Instructions` inspector.
2. **Shot 2 — Local Vault Search & Scoped Operators:** Show instant SQLite `FTS5` search (`"primary sources" AND intitle:essay`) with live note previews and the `AI memories (CSV)` derived catalogue view (`LCC`, `1876 PD`, `ANZSRC 2020`).
3. **Shot 3 — Pre-Send Privacy Controls (`EgressGate`):** Show a `Cloud-Private` folder badge alongside the `Review Send` pre-send redaction preview demonstrating local PII redaction and explicit per-host consent (`Guideline 5.1.2(i)`).
4. **Shot 4 — Deep Research Folder Synthesis:** Show a generated `_research/` synthesis report with clickable note citations and local-first budget controls.
5. **Shot 5 — Settings (`AI Models`, `Keychain API Keys`, `Vault & Privacy`):** Show custom drag-to-reorder model preference list (with on-device model at `#1`), masked Keychain profile rows (zero raw secrets visible), and `100%` API-key-free `Help > How to Use Sheafmark` sheet.

---

## 3. Compliance & Accessibility Pre-Upload Checks

- [ ] **Zero PII in Pixels & File Metadata:** Strip EXIF, GPS, `tEXt`/`iTXt` chunks, and macOS quarantine/extended attributes from every exported screenshot PNG before uploading to App Store Connect.
- [ ] **No Real API Keys or Billing Walkthroughs:** Never display provider billing portals, API key consoles, or external subscription purchase steps (Apple App Review Guideline `3.1.1`).
- [ ] **Contrast & Readability (`WCAG 2.2 AA` / `EAA`):** Verify all screenshot overlay captions (if any) meet `>= 4.5:1` contrast for body text and `>= 3:1` for large headings, in both Light and Dark Appearance.
- [ ] **Zero Third-Party Trademark Misuse:** Do not include macOS Finder icons, OCLC `"Dewey"` / `"DDC"` marks, or third-party AI vendor logos in promotional banners (`TRADEMARK_NOTICE.md`).
