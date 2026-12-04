#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MACOS_PKG="$REPO_ROOT/apps/control-center-macos"
DIST_DIR="$REPO_ROOT/dist"
VERSION="$(node -p "require('$REPO_ROOT/package.json').version")"
APP_NAME="Wazir Control Center.app"
STAGE_DIR="$(mktemp -d -t wazir-cc-dmg-XXXXXX)"
APP_BUNDLE="$STAGE_DIR/$APP_NAME"
DMG_PATH="$DIST_DIR/Wazir-Control-Center-${VERSION}.dmg"

GIT_SHA="$(git -C "$REPO_ROOT" rev-parse --short HEAD 2>/dev/null || echo local)"
BUILD_STAMP="$(date -u +%Y%m%d%H%M%S)"
BUILD_ID="${VERSION}+${BUILD_STAMP}.${GIT_SHA}"
BUNDLE_VERSION="${VERSION}.${BUILD_STAMP}"

echo "=== Running Swift unit tests ==="
(cd "$MACOS_PKG" && swift test \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/usr/lib)

echo "=== Building Wazir Control Center (macOS arm64) [${BUILD_ID}] ==="
mkdir -p "$DIST_DIR"
(cd "$MACOS_PKG" && swift build -c release)
BIN_PATH="$MACOS_PKG/.build/arm64-apple-macosx/release/WazirControlCenter"

mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/WazirControlCenter"
chmod +x "$APP_BUNDLE/Contents/MacOS/WazirControlCenter"

if [ -f "$REPO_ROOT/scripts/AppIcon.icns" ]; then
  cp "$REPO_ROOT/scripts/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>Wazir Control Center</string>
    <key>CFBundleExecutable</key><string>WazirControlCenter</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>ai.wazir.control-center</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Wazir Control Center</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUNDLE_VERSION}</string>
    <key>WazirBuildIdentifier</key><string>${BUILD_ID}</string>
    <key>WazirGitCommit</key><string>${GIT_SHA}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
printf "APPLWZCC" > "$APP_BUNDLE/Contents/PkgInfo"

codesign --force --deep --sign - "$APP_BUNDLE" 2>/dev/null || true
rm -rf "$DIST_DIR/$APP_NAME"
cp -R "$APP_BUNDLE" "$DIST_DIR/$APP_NAME"

rm -f "$DMG_PATH"
hdiutil create -volname "Wazir Control Center" -srcfolder "$APP_BUNDLE" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$STAGE_DIR"

echo "Built app: $DIST_DIR/$APP_NAME"
echo "Built dmg: $DMG_PATH"
echo "Build ID:  $BUILD_ID"
