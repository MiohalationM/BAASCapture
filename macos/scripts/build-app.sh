#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ROOT_DIR="$(cd "$MACOS_DIR/.." && pwd)"

APP_NAME="BAAS Capture"
EXEC_NAME="BAASCapture"
BUNDLE_ID="io.github.miohalationm.baascapture"
VERSION="${VERSION:-0.7.0}"
BUILD_NUMBER="${BUILD_NUMBER:-7}"
BUILD_DMG=0
for arg in "$@"; do
  case "$arg" in
    --dmg) BUILD_DMG=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

echo "==> Running Swift unit tests..."
(cd "$MACOS_DIR" && swift test)

echo "==> Building Release binary..."
(cd "$MACOS_DIR" && swift build -c release)
BIN_PATH="$MACOS_DIR/.build/release/$EXEC_NAME"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/backend" "$APP_BUNDLE/Contents/Resources/skills/baas-capture"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

if [ -f "$MACOS_DIR/Resources/AppIcon.icns" ]; then
  cp "$MACOS_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

# Copy shared cross-platform Python backend & stdio MCP server + lossless battle MCAP recorder & auto-formation bridge
for f in server.py mcp_server.py capture_bridge.py adb_manager.py baas_scanner.py image_ops.py guides.json battle_manager.py battle_worker.py battle_autorun.py auto_formation_bridge.py student_roster_bridge.py vision_ocr_helper.swift mcap_ros2_writer.py baas_battle_recording_pb2.py rawframe.jar; do
  cp "$ROOT_DIR/backend/$f" "$APP_BUNDLE/Contents/Resources/backend/$f"
done
if [ ! -x "$ROOT_DIR/backend/vision_ocr_helper" ] && command -v swiftc >/dev/null 2>&1; then
  swiftc -O "$ROOT_DIR/backend/vision_ocr_helper.swift" -o "$ROOT_DIR/backend/vision_ocr_helper" \
    -framework Vision -framework ImageIO -framework Foundation
fi
if [ -x "$ROOT_DIR/backend/vision_ocr_helper" ]; then
  cp "$ROOT_DIR/backend/vision_ocr_helper" "$APP_BUNDLE/Contents/Resources/backend/vision_ocr_helper"
fi

# Bundle portable Agent Skill document for user-controlled installation
cp "$ROOT_DIR/skills/baas-capture/SKILL.md" "$APP_BUNDLE/Contents/Resources/skills/baas-capture/SKILL.md"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleExecutable</key>
  <string>$EXEC_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2026 MiohalationM</string>
</dict>
</plist>
EOF

plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "==> Ad-hoc signing app bundle (Hardened Runtime)..."
codesign --force --deep --options runtime --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [ "$BUILD_DMG" -eq 1 ]; then
  ARCH="$(uname -m)"
  DMG_NAME="BAASCapture-macOS-${VERSION}-${ARCH}.dmg"
  DMG_PATH="$DIST_DIR/$DMG_NAME"
  STAGING_DIR="$(mktemp -d)"
  trap 'rm -rf "$STAGING_DIR"' EXIT

  cp -R "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
  ln -s /Applications "$STAGING_DIR/Applications"

  rm -f "$DMG_PATH" "${DMG_PATH}.sha256"
  echo "==> Creating DMG: $DMG_NAME..."
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH"
  hdiutil verify "$DMG_PATH"

  (cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256" && shasum -a 256 -c "${DMG_NAME}.sha256")
  echo "==> Packaged DMG: $DMG_PATH"
fi
