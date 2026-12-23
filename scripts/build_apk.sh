#!/usr/bin/env bash
# Builds a signed, installable Android APK → dist/Slovo.apk
#
# First run creates a private release key (android/slovo-release.jks + android/keystore.properties).
# Both are gitignored. Back them up: future updates must be signed with the same key,
# otherwise Android requires uninstalling the app (export your words first).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_DIR="$ROOT_DIR/android"
cd "$ROOT_DIR"

# --- Java: Gradle 8.x / AGP need JDK 17–21 ---
is_jdk_17_to_21() {
  local dir="$1"
  [[ -d "$dir" && -x "$dir/bin/java" ]] || return 1
  "$dir/bin/java" -version 2>&1 | head -n 1 | grep -Eq '"(17|18|19|20|21)([.+"]|$)'
}

resolve_jdk_17_to_21() {
  if [[ -n "${JAVA_HOME:-}" && -x "$JAVA_HOME/bin/java" ]] && "$JAVA_HOME/bin/java" -version >/dev/null 2>&1; then
    echo "$JAVA_HOME"
    return 0
  fi
  if command -v java >/dev/null 2>&1 && java -version >/dev/null 2>&1; then
    if java -version 2>&1 | head -n 1 | grep -Eq '"(17|18|19|20|21)([.+"]|$)'; then
      (cd "$(dirname "$(command -v java)")/.." && pwd)
      return 0
    fi
  fi
  if [[ -x "/usr/libexec/java_home" ]]; then
    local ver detected
    for ver in 21 17; do
      detected="$(/usr/libexec/java_home -v "$ver" 2>/dev/null || true)"
      if [[ -n "$detected" ]] && is_jdk_17_to_21 "$detected"; then
        echo "$detected"
        return 0
      fi
    done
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
    if is_jdk_17_to_21 "$candidate"; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

RESOLVED_JAVA_HOME="$(resolve_jdk_17_to_21 || true)"
if [[ -z "$RESOLVED_JAVA_HOME" ]]; then
  echo "❌ JDK 17–21 not found. Install JDK 21 or set JAVA_HOME."
  exit 1
fi
export JAVA_HOME="$RESOLVED_JAVA_HOME"
export PATH="$JAVA_HOME/bin:$PATH"

# --- Android SDK: local.properties or ANDROID_HOME / ANDROID_SDK_ROOT ---
if [[ ! -f "$ANDROID_DIR/local.properties" ]]; then
  SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  if [[ -z "$SDK_DIR" || ! -d "$SDK_DIR" ]]; then
    echo "❌ Android SDK not found. Set ANDROID_HOME (or ANDROID_SDK_ROOT), or create android/local.properties."; exit 1
  fi
  echo "sdk.dir=$SDK_DIR" > "$ANDROID_DIR/local.properties"
fi

# --- Gradle: wrapper → system gradle → cached wrapper distribution ---
GRADLE_VERSION="$(sed -n 's/.*gradle-\([0-9.]*\)-.*/\1/p' "$ANDROID_DIR/gradle/wrapper/gradle-wrapper.properties")"
if [[ -x "$ANDROID_DIR/gradlew" ]]; then
  GRADLE="$ANDROID_DIR/gradlew"
elif command -v gradle >/dev/null 2>&1; then
  GRADLE="$(command -v gradle)"
else
  GRADLE="$(ls -d "$HOME"/.gradle/wrapper/dists/gradle-"$GRADLE_VERSION"-*/*/gradle-"$GRADLE_VERSION"/bin/gradle 2>/dev/null | head -n 1 || true)"
fi
if [[ -z "${GRADLE:-}" || ! -x "$GRADLE" ]]; then
  echo "❌ Gradle $GRADLE_VERSION not found. Install Gradle or generate the Gradle wrapper."; exit 1
fi

# --- Release key (one-time) ---
if [[ ! -f "$ANDROID_DIR/keystore.properties" ]]; then
  echo "▶ Creating private release key (one-time)..."
  (
    umask 077
    export SLOVO_KEY_PASS="$(openssl rand -hex 16)"
    keytool -genkeypair -noprompt \
      -keystore "$ANDROID_DIR/slovo-release.jks" -storetype PKCS12 \
      -alias slovo -keyalg RSA -keysize 4096 -validity 36500 \
      -storepass:env SLOVO_KEY_PASS -keypass:env SLOVO_KEY_PASS -dname "CN=Slovo"
    cat > "$ANDROID_DIR/keystore.properties" <<EOF
storeFile=slovo-release.jks
storePassword=$SLOVO_KEY_PASS
keyAlias=slovo
keyPassword=$SLOVO_KEY_PASS
EOF
    unset SLOVO_KEY_PASS
  )
fi

echo "▶ Syncing shared mobile UI..."
python3 "$ROOT_DIR/scripts/sync_mobile_ui.py"

echo "▶ Building release APK (Gradle $GRADLE_VERSION)..."
"$GRADLE" -p "$ANDROID_DIR" --console=plain assembleRelease

APK="$ANDROID_DIR/app/build/outputs/apk/release/app-release.apk"
if [[ ! -f "$APK" ]]; then
  echo "❌ APK not found at android/app/build/outputs/apk/release/app-release.apk"; exit 1
fi

mkdir -p "$ROOT_DIR/dist"
cp "$APK" "$ROOT_DIR/dist/Slovo.apk"
echo "✅ Built: dist/Slovo.apk"
