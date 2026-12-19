#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

JAVA_BIN_DIR=""
if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/javac" ]]; then
  JAVA_BIN_DIR="$JAVA_HOME/bin"
elif command -v javac >/dev/null 2>&1 && javac -version >/dev/null 2>&1; then
  JAVA_BIN_DIR="$(dirname "$(command -v javac)")"
elif [[ -x "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/javac" ]]; then
  JAVA_BIN_DIR="/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin"
elif [[ -x "/Applications/IntelliJ IDEA.app/Contents/jbr/Contents/Home/bin/javac" ]]; then
  JAVA_BIN_DIR="/Applications/IntelliJ IDEA.app/Contents/jbr/Contents/Home/bin"
else
  echo "❌ JDK not found. Install JDK 21+, Android Studio, or IntelliJ IDEA." >&2
  exit 1
fi

OUT_DIR="/tmp/slovo-android-java-tests"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

echo "▶ Compiling pure-Java Android engine with --release 21 ($JAVA_BIN_DIR)..."
"$JAVA_BIN_DIR/javac" --release 21 -encoding UTF-8 -d "$OUT_DIR" \
  android/app/src/main/java/com/slovo/app/SlovoJson.java \
  android/app/src/main/java/com/slovo/app/SlovoStorageEngine.java \
  android/app/src/test/java/com/slovo/app/SlovoStorageEngineTest.java

echo "▶ Running SlovoStorageEngineTest..."
"$JAVA_BIN_DIR/java" -cp "$OUT_DIR" com.slovo.app.SlovoStorageEngineTest
