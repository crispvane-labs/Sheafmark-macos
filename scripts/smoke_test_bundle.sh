#!/bin/zsh
# Copyright 2026 Sheafmark Contributors
# SPDX-License-Identifier: MIT
#
# Read-only 7-point bundle & security smoke test for a built Sheafmark.app bundle.
# Verifies signature, Hardened Runtime, strict App Sandbox entitlements, zero forbidden
# entitlements, zero embedded local OS paths in the binary, PrivacyInfo.xcprivacy, and
# bundled offline Help Markdown resources.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${1:-$REPO_ROOT/dist/Sheafmark.app}"
EXEC_BIN="$APP_BUNDLE/Contents/MacOS/SheafmarkApp"
INFO_PLIST="$APP_BUNDLE/Contents/Info.plist"
PRIVACY_MANIFEST="$APP_BUNDLE/Contents/Resources/PrivacyInfo.xcprivacy"
RES_BUNDLE_ROOT="$APP_BUNDLE/Contents/Resources/Sheafmark_SheafmarkApp.bundle"
if [[ -d "$RES_BUNDLE_ROOT/Contents/Resources" ]]; then
    RES_BUNDLE="$RES_BUNDLE_ROOT/Contents/Resources"
else
    RES_BUNDLE="$RES_BUNDLE_ROOT"
fi

if [[ ! -d "$APP_BUNDLE" || ! -x "$EXEC_BIN" ]]; then
    echo "ERROR: Sheafmark.app executable not found at $EXEC_BIN" >&2
    exit 1
fi

echo "==> [1/7] Strict deep code signature check..."
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> [2/7] Hardened Runtime flag check..."
CODESIGN_INFO="$(/usr/bin/codesign -dvv "$APP_BUNDLE" 2>&1)"
if ! print -r -- "$CODESIGN_INFO" | /usr/bin/grep -q "flags=.*runtime"; then
    echo "ERROR: Hardened Runtime (--options runtime) flag missing on $APP_BUNDLE" >&2
    exit 1
fi

echo "==> [3/7] App Sandbox & zero forbidden entitlements check..."
ENT_XML="$(/usr/bin/codesign -d --entitlements :- "$APP_BUNDLE" 2>/dev/null)"
for req in \
    "com.apple.security.app-sandbox" \
    "com.apple.security.network.client" \
    "com.apple.security.files.user-selected.read-write" \
    "com.apple.security.files.bookmarks.app-scope"; do
    if ! print -r -- "$ENT_XML" | /usr/bin/grep -q "$req"; then
        echo "ERROR: Required entitlement missing from signed bundle: $req" >&2
        exit 1
    fi
done

for forbidden in \
    "com.apple.security.device.audio-input" \
    "com.apple.security.device.microphone" \
    "com.apple.security.device.camera" \
    "com.apple.security.personal-information.location" \
    "com.apple.security.personal-information.addressbook" \
    "com.apple.security.personal-information.calendars" \
    "com.apple.security.personal-information.photos-library" \
    "com.apple.security.automation.apple-events" \
    "com.apple.security.temporary-exception"; do
    if print -r -- "$ENT_XML" | /usr/bin/grep -q "$forbidden"; then
        echo "ERROR: Forbidden entitlement detected in signed bundle: $forbidden" >&2
        exit 1
    fi
done

echo "==> [4/7] Info.plist (ITSAppUsesNonExemptEncryption) & PrivacyInfo.xcprivacy lint check..."
/usr/bin/plutil -lint "$INFO_PLIST" >/dev/null
/usr/bin/plutil -lint "$PRIVACY_MANIFEST" >/dev/null
NON_EXEMPT_ENC="$(/usr/libexec/PlistBuddy -c "Print :ITSAppUsesNonExemptEncryption" "$INFO_PLIST" 2>/dev/null || true)"
if [[ "$NON_EXEMPT_ENC" != "false" ]]; then
    echo "ERROR: ITSAppUsesNonExemptEncryption must be set to false in $INFO_PLIST (got: '$NON_EXEMPT_ENC')" >&2
    exit 1
fi

echo "==> [5/7] Bundled offline Help Markdown resources & AppIcon check..."
for asset in \
    "$APP_BUNDLE/Contents/Resources/AppIcon.icns" \
    "$RES_BUNDLE/HelpHowToUse.md" \
    "$RES_BUNDLE/LegalAndLicenses.md" \
    "$RES_BUNDLE/PrivacyPolicy.md" \
    "$RES_BUNDLE/ThirdPartyNotices.md"; do
    if [[ ! -s "$asset" ]]; then
        echo "ERROR: Missing or empty bundled resource: $asset" >&2
        exit 1
    fi
done

echo "==> [6/7] Binary zero-local-path / zero-PII string hygiene check..."
USER_PREFIX="/"
USER_PREFIX="${USER_PREFIX}Users/[A-Za-z0-9._-]+/"
HOME_PREFIX="/"
HOME_PREFIX="${HOME_PREFIX}home/[A-Za-z0-9._-]+/"
BIN_STRINGS="$(/usr/bin/strings "$EXEC_BIN")"
if print -r -- "$BIN_STRINGS" | /usr/bin/grep -Eq "(${USER_PREFIX}|${HOME_PREFIX})"; then
    echo "ERROR: Compiled binary contains embedded local user-home path!" >&2
    exit 1
fi

echo "==> [7/7] Confirming zero microphone usage description keys in Info.plist..."
if /usr/bin/grep -Eq "NSMicrophoneUsageDescription|NSCameraUsageDescription" "$INFO_PLIST"; then
    echo "ERROR: Forbidden audio/camera usage key present in Info.plist" >&2
    exit 1
fi

echo "==> PASS: All 7 Sheafmark.app bundle & security smoke checks passed."
