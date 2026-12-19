#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "▶ Checking shared mobile UI sync..."
python3 "$ROOT_DIR/scripts/sync_mobile_ui.py" --check

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/clang-module-cache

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
    if swiftc -sdk "$sdk" -module-cache-path /tmp/swift-module-cache -typecheck - >/dev/null 2>&1 <<'EOF'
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

echo "▶ Running Swift + JavaScriptCore test suite..."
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
