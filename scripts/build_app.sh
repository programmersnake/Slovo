#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

prepare_private_cache_dir() {
  local base="${TMPDIR:-}"
  if [[ -z "$base" || ! -d "$base" || ! -w "$base" ]]; then
    base="/tmp"
  fi
  local candidate="${base%/}/slovo-cache-$(id -u)"
  mkdir -p "$candidate" 2>/dev/null || true
  if [[ -d "$candidate" && -O "$candidate" && ! -L "$candidate" && -w "$candidate" ]]; then
    chmod 700 "$candidate" 2>/dev/null || true
    echo "$candidate"
  else
    mktemp -d "${base%/}/slovo-cache.XXXXXX"
  fi
}

CACHE_ROOT="$(prepare_private_cache_dir)"
CLANG_CACHE="$CACHE_ROOT/clang-module-cache"
SWIFT_CACHE="$CACHE_ROOT/swift-module-cache"
SWIFTPM_CACHE="$CACHE_ROOT/swiftpm-cache"
mkdir -p "$CLANG_CACHE" "$SWIFT_CACHE" "$SWIFTPM_CACHE"
export TMPDIR="$CACHE_ROOT"
export CLANG_MODULE_CACHE_PATH="$CLANG_CACHE"

resolve_macos_sdk() {
  local candidates=()
  if [[ -n "${SDKROOT:-}" && -d "${SDKROOT}" ]]; then
    candidates+=("${SDKROOT}")
  fi
  local default_sdk
  default_sdk="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
  if [[ -n "$default_sdk" && -d "$default_sdk" ]]; then
    candidates+=("$default_sdk")
    local sdk_parent
    sdk_parent="$(dirname "$default_sdk")"
    while IFS= read -r ver_sdk; do
      [[ -n "$ver_sdk" ]] && candidates+=("$ver_sdk")
    done < <(ls -d "$sdk_parent"/MacOSX[0-9]*.sdk 2>/dev/null | sort -rV)
  fi
  for sdk in "${candidates[@]}"; do
    if swiftc -sdk "$sdk" -module-cache-path "$SWIFT_CACHE" -typecheck - >/dev/null 2>&1 <<'EOF'
import SwiftUI
struct _SlovoSDKProbe: View {
    @State private var ok = false
    var body: some View { EmptyView() }
}
EOF
    then
      echo "$sdk"
      return 0
    fi
  done
  [[ -n "$default_sdk" ]] && echo "$default_sdk" || echo "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
}

SDK_PATH="$(resolve_macos_sdk)"
export SDKROOT="$SDK_PATH"

echo "▶ Building Slovo (release)..."
swift build \
  -c release \
  --disable-sandbox \
  --build-system native \
  --cache-path "$SWIFTPM_CACHE" \
  --manifest-cache local \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE" \
  -Xcc -isysroot -Xcc "$SDK_PATH" \
  -Xcc -fmodules-cache-path="$CLANG_CACHE" \
  --product Slovo

BIN_DIR="$(swift build \
  -c release \
  --disable-sandbox \
  --build-system native \
  --cache-path "$SWIFTPM_CACHE" \
  --manifest-cache local \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE" \
  -Xcc -isysroot -Xcc "$SDK_PATH" \
  -Xcc -fmodules-cache-path="$CLANG_CACHE" \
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
swift -sdk "$SDK_PATH" -module-cache-path "$SWIFT_CACHE" "$ROOT_DIR/scripts/generate_icon.swift" "dist/Slovo.app/Contents/Resources/AppIcon.icns"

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
CODESIGN_ID="${CODESIGN_IDENTITY:--}"
if [[ "$CODESIGN_ID" == "-" ]]; then
  codesign --force --deep --sign - "$APP_DIR"
else
  codesign --force --deep --options runtime --sign "$CODESIGN_ID" "$APP_DIR"
fi

echo "▶ Verifying bundle..."
file "dist/Slovo.app/Contents/MacOS/Slovo"
plutil -lint "dist/Slovo.app/Contents/Info.plist"
codesign --verify --deep --strict "dist/Slovo.app"

echo "✅ Built and verified: dist/Slovo.app"
