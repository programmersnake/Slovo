#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache

SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
if [[ ! -d "$SDK_PATH" ]]; then
  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || echo "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk")"
fi
export SDKROOT="$SDK_PATH"

echo "▶ Building Slovo (release) using $SDK_PATH..."
swift build \
  -c release \
  --disable-sandbox \
  --build-system native \
  --cache-path /tmp/swiftpm-cache \
  --manifest-cache local \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  -Xswiftc -module-cache-path -Xswiftc /tmp/swift-module-cache \
  -Xcc -isysroot -Xcc "$SDK_PATH" \
  -Xcc -fmodules-cache-path=/tmp/clang-module-cache \
  --product Slovo

BIN_DIR="$(swift build \
  -c release \
  --disable-sandbox \
  --build-system native \
  --cache-path /tmp/swiftpm-cache \
  --manifest-cache local \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  -Xswiftc -module-cache-path -Xswiftc /tmp/swift-module-cache \
  -Xcc -isysroot -Xcc "$SDK_PATH" \
  -Xcc -fmodules-cache-path=/tmp/clang-module-cache \
  --show-bin-path)"

BINARY_PATH="$BIN_DIR/Slovo"
if [[ ! -f "$BINARY_PATH" ]]; then
  echo "❌ Compiled binary not found at $BINARY_PATH"
  exit 1
fi

APP_DIR="$ROOT_DIR/dist/Slovo.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BINARY_PATH" "$MACOS_DIR/Slovo"
chmod +x "$MACOS_DIR/Slovo"

echo "▶ Syncing shared mobile UI (iOS Scriptable + Android assets)..."
python3 "$ROOT_DIR/scripts/sync_mobile_ui.py"

echo "▶ Copying Scriptable companion script..."
cp "$ROOT_DIR/ios-scriptable/Slovo.js" "$RESOURCES_DIR/Slovo.js"

echo "▶ Generating AppIcon.icns..."
swift -sdk "$SDK_PATH" -module-cache-path /tmp/swift-module-cache "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>uk</string>
    <key>CFBundleExecutable</key>
    <string>Slovo</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.slovo.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Slovo</string>
    <key>CFBundleDisplayName</key>
    <string>Slovo</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

echo "▶ Signing Slovo.app..."
codesign --force --deep --sign - "$APP_DIR"

echo "▶ Verifying bundle..."
file "$MACOS_DIR/Slovo"
plutil -lint "$CONTENTS_DIR/Info.plist"
codesign --verify --deep --strict "$APP_DIR"

echo "✅ Built and verified: $APP_DIR"
