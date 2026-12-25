# Slovo — Local-First Vocabulary Trainer (macOS, iPhone, Android)

**Slovo** is a zero-dependency, local-first vocabulary app for learning **French (`FR`)** and **English (`EN`)** with on-demand Ukrainian translations. All words, SM-2 scheduling intervals, review history, and app settings live in a single portable **`words.json`** file with automatic rolling daily snapshots in **`backups/`** (last 5 active days).

No cloud accounts, no subscriptions, no third-party servers, and no API keys stored in the repository.

## Features

- **macOS Menu Bar App (`Sources/Slovo`)** — native `SwiftUI` + `AppKit` with a configurable global hotkey (`⌥ + Space` by default) that opens a clean Quick Add panel (never auto-reads the clipboard) and restores focus to the previous app on `Enter` / `Esc`.
- **iPhone Companion (`ios-scriptable/Slovo.js`)** — self-contained offline script for the free **Scriptable** app, reading and writing `words.json` directly via an iCloud Drive File Bookmark named `Slovo`.
- **Android App (`android/`)** — lightweight zero-dependency **Java 21** `WebView` launcher using the shared mobile frontend, native Android `TextToSpeech`, background `HttpURLConnection` translation, and Storage Access Framework (SAF) import/export.
- **Spaced Repetition (SM-2)** — pure flashcards (`Foreign → UA` and `UA → Foreign`) with an Anki-style **`04:00` local study-day cutoff**, configurable **daily new-card limit** (unlimited reviews + `+10 new` bonus button), French gender badges (`m.` / `f.`), `Leech` badge (`lapseCount >= 5`), and offline TTS.
- **Practice Games (Non-SRS)** — three calm round-based modes built exclusively from the user's real cards, prioritizing weaker/due words without altering SM-2 intervals: *Pairs*, *4-Option Choice*, and *Spelling* (by meaning or audio dictation).
- **Statistics & Sorting** — activity heatmap (GitHub-style), stage progress bar (`New / Learning / Familiar / Mastered`), 7-day review forecast, and dictionary sorting (*Newest*, *Alphabetical*, *Hardest*, *Due soonest*).
- **Smart Tags, Backups & Unicode `NFC`** — optional tags (`A1`–`C2`, `colors`, `animals`, `food`, or custom tags), 1-click backup preview/restore with automatic `words_before_restore.json` safety copy, and canonical `NFC` normalization across Swift, JS, and Java.
- **Data Portability** — export/import **JSON** (with full SM-2 progress and non-destructive LWW merge) and **Anki `.tsv`** (including `[EN: ...]` hints and tags in column 5).

## Quick Start

```bash
# 1. Sync shared mobile UI (mobile-web/index.html -> iOS Scriptable + Android assets)
python3 scripts/sync_mobile_ui.py

# 2. Build and ad-hoc sign the macOS release bundle (dist/Slovo.app)
bash scripts/build_app.sh
open dist/Slovo.app

# 3. Run all automated checks (mobile sync, Swift + JavaScriptCore, Android pure-Java)
bash scripts/run_tests.sh
```

### iPhone Setup (Scriptable)

1. Move your Slovo storage folder to **iCloud Drive** via **Settings** in the macOS app.
2. Install **Scriptable** from the App Store and add `ios-scriptable/Slovo.js` (one-click button available in macOS **Settings** when Scriptable's iCloud folder is present).
3. In Scriptable: **Settings → File Bookmarks → `+`** → select your `Slovo` folder in iCloud Drive → name it **`Slovo`**.

### Android Setup

Run `bash scripts/build_apk.sh` to get a signed, installable `dist/Slovo.apk`, or open [`android/`](android/) in Android Studio (or any Gradle-compatible IDE) and run on a device. See [docs/ANDROID.md](docs/ANDROID.md) for details.

## Privacy & Security

- **Zero credentials or secrets** are required or committed to this repository.
- **No telemetry or analytics** — network requests only happen on demand when translating a newly typed word (Google Translate `gtx` endpoint with MyMemory fallback).
- **Personal data stays outside the repository** — `.gitignore` excludes `words.json`, `backups/`, `*.tsv`, IDE files, local SDK paths, and signing credentials.

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — system architecture, file map, SM-2 & JSON specifications, and maintenance checklists.
- [docs/ANDROID.md](docs/ANDROID.md) — Android app structure, WebView bridge contract, SAF import/export, and build instructions.
