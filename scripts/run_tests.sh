#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "▶ Checking shared mobile UI sync..."
python3 "$ROOT_DIR/scripts/sync_mobile_ui.py" --check

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache

SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
if [[ ! -d "$SDK_PATH" ]]; then
  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || echo "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk")"
fi
export SDKROOT="$SDK_PATH"

echo "▶ Running Swift + JavaScriptCore test suite ($SDK_PATH)..."
swift run \
  --disable-sandbox \
  --build-system native \
  --cache-path /tmp/swiftpm-cache \
  --manifest-cache local \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  -Xswiftc -module-cache-path -Xswiftc /tmp/swift-module-cache \
  -Xcc -isysroot -Xcc "$SDK_PATH" \
  -Xcc -fmodules-cache-path=/tmp/clang-module-cache \
  SlovoTests

echo "▶ Running Android pure-Java engine tests..."
bash "$ROOT_DIR/scripts/test_android_java.sh"
