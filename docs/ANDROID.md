# Slovo for Android (`android/`)

A lightweight, local-only Android app written in **pure Java 21 + Android SDK** (`com.slovo.app`, zero external dependencies). It reuses the exact same mobile frontend as iPhone Scriptable ([mobile-web/index.html](../mobile-web/index.html)) and stores all data privately in `getFilesDir()/words.json` alongside up to 5 rolling daily snapshots in `backups/`.

## Project Structure

| File | Purpose |
| :--- | :--- |
| [MainActivity.java](../android/app/src/main/java/com/slovo/app/MainActivity.java) | Full-screen `WebView` launcher exposing the `SlovoAndroid` JavaScript bridge: local database I/O, native Android `TextToSpeech`, background `HttpURLConnection` translation (Google `gtx` + MyMemory fallback), SAF Import/Export, `onPause()` save flush, and back-button modal dismissal. |
| [SlovoStorageEngine.java](../android/app/src/main/java/com/slovo/app/SlovoStorageEngine.java) | Pure Java 21 storage engine (no `android.*` imports): atomic `words.json` writes, rolling daily `backups/words_YYYY-MM-DD.json` (`04:00` study-day cutoff, max 5), Unicode `NFC` & tag normalization, non-destructive JSON LWW merge (`SyncPayload` and legacy `[WordCard]`), and Anki `.tsv` / `;`-CSV import/export. |
| [SlovoJson.java](../android/app/src/main/java/com/slovo/app/SlovoJson.java) | Minimal, dependency-free RFC-8259 JSON parser and deterministic pretty-serializer. |
| [assets/index.html](../android/app/src/main/assets/index.html) | Generated copy of [mobile-web/index.html](../mobile-web/index.html). Do not edit directly — run `python3 scripts/sync_mobile_ui.py`. |
| [AndroidManifest.xml](../android/app/src/main/AndroidManifest.xml) | Declares `INTERNET` (for on-demand translation) and `<queries>` for `TTS_SERVICE` (required on Android 11+ for package visibility). |
| `res/mipmap-anydpi-v26/ic_launcher*.xml`, `res/drawable/ic_launcher*.xml` | Adaptive, round, legacy vector, and Material You monochrome launcher icons (unified Flashcard Deck design). |
| [SlovoStorageEngineTest.java](../android/app/src/test/java/com/slovo/app/SlovoStorageEngineTest.java) | Standalone JVM tests covering JSON round-trip, `NFC`, tags, 5-day rolling backups, LWW merge, legacy array import, and TSV round-trip. |

## `SlovoAndroid` WebView Bridge

When running inside Android, `mobile-web/index.html` detects `window.SlovoAndroid` and routes operations through:

- `readDatabaseJson()` → loads normalized `words.json` (or empty payload on first launch).
- `saveDatabaseJson(json)` → validates, normalizes (`NFC`, tags, `settings: null`), rotates daily backup, and writes atomically.
- `getDailyNewLimit()` / `setDailyNewLimit(limit)` → persists the daily new-card limit in native Android `SharedPreferences` (`slovo_prefs`) so `words.json` keeps `settings: null`.
- `speak(text, localeTag, slow)` → native `TextToSpeech` (`0.92f` normal, `0.32f` slow).
- `translateAsync(lang, wantsEnglishHint, reqId, query)` → off-thread translation returning to `window.__onTranslateResult(...)`.
- `requestImportFile()` / `requestExportFile(format)` → Android Storage Access Framework (`ACTION_OPEN_DOCUMENT` / `ACTION_CREATE_DOCUMENT`), returning results via `window.__onAndroidImportComplete(...)` / `window.__onAndroidExportComplete(...)`.

## Import & Export (SAF)

In the **Dictionary** tab on Android, three toolbar actions are rendered:

- **Import** — opens the system document picker for `words.json`, `.tsv`, or `;`-delimited `.csv`. JSON imports perform a **non-destructive LWW merge** using `updatedAt`, timestamped `deletedCards` (90-day TTL, max 500; reads legacy `deletedCardIDs`), and compacted `dailyReviewCounts` (14-day detailed `reviewLogs` retention), so newer cards added on Android are preserved.
- **JSON** — exports `words.json` with full SM-2 progress and `settings: null` (safe to re-import on macOS without overwriting Mac settings).
- **Anki .tsv** — exports Anki-compatible tab-separated notes with `[EN: ...]` hints and column-5 tags.

> No `MANAGE_EXTERNAL_STORAGE` or broad media permissions are requested; SAF grants scoped access only to the file the user explicitly selects.

## Development & Testing

```bash
# Sync shared mobile UI after editing mobile-web/index.html
python3 scripts/sync_mobile_ui.py

# Run pure-Java engine tests (compiles with --release 21)
bash scripts/test_android_java.sh
```

## Local Storage & Clean Uninstall

Android stores `words.json` and `backups/` in app-private internal storage (`Context.getFilesDir()`) instead of a persistent external folder:

- **Clean uninstall:** Android automatically removes `getFilesDir()` completely when the app is uninstalled, leaving no orphaned files or folders behind (whereas external folders chosen via SAF persist indefinitely after uninstall).
- **Reliable atomic writes & corruption safety:** direct `File` access avoids SAF `DocumentFile` overhead and expiring URI permissions. If an existing non-empty `words.json` fails to parse, it is quarantined to `words.corrupt_<epoch>.json`, recovered from the newest readable daily backup when available, and never silently overwritten with an empty database.
- **WebView & backup hardening:** `allowFileAccess` / `allowContentAccess` are disabled, external navigations are blocked, JSON payloads are bounded in depth (`64`) and size (`1 MB` HTTP / `25 MB` import), and `android:allowBackup="false"` keeps `words.json` off Google Drive backups.
- **Portable backups:** use the one-tap SAF **Import / Export** buttons in the **Dictionary** tab (`words.json` or `.tsv`) whenever transferring or backing up data outside the app.

## Building the APK

- **Requirements:** Gradle `8.13`, AGP `8.9.1`, `compileSdk 36`, and **JDK 17 or 21 (Java 21 LTS recommended)**.

**One command (recommended):**

```bash
bash scripts/build_apk.sh   # → dist/Slovo.apk (signed, installable)
```

The script syncs the shared UI, uses `JAVA_HOME` (or `java` on `PATH`), the Android SDK from `android/local.properties` (or `ANDROID_HOME` / `ANDROID_SDK_ROOT`), and Gradle (wrapper, system install, or a cached wrapper distribution), then runs `assembleRelease`.

**From the IDE:** open [`android/`](../android/) in Android Studio or any Gradle-compatible IDE with the Android plugin, wait for Gradle sync, then click **Run** with a USB-debugging device connected, or run the `assembleRelease` Gradle task.

Install by copying `dist/Slovo.apk` to the phone and opening it (allow "Install unknown apps" for the file manager / messenger once).

> Download offline voice packs for French and English in Android TTS settings so audio spelling dictation works offline.

## Release Signing Safety

On first run, `scripts/build_apk.sh` generates a private key `android/slovo-release.jks` and `android/keystore.properties` (random password). [app/build.gradle](../android/app/build.gradle) uses them for release builds, or falls back to the local debug key if they are absent.

> Back up both files outside the repo. Android only accepts updates signed with the same key; losing it means uninstalling the app (export `words.json` first).

Do **not** commit `local.properties`, `.jks` / `.keystore` files, `keystore.properties`, or `.apk` / `.aab` artifacts. All of these are already ignored in [`.gitignore`](../.gitignore).
