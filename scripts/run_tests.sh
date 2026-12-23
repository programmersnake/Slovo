#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "▶ Checking shared mobile UI sync..."
python3 "$ROOT_DIR/scripts/sync_mobile_ui.py" --check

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

echo "▶ Running Swift + JavaScriptCore test suite..."
swift run \
  --disable-sandbox \
  --build-system native \
  --cache-path "$SWIFTPM_CACHE" \
  --manifest-cache local \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  -Xswiftc -module-cache-path -Xswiftc "$SWIFT_CACHE" \
  -Xcc -isysroot -Xcc "$SDK_PATH" \
  -Xcc -fmodules-cache-path="$CLANG_CACHE" \
  SlovoTests

echo "▶ Running Android pure-Java engine tests..."
bash "$ROOT_DIR/scripts/test_android_java.sh"
