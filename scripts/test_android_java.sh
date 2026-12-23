#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

resolve_jdk21_bin() {
  if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/javac" ]] && "$JAVA_HOME/bin/javac" --release 21 -version >/dev/null 2>&1; then
    echo "$JAVA_HOME/bin"
    return 0
  fi
  if command -v javac >/dev/null 2>&1 && javac --release 21 -version >/dev/null 2>&1; then
    dirname "$(command -v javac)"
    return 0
  fi
  if [[ -x "/usr/libexec/java_home" ]]; then
    local detected
    detected="$(/usr/libexec/java_home -v 21+ 2>/dev/null || true)"
    if [[ -n "$detected" && -x "$detected/bin/javac" ]] && "$detected/bin/javac" --release 21 -version >/dev/null 2>&1; then
      echo "$detected/bin"
      return 0
    fi
  fi
  local candidate
  for candidate in \
    "$HOME"/Library/Java/JavaVirtualMachines/*/Contents/Home \
    /Library/Java/JavaVirtualMachines/*/Contents/Home \
    /opt/homebrew/opt/openjdk*/libexec/openjdk.jdk/Contents/Home \
    /usr/local/opt/openjdk*/libexec/openjdk.jdk/Contents/Home \
    "$HOME/Applications/"*.app/Contents/jbr/Contents/Home \
    "/Applications/"*.app/Contents/jbr/Contents/Home \
    /usr/lib/jvm/*; do
    if [[ -d "$candidate" && -x "$candidate/bin/javac" ]] && "$candidate/bin/javac" --release 21 -version >/dev/null 2>&1; then
      echo "$candidate/bin"
      return 0
    fi
  done
  return 1
}

JAVA_BIN_DIR="$(resolve_jdk21_bin || true)"
if [[ -z "$JAVA_BIN_DIR" ]]; then
  echo "❌ JDK 21+ not found. Set JAVA_HOME or ensure javac 21+ is on PATH." >&2
  exit 1
fi

OUT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/slovo-android-java-tests.XXXXXX")"
trap 'rm -rf "$OUT_DIR"' EXIT

echo "▶ Compiling pure-Java Android engine (--release 21)..."
"$JAVA_BIN_DIR/javac" --release 21 -encoding UTF-8 -d "$OUT_DIR" \
  android/app/src/main/java/com/slovo/app/SlovoJson.java \
  android/app/src/main/java/com/slovo/app/SlovoStorageEngine.java \
  android/app/src/test/java/com/slovo/app/SlovoStorageEngineTest.java

echo "▶ Running SlovoStorageEngineTest..."
"$JAVA_BIN_DIR/java" -cp "$OUT_DIR" com.slovo.app.SlovoStorageEngineTest
