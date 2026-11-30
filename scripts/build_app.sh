#!/bin/bash
# MoshiVoice — Build .app bundle and optional DMG
set -e
cd "$(dirname "$0")/.."

APP_NAME="MoshiVoice"
BUILD_DIR="build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
DMG_FILE="${BUILD_DIR}/${APP_NAME}-1.0.dmg"

echo "=== Building ${APP_NAME} ==="

# 1. Build the Swift binary
echo "[1/4] Compiling Swift app..."
cd MoshiVoice
swift build --configuration release
BINARY="build/Release/MoshiVoiceApp"
if [ ! -f "$BINARY" ]; then
    echo "ERROR: Binary not found at $BINARY"
    exit 1
fi
echo "      Binary built: $BINARY"

# 2. Create .app bundle structure
echo "[2/4] Creating .app bundle..."
cd ..
rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "$BINARY" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "MoshiVoice/Sources/MoshiVoiceApp/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# 3. Bundle the Python backend (optional, for self-contained app)
echo "[3/4] Bundling Python backend..."
mkdir -p "${APP_BUNDLE}/Contents/Resources/backend"
cp -r backend/__init__.py backend/models.py backend/server.py "${APP_BUNDLE}/Contents/Resources/backend/"

# 4. Create DMG (optional)
echo "[4/4] Creating DMG..."
if command -v hdiutil &>/dev/null; then
    hdiutil create -f "$DMG_FILE" -F "UDZO" -r -o /tmp/${APP_NAME}_dmg_stage "${APP_BUNDLE}" 2>&1 || true
    # Use a simpler approach: stage in temp dir, then create DMG
    rm -rf /tmp/${APP_NAME}_dmg_stage
    mkdir -p /tmp/${APP_NAME}_dmg_stage
    cp -r "$APP_BUNDLE" /tmp/${APP_NAME}_dmg_stage/
    hdiutil create -f "$DMG_FILE" -F "UDZO" -o "$DMG_FILE" /tmp/${APP_NAME}_dmg_stage 2>&1 || true
    rm -rf /tmp/${APP_NAME}_dmg_stage
    if [ -f "$DMG_FILE" ]; then
        echo "      DMG created: $DMG_FILE ($(du -h "$DMG_FILE" | cut -f1))"
    else
        echo "      (DMG creation skipped — hdiutil may not be available)"
    fi
else
    echo "      (hdiutil not found, skipping DMG)"
fi

echo ""
echo "=== Done ==="
echo "  .app bundle: ${APP_BUNDLE}"
[ -f "$DMG_FILE" ] && echo "  DMG file:    $DMG_FILE"
echo ""
echo "To install:"
echo "  cp -r ${APP_BUNDLE} ~/Applications/"
echo "  Or open the DMG and drag MoshiVoice to Applications"
