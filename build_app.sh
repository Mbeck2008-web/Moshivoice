#!/bin/bash
# MoshiVoice macOS Build Script
# Creates .app bundle with PyInstaller and MLX libraries

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${YELLOW}=========================================${NC}"
echo -e "${YELLOW}MoshiVoice Build Pipeline${NC}"
echo -e "${YELLOW}=========================================${NC}"
echo ""

# Check if running on macOS
if [[ "$(uname)" != "Darwin" ]]; then
    echo -e "${RED}Error: This build script requires macOS${NC}"
    exit 1
fi

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

# Configuration
PROJECT_NAME="MoshiVoice"
PYTHON_CMD="python3"
BUILD_DIR="build"
DIST_DIR="$BUILD_DIR/dist"

echo -e "${GREEN}[1/6] Checking dependencies...${NC}"

# Check required tools
for cmd in pyinstaller "$PYTHON_CMD" hdiutil; do
    if ! command -v "$cmd" &> /dev/null; then
        echo -e "${RED}Error: Required tool '$cmd' not found${NC}"
        exit 1
    fi
done

echo -e "${GREEN}✓ All dependencies found${NC}"

echo ""
echo -e "${GREEN}[2/6] Setting up MLX libraries...${NC}"

# Find MLX installation
MLX_LIB_DIR=""
if [ -d "$HOME/.local/lib/python3.*/site-packages/mlx" ]; then
    MLX_LIB_DIR="$HOME/.local/lib/python3.*/site-packages/mlx"
elif [ -d "/opt/homebrew/lib/python3.*/site-packages/mlx" ]; then
    MLX_LIB_DIR="/opt/homebrew/lib/python3.*/site-packages/mlx"
elif [ -d "/Library/Python/3.*/lib/site-packages/mlx" ]; then
    MLX_LIB_DIR="/Library/Python/3.*/lib/site-packages/mlx"
else
    echo -e "${YELLOW}Warning: MLX libraries not found in standard locations${NC}"
    MLX_LIB_DIR=""
fi

if [ -n "$MLX_LIB_DIR" ] && [ -d "$MLX_LIB_DIR" ]; then
    echo -e "${GREEN}✓ Found MLX at: $MLX_LIB_DIR${NC}"
    
    # Copy MLX .metallib and .dylib files to Frameworks
    FRAMEWORKS_DIR="$PROJECT_NAME.app/Contents/Frameworks"
    
    # Create Frameworks directory
    mkdir -p "$FRAMEWORKS_DIR"
    
    # Copy MLX directories
    for mlx_dir in mlx mlx_metal mlx_lm; do
        if [ -d "$MLX_LIB_DIR/$mlx_dir" ]; then
            echo -e "${GREEN}  → Copying $mlx_dir...${NC}"
            cp -r "$MLX_LIB_DIR/$mlx_dir" "$FRAMEWORKS_DIR/"
        fi
    done
    
    # Copy MLX.metallib if exists
    if [ -f "$MLX_LIB_DIR/mlx.metallib" ]; then
        echo -e "${GREEN}  → Copying mlx.metallib...${NC}"
        cp "$MLX_LIB_DIR/mlx.metallib" "$FRAMEWORKS_DIR/"
    fi
    
    # Create Info.plist in Resources
    RESOURCES_DIR="$PROJECT_NAME.app/Contents/Resources"
    mkdir -p "$RESOURCES_DIR"
    
    cat > "$RESOURCES_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>MoshiVoice</string>
    <key>CFBundleDisplayName</key>
    <string>MoshiVoice</string>
    <key>CFBundleIdentifier</key>
    <string>com.moshivoice.app</string>
    <key>CFBundleVersion</key>
    <string>0.1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>MoshiVoice</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>MoshiVoice requires microphone access to capture your voice for the voice assistant.</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF
    echo -e "${GREEN}✓ Created Info.plist${NC}"
else
    echo -e "${YELLOW}⚠ MLX libraries will not be bundled (app may not work correctly)${NC}"
fi

echo ""
echo -e "${GREEN}[3/6] Cleaning previous build...${NC}"

# Clean previous builds
rm -rf "$BUILD_DIR"
rm -rf "$PROJECT_NAME.app"

echo -e "${GREEN}✓ Cleaned build artifacts${NC}"

echo ""
echo -e "${GREEN}[4/6] Building Python application with PyInstaller...${NC}"

# Run PyInstaller
cd backend
$PYTHON_CMD -m PyMoshiVoice.spec --clean
cd ..

# Move built exe to project root
if [ -f "$DIST_DIR/MoshiVoice.app" ]; then
    # PyInstaller already created .app - rename it
    mv "$DIST_DIR/MoshiVoice.app" "$PROJECT_NAME.app"
    echo -e "${GREEN}✓ PyInstaller created MoshiVoice.app${NC}"
else
    # If PyInstaller created an exe instead, convert to .app
    EXE_PATH="$DIST_DIR/MoshiVoice"
    if [ -f "$EXE_PATH" ]; then
        # Create app structure manually
        FRAMEWORKS_DIR="$PROJECT_NAME.app/Contents/Frameworks"
        mkdir -p "$FRAMEWORKS_DIR"
        mkdir -p "$PROJECT_NAME.app/Contents/MacOS"
        mkdir -p "$PROJECT_NAME.app/Contents/Resources"
        
        # Copy executable
        cp "$EXE_PATH" "$PROJECT_NAME.app/Contents/MacOS/MoshiVoice"
        chmod +x "$PROJECT_NAME.app/Contents/MacOS/MoshiVoice"
        
        echo -e "${GREEN}✓ Converted to .app bundle${NC}"
    else
        echo -e "${RED}Error: PyInstaller build failed${NC}"
        exit 1
    fi
fi

echo ""
echo -e "${GREEN}[5/6] Copying MLX libraries to app...${NC}"

# Copy MLX libraries to the app bundle
if [ -n "$MLX_LIB_DIR" ]; then
    FRAMEWORKS_DIR="$PROJECT_NAME.app/Contents/Frameworks"
    
    # Copy MLX .metallib files
    if [ -f "$MLX_LIB_DIR/mlx.metallib" ]; then
        echo -e "${GREEN}  → Copying mlx.metallib...${NC}"
        cp "$MLX_LIB_DIR/mlx.metallib" "$FRAMEWORKS_DIR/"
    fi
    
    # Copy .dylib files from MLX site-packages
    for dylib in $(find "$MLX_LIB_DIR" -name "*.dylib" -type f 2>/dev/null); do
        rel_path="${dylib#$MLX_LIB_DIR/}"
        dest_dir=$(dirname "$FRAMEWORKS_DIR/$rel_path")
        mkdir -p "$dest_dir"
        echo -e "${GREEN}  → Copying $rel_path...${NC}"
        cp "$dylib" "$FRAMEWORKS_DIR/$rel_path"
    done
    
    echo -e "${GREEN}✓ MLX libraries copied to app${NC}"
else
    echo -e "${YELLOW}⚠ Skipping MLX library copy (not found)${NC}"
fi

echo ""
echo -e "${GREEN}[6/6] Building DMG file...${NC}"

# Clean previous DMG
if [ -f "$PROJECT_NAME.dmg" ]; then
    rm "$PROJECT_NAME.dmg"
fi

# Create temporary directory for DMG
DMG_TEMP_DIR="/tmp/MoshiVoice-dmg-$$"
mkdir -p "$DMG_TEMP_DIR"

# Move app to temp directory for DMG creation
mv "$PROJECT_NAME.app" "$DMG_TEMP_DIR/"

# Create DMG
hdiutil create \
    -srckey "$DMG_TEMP_DIR/$PROJECT_NAME.app" \
    -volname "$PROJECT_NAME" \
    -fs HFS+ \
    -format UDRW \
    -size 100m \
    "$DMG_TEMP_DIR/temp.dmg"

# Mount the DMG
MOUNT_POINT=$(hdiutil attach "$DMG_TEMP_DIR/temp.dmg" -mountpoint "$DMG_TEMP_DIR/mount" -readonly)

# Copy to DMG
hdiutil detach "$MOUNT_POINT"

# Create final compressed DMG
hdiutil convert \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_TEMP_DIR/temp.dmg" \
    -o "$PROJECT_NAME.dmg"

# Cleanup
rm -rf "$DMG_TEMP_DIR"

echo -e "${GREEN}✓ Created $PROJECT_NAME.dmg${NC}"

echo ""
echo -e "${GREEN}=========================================${NC}"
echo -e "${GREEN}Build Complete!${NC}"
echo -e "${GREEN}=========================================${NC}"
echo ""
echo -e "${GREEN}Output files:${NC}"
echo -e "  - $PROJECT_NAME.app (macOS application bundle)"
echo -e "  - $PROJECT_NAME.dmg (distribution file)"
echo ""
echo -e "${YELLOW}To install:${NC}"
echo -e "  1. Open $PROJECT_NAME.dmg"
echo -e "  2. Drag MoshiVoice.app to Applications folder"
echo -e "  3. Open from Applications and grant microphone permissions"
echo ""
echo -e "${YELLOW}To run from build:${NC}"
echo -e "  ./build/MoshiVoice.app/Contents/MacOS/MoshiVoice"
echo ""
