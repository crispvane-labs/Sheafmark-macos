#!/bin/zsh
# Copyright 2026 Sheafmark Contributors
# SPDX-License-Identifier: MIT
#
# Packages a locally built Sheafmark.app into a verified compressed UDZO macOS disk image
# (`dist/Sheafmark-<version>-macOS.dmg`) with an `/Applications` drag-install shortcut and
# `dist/SHA256SUMS.txt` checksum manifest. All output stays inside Git-ignored `dist/`.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="${SHEAFMARK_DIST_DIR:-$REPO_ROOT/dist}"
VERSION="${1:-0.7.0}"
APP_BUNDLE="$DIST_DIR/Sheafmark.app"
DMG_PATH="$DIST_DIR/Sheafmark-${VERSION}-macOS.dmg"
STAGE_DIR="$(mktemp -d /tmp/sheafmark-dmg-stage.XXXXXX)"

cleanup() {
    rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "==> Building Sheafmark.app first via scripts/package_macos_app.sh..."
    SHEAFMARK_DIST_DIR="$DIST_DIR" /bin/sh "$REPO_ROOT/scripts/package_macos_app.sh"
fi

echo "==> Running 7-point bundle & security smoke test..."
/bin/zsh "$REPO_ROOT/scripts/smoke_test_bundle.sh" "$APP_BUNDLE"

echo "==> Staging compressed UDZO DMG ($DMG_PATH)..."
mkdir -p "$DIST_DIR"
# Keep Spotlight from indexing staging copies inside dist/.
touch "$DIST_DIR/.metadata_never_index"
rm -f "$DMG_PATH"

/usr/bin/ditto "$APP_BUNDLE" "$STAGE_DIR/Sheafmark.app"
/bin/ln -s /Applications "$STAGE_DIR/Applications"

/usr/bin/hdiutil create \
    -volname "Sheafmark ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

echo "==> Verifying DMG checksum integrity..."
/usr/bin/hdiutil verify "$DMG_PATH" >/dev/null

echo "==> Writing dist/SHA256SUMS.txt..."
(
    cd "$DIST_DIR"
    /usr/bin/shasum -a 256 \
        "Sheafmark.app/Contents/MacOS/SheafmarkApp" \
        "Sheafmark.app/Contents/Resources/AppIcon.icns" \
        "$(basename "$DMG_PATH")" > "SHA256SUMS.txt"
)

echo "==> PASS: Verified local UDZO DMG ready at: $DMG_PATH"
