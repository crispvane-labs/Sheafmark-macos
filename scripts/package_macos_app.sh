#!/bin/sh
# Builds a clean, locally testable, sandbox-configured Sheafmark.app inside Git-ignored dist/.
# Distribution signing / notarization / App Store Connect upload remain off-repo for Phase 4.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
BUILD_SCRATCH="${SHEAFMARK_RELEASE_SCRATCH:-/tmp/sheafmark-release-build}"
STAGE_SRC="${SHEAFMARK_RELEASE_STAGE:-/tmp/sheafmark-release-stage}/sheafmark"
DIST_DIR="${SHEAFMARK_DIST_DIR:-$REPO_ROOT/dist}"
APP_BUNDLE="$DIST_DIR/Sheafmark.app"
SIGN_IDENTITY="${SHEAFMARK_CODESIGN_IDENTITY:--}"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ENTITLEMENTS_PLIST="$REPO_ROOT/Sources/SheafmarkApp/Resources/Sheafmark.entitlements"
PRIVACY_MANIFEST="$REPO_ROOT/Sources/SheafmarkApp/Resources/PrivacyInfo.xcprivacy"
APP_ICON_ICNS="$REPO_ROOT/Sources/SheafmarkApp/Resources/AppIcon.icns"

echo "[1/5] Staging clean-path source snapshot and compiling SheafmarkApp release binary..."
rm -rf "$STAGE_SRC"
mkdir -p "$STAGE_SRC"
cp -p "$REPO_ROOT/Package.swift" "$STAGE_SRC/Package.swift"
cp -pR "$REPO_ROOT/Sources" "$STAGE_SRC/Sources"
cp -pR "$REPO_ROOT/Tests" "$STAGE_SRC/Tests"

swift build -c release --disable-sandbox \
  --package-path "$STAGE_SRC" \
  --scratch-path "$BUILD_SCRATCH"

BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path --package-path "$STAGE_SRC" --scratch-path "$BUILD_SCRATCH")"
EXEC_PATH="$BIN_DIR/SheafmarkApp"
RESOURCE_BUNDLE="$BIN_DIR/Sheafmark_SheafmarkApp.bundle"

if [ ! -x "$EXEC_PATH" ]; then
  echo "ERROR: Release executable not found at $EXEC_PATH" >&2
  exit 1
fi

echo "[2/5] Staging untracked dist/Sheafmark.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp -p "$EXEC_PATH" "$MACOS_DIR/SheafmarkApp"
chmod +x "$MACOS_DIR/SheafmarkApp"

if [ -d "$RESOURCE_BUNDLE" ]; then
  cp -pR "$RESOURCE_BUNDLE" "$RESOURCES_DIR/Sheafmark_SheafmarkApp.bundle"
fi
cp -p "$PRIVACY_MANIFEST" "$RESOURCES_DIR/PrivacyInfo.xcprivacy"
if [ -f "$APP_ICON_ICNS" ]; then
  cp -p "$APP_ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Sheafmark</string>
    <key>CFBundleExecutable</key>
    <string>SheafmarkApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>au.com.sheafmark.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Sheafmark</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.7.0</string>
    <key>CFBundleVersion</key>
    <string>7</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "[3/5] Validating Info.plist and PrivacyInfo.xcprivacy..."
plutil -lint "$CONTENTS_DIR/Info.plist"
plutil -lint "$RESOURCES_DIR/PrivacyInfo.xcprivacy"

if [ "$SIGN_IDENTITY" = "-" ]; then
  echo "[4/5] Applying local ad-hoc Hardened Runtime + App Sandbox signature for local macOS testing..."
  codesign --force --deep --options runtime --sign - --entitlements "$ENTITLEMENTS_PLIST" "$APP_BUNDLE"
else
  echo "[4/5] Applying Developer ID Hardened Runtime + Timestamp + App Sandbox signature..."
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" --entitlements "$ENTITLEMENTS_PLIST" "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"

echo "[5/5] Verifying RC compliance and confirming dist/ remains Git-ignored..."
python3 "$REPO_ROOT/scripts/verify_rc_bundle.py"

if git -C "$REPO_ROOT" status --porcelain -- dist/ | grep -q .; then
  echo "ERROR: dist/ is not ignored by Git!" >&2
  exit 1
fi

echo "SUCCESS: Staged locally verified sandboxed app bundle at dist/Sheafmark.app"
