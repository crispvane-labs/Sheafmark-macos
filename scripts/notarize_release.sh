#!/bin/zsh
# Copyright 2026 Sheafmark Contributors
# SPDX-License-Identifier: MIT
#
# Optional off-repo Apple Developer ID signing, UDZO DMG packaging, notarization,
# and stapling helper for direct macOS distribution outside the Mac App Store.
# Keeps all Apple IDs, Team IDs, signing certificates, and notarytool credentials
# strictly outside Git in the local macOS Keychain.
#
# One-time local Keychain profile setup (run outside Git):
#   xcrun notarytool store-credentials "sheafmark-notary" \
#     --apple-id "<your-apple-id>" \
#     --team-id "<your-team-id>" \
#     --password "<app-specific-password>"
#
# Usage:
#   SHEAFMARK_CODESIGN_IDENTITY="Developer ID Application: <Your Name> (<TEAMID>)" \
#   SHEAFMARK_NOTARY_PROFILE="sheafmark-notary" \
#   ./scripts/notarize_release.sh 0.7.0

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="${SHEAFMARK_DIST_DIR:-$REPO_ROOT/dist}"
VERSION="${1:-0.7.0}"
APP_BUNDLE="$DIST_DIR/Sheafmark.app"
DMG_PATH="$DIST_DIR/Sheafmark-${VERSION}-macOS.dmg"
DMG_STAGE_DIR="$(mktemp -d /tmp/sheafmark-dmg-stage.XXXXXX)"

cleanup() {
    rm -rf "$DMG_STAGE_DIR"
}
trap cleanup EXIT

if [[ -z "${SHEAFMARK_CODESIGN_IDENTITY:-}" || "${SHEAFMARK_CODESIGN_IDENTITY}" == "-" ]]; then
    echo "ERROR: Set SHEAFMARK_CODESIGN_IDENTITY to a valid local 'Developer ID Application: ...' identity." >&2
    echo "       List available identities with: /usr/bin/security find-identity -v -p codesigning" >&2
    exit 1
fi

if [[ -z "${SHEAFMARK_NOTARY_PROFILE:-}" ]]; then
    echo "ERROR: Set SHEAFMARK_NOTARY_PROFILE to a local Keychain profile created via 'xcrun notarytool store-credentials'." >&2
    exit 1
fi

echo "==> [1/5] Building Sheafmark.app signed with Developer ID + Hardened Runtime + Timestamp..."
SHEAFMARK_DIST_DIR="$DIST_DIR" \
SHEAFMARK_CODESIGN_IDENTITY="$SHEAFMARK_CODESIGN_IDENTITY" \
    /bin/sh "$REPO_ROOT/scripts/package_macos_app.sh"

echo "==> [2/5] Verifying strict signature and Hardened Runtime on Sheafmark.app..."
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
CODESIGN_INFO="$(/usr/bin/codesign -dvv "$APP_BUNDLE" 2>&1)"
if ! print -r -- "$CODESIGN_INFO" | /usr/bin/grep -q "flags=.*runtime"; then
    echo "ERROR: Hardened Runtime flag missing on $APP_BUNDLE" >&2
    exit 1
fi

echo "==> [3/5] Packaging and signing UDZO DMG ($DMG_PATH)..."
rm -f "$DMG_PATH"
/usr/bin/ditto "$APP_BUNDLE" "$DMG_STAGE_DIR/Sheafmark.app"
/bin/ln -s /Applications "$DMG_STAGE_DIR/Applications"
/usr/bin/hdiutil create \
    -volname "Sheafmark ${VERSION}" \
    -srcfolder "$DMG_STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null
/usr/bin/hdiutil verify "$DMG_PATH" >/dev/null

if [[ ! -f "$DMG_PATH" ]]; then
    echo "ERROR: Expected DMG not found at $DMG_PATH" >&2
    exit 1
fi

/usr/bin/codesign --force --timestamp --sign "$SHEAFMARK_CODESIGN_IDENTITY" "$DMG_PATH"

echo "==> [4/5] Submitting DMG to Apple Notary Service (profile: $SHEAFMARK_NOTARY_PROFILE)..."
/usr/bin/xcrun notarytool submit "$DMG_PATH" \
    --keychain-profile "$SHEAFMARK_NOTARY_PROFILE" \
    --wait

echo "==> [5/5] Stapling notarization ticket & verifying Gatekeeper assessment..."
/usr/bin/xcrun stapler staple "$DMG_PATH"
/usr/bin/xcrun stapler validate "$DMG_PATH"
/usr/bin/hdiutil verify "$DMG_PATH" >/dev/null
/usr/sbin/spctl -a -vv -t open --context context:primary-signature "$DMG_PATH"

echo "==> Refreshing SHA256SUMS.txt after stapling..."
(
    cd "$DIST_DIR"
    TARGETS=(
        "Sheafmark.app/Contents/MacOS/SheafmarkApp"
        "Sheafmark.app/Contents/Resources/AppIcon.icns"
        "$(basename "$DMG_PATH")"
    )
    /usr/bin/shasum -a 256 "${TARGETS[@]}" > "SHA256SUMS.txt"
)

echo "==> PASS: Notarized, stapled, Gatekeeper-verified DMG ready at: $DMG_PATH"
