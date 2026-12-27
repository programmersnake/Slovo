# Slovo Architecture & Maintenance Guide

This document describes the **macOS** native application, the **build-time shared mobile UI** powering **iPhone (Scriptable)** and **Android (pure Java 21)**, the **`words.json`** data contract, and step-by-step maintenance checklists. For Android-specific build and bridge details, see [ANDROID.md](ANDROID.md).

---

## 1. System Overview

Slovo uses **build-time DRY** with zero external dependencies across all platforms:

```mermaid
flowchart LR
    subgraph Mac["macOS App (SwiftUI + AppKit + Carbon)"]
        MacUI["Menu Bar + Global Hotkey + 4 Tabs"]
        Core["SlovoCore (SM-2, NFC, WordStore, TSV)"]
        MacUI --> Core
    end

    subgraph Shared["Shared Mobile Frontend"]
        Web["mobile-web/index.html"]
        Sync["scripts/sync_mobile_ui.py"]
        Web --> Sync
    end

    subgraph iOS["iPhone (Scriptable)"]
        Launcher["ios-scriptable/launcher.js"]
        SlovoJS["ios-scriptable/Slovo.js (bundled)"]
        Launcher --> Sync --> SlovoJS
    end

    subgraph Android["Android (com.slovo.app, Java 21)"]
        Assets["assets/index.html"]
        Java["MainActivity + SlovoStorageEngine + SlovoJson"]
        Sync --> Assets
        Assets <--> Java
    end

    Data[("Storage Folder:\nwords.json + backups/")]
    Core <--> Data
    SlovoJS <--> Data
    Java -.->|"SAF Import / Export\n(words.json / .tsv)"| Data
```

- **`SlovoCore`** — pure Swift business logic (models, SM-2, spelling, game priority, JSON/TSV codecs, storage & backups) decoupled from UI.
- **`Slovo`** — thin native macOS Menu Bar app for instant `⌥ + Space` capture and keyboard-first study.
- **`mobile-web/index.html`** — single source of truth for both mobile clients. Detects `window.SlovoAndroid` at runtime and adapts save, translation, TTS, and import/export behavior automatically.
- **`scripts/sync_mobile_ui.py`** — bundles `mobile-web/index.html` into the self-contained `ios-scriptable/Slovo.js` and copies it to `android/app/src/main/assets/index.html`. No code files are ever stored inside the user's iCloud data folder.
- **`android/`** — lightweight pure-Java 21 Android launcher (`com.slovo.app`), documented in [ANDROID.md](ANDROID.md).
- **`SlovoTests`** — standalone Swift CLI test runner (no `XCTest` required) with `JavaScriptCore` validation of both iOS and Android modes.

---

## 2. Repository Map

### `Sources/SlovoCore/`

| File | Responsibility |
| :--- | :--- |
| [Models.swift](../Sources/SlovoCore/Models.swift) | Core types (`WordCard`, `AppSettings`, `ReviewLogEntry`, `SyncPayload`, `StudyLanguage`, `LanguageFilter`, `FlashcardDirection`, `PracticeGame`, `ReviewGrade`, `HotKeyPreset`, `MaturityStage`), data-driven language profiles, tag normalization, and flexible ISO-8601 `SlovoJSON`. |
| [SpacedRepetition.swift](../Sources/SlovoCore/SpacedRepetition.swift) | SM-2 scheduler with `04:00` local study-day cutoff (`studyDayStart`, `nextStudyDayDueDate`, `formatInterval`). |
| [SpellingChecker.swift](../Sources/SlovoCore/SpellingChecker.swift) | Unicode `NFC` normalization, 3-level grading (`exact` / `nearMatch` / `incorrect`), article stripping driven by `StudyLanguage.articlePrefixes`, character diff, and masked hints. |
| [GameEngine.swift](../Sources/SlovoCore/GameEngine.swift) | Round generator strictly using the user's real cards (`makeChoiceQuestion` returns `nil` below 4 cards) and weak-word priority (`practicePriority`, `selectPracticeRound`, `makeMatchCards`). |
| [StudyAnalytics.swift](../Sources/SlovoCore/StudyAnalytics.swift) | Pure analytics engine computing Monday-aligned activity heatmaps, maturity-stage breakdowns, and 7-day review forecasts from `reviewLogs` + `dailyReviewCounts`. |
| [LanguageDetector.swift](../Sources/SlovoCore/LanguageDetector.swift) | Data-driven language detection using `StudyLanguage` unique characters/prefixes plus `NLLanguageRecognizer`. |
| [TranslationService.swift](../Sources/SlovoCore/TranslationService.swift) | On-demand translation via Google `gtx` (primary + up to 5 alternatives) with MyMemory fallback; runs an English bridge hint request when `source.supportsEnglishBridgeHint` is `true`. |
| [SpeechService.swift](../Sources/SlovoCore/SpeechService.swift) | Offline TTS via `AVSpeechSynthesizer` selecting the highest-quality local voice for `language.preferredVoiceLocales`. |
| [TSVCodec.swift](../Sources/SlovoCore/TSVCodec.swift) | Anki-compatible `.tsv` / `;`-delimited `.csv` export and import (`[EN: ...]` hints and column-5 tags). |
| [WordStore.swift](../Sources/SlovoCore/WordStore.swift) | State store, atomic `words.json` writes, rolling daily `backups/` (max 5 snapshots), legacy sidecar cleanup, portable JSON export/import, folder switching, optional `inbox.txt` processing, and LWW merge. |

### `Sources/Slovo/`

| File | Responsibility |
| :--- | :--- |
| [SlovoMain.swift](../Sources/Slovo/SlovoMain.swift) | `@main` entry point launching `NSApplication` with `AppDelegate`. |
| [AppDelegate.swift](../Sources/Slovo/AppDelegate.swift) | Menu Bar item, custom `Edit` menu (enables `⌘V`/`⌘C`/`⌘X`/`⌘A` in `LSUIElement` apps), popover, floating Quick Add panel, main window lifecycle, and 60s external-change refresh timer. |
| [HotKeyManager.swift](../Sources/Slovo/HotKeyManager.swift) | Global hotkey registration via Carbon `RegisterEventHotKey` (no Accessibility permission required). |
| [FloatingQuickPanel.swift](../Sources/Slovo/FloatingQuickPanel.swift) | Transparent `NSPanel` subclass with `NSVisualEffectView` (`.popover`) and `Esc` dismissal. |
| [Components.swift](../Sources/Slovo/Views/Components.swift) | Shared UI components: `PillSegmentedControl`, `DiacriticAccentBar`, `TagPickerBar`, and `TagFilterMenu`. |
| [HostingWindowFinder.swift](../Sources/Slovo/Views/HostingWindowFinder.swift) | `SidebarVisualEffectView` and parent `NSWindow` lookup for safe key-event scoping. |
| [MainWorkspaceView.swift](../Sources/Slovo/Views/MainWorkspaceView.swift) | 5-tab workspace (`Study`, `Games`, `Dictionary`, `Statistics`, `Settings`) built with `HStack` + sidebar visual effect. |
| [MenuBarPopoverView.swift](../Sources/Slovo/Views/MenuBarPopoverView.swift) | Compact Menu Bar popover (`Add` / `Study`). |
| [QuickAddView.swift](../Sources/Slovo/Views/QuickAddView.swift) | Clean-input Quick Add form (no clipboard auto-read), on-demand translation («Перекласти» button or two-step Return), duplicate detection, optional example and tags. |
| [StudySessionView.swift](../Sources/Slovo/Views/StudySessionView.swift) | SM-2 flashcards (`Foreign → UA` / `UA → Foreign`), `Space`/`1–4`/`R` shortcuts, leech badge, tag filter, and cram mode. |
| [GamesArcadeView.swift](../Sources/Slovo/Views/GamesArcadeView.swift) | Non-SRS practice rounds prioritizing weak words: *Pairs*, *4-Option Choice*, and *Spelling* (by meaning or audio). |
| [DictionaryListView.swift](../Sources/Slovo/Views/DictionaryListView.swift) | Summary strip, NFC-aware search (including `#tag`), sort selector, language/stage/leech/tag filters, French gender badges (`m.` / `f.`), editor trigger, and JSON/TSV Import & Export menus. |
| [CardEditorSheet.swift](../Sources/Slovo/Views/CardEditorSheet.swift) | Modal card editor with on-demand translation and `TagPickerBar`. |
| [StatsAndSettingsView.swift](../Sources/Slovo/Views/StatsAndSettingsView.swift) | `StatsDashboardView` (heatmap, stage bar, 7-day forecast) and `SettingsView` (hotkey, default language, daily new-card limit, 1-click backup preview/restore, folder/iCloud switching, `Slovo.js` install). |

### Shared Mobile UI, Clients, Tests & Scripts

| File | Responsibility |
| :--- | :--- |
| [mobile-web/index.html](../mobile-web/index.html) | Single-source mobile UI (4 tabs, SM-2, `NFC`, smart tags, `iOS` ↔ `Android` bridge adapter). |
| [ios-scriptable/launcher.js](../ios-scriptable/launcher.js) | Thin Scriptable launcher template (iCloud bookmark, 5-day backups, CORS-free `Request.loadJSON()`). |
| [ios-scriptable/Slovo.js](../ios-scriptable/Slovo.js) | Generated self-contained Scriptable script (do not edit directly; regenerate via `sync_mobile_ui.py`). |
| [scripts/sync_mobile_ui.py](../scripts/sync_mobile_ui.py) | Bundles `mobile-web/index.html` into `Slovo.js` and `android/app/src/main/assets/index.html` (supports `--check`). |
| [scripts/build_app.sh](../scripts/build_app.sh) | Runs `sync_mobile_ui.py`, compiles release binary, bundles `Slovo.js` & generated icon, signs and verifies `dist/Slovo.app`. |
| [scripts/build_apk.sh](../scripts/build_apk.sh) | Syncs shared mobile UI, manages local release signing config if absent, and builds `dist/Slovo.apk` via Gradle `assembleRelease`. |
| [scripts/run_tests.sh](../scripts/run_tests.sh) | Runs mobile UI sync check, Swift + `JavaScriptCore` tests, and Android pure-Java engine tests. |
| [scripts/test_android_java.sh](../scripts/test_android_java.sh) | Compiles the Android pure-Java storage engine with `javac --release 21` and runs `SlovoStorageEngineTest`. |
| [scripts/generate_icon.swift](../scripts/generate_icon.swift) | Pure `CoreGraphics` + `ImageIO` binary `.icns` generator (no `iconutil` or `sips`). |
| [Sources/SlovoTests/main.swift](../Sources/SlovoTests/main.swift) | Standalone test suite covering SM-2, `04:00` rollover, `NFC`, tags, backups, TSV/JSON codecs, game priority, and `JavaScriptCore` audits for both iOS and Android HTML. |

---

## 3. Key Technical Decisions

- **`LSUIElement` + dynamic activation policy:** the app stays in the Menu Bar (`.accessory`) and temporarily switches to `.regular` only while the main studio window is open. A manual `Edit` menu is installed so `⌘V`/`⌘C`/`⌘X`/`⌘A` work inside text fields.
- **Custom `HStack` sidebar instead of `NavigationSplitView`:** avoids macOS Liquid Glass scroll-edge blur clipping content headers in the detail pane.
- **Scoped keyboard monitors (`HostingWindowFinder`):** local key monitors check `NSApp.keyWindow === hostWindow && hostWindow.attachedSheet == nil && !(firstResponder is NSTextView)` so `Space` and `1–4` never hijack typing in the Quick Add panel or editor sheet.
- **Carbon global hotkey:** `RegisterEventHotKey` works system-wide without requesting Accessibility permissions.
- **Clean Quick Add input:** the clipboard is never read automatically; every open increments a generation counter to reset the form cleanly.
- **Mobile IIFE safety:** all inline HTML handlers in `mobile-web/index.html` call `window.*` functions with safe IDs or numeric indices — never private `state.*` references or unescaped user text. Verified automatically by `JavaScriptCore` tests.

---

## 4. Domain & Data Specifications

### SM-2 Spaced Repetition

Default new card state: `repetition = 0`, `intervalDays = 0`, `easeFactor = 2.5`, `reviewCount = 0`, `lapseCount = 0`.

| Grade | Value | New `repetition` | New `easeFactor` | New `intervalDays` | `dueDate` | Extra |
| :--- | :---: | :--- | :--- | :--- | :--- | :--- |
| Again | `1` | `0` | `max(1.3, ef - 0.2)` | `10 / 1440` (10 min) | `now + 600s` | `lapseCount += 1` if `reviewCount > 0` |
| Hard | `2` | `rep + 1` | `max(1.3, ef - 0.15)` | `rep == 0 ? 0.5 : max(1, round(max(1, iv) * 1.2 * 10) / 10)` | `< 1d`: relative; `>= 1d`: `studyDayStart + round(iv)d` | — |
| Good | `3` | `rep + 1` | unchanged | `rep == 0 ? 1 : (rep == 1 ? 3 : max(1, round(iv * ef)))` | `studyDayStart + round(iv)d` | — |
| Easy | `4` | `rep + 1` | `ef + 0.15` | `rep == 0 ? 4 : (rep == 1 ? 7 : max(1, round(iv * ef * 1.3)))` | `studyDayStart + round(iv)d` | — |

- **Study-day rollover (`04:00` local time):** day-level intervals (`>= 1.0`) anchor to `04:00` AM so late-night reviews become due the next morning. Activity between `00:00` and `03:59` counts toward the previous study day.
- **Leech threshold:** `lapseCount >= 5` flags the card with a `Leech` badge so the learner can add an example sentence or mnemonic.
- **Non-SRS games with weak-word priority:** games never mutate SM-2 state, but `selectPracticeRound` / `pickPracticeCards` weight higher `lapseCount`, lower `easeFactor`, due status, and short intervals so difficult cards surface first.
- **Unicode `NFC`:** all text stored, searched, or graded for spelling is normalized to canonical `NFC` across Swift, JS, and Java.

### Storage Layout (`words.json` + `backups/`)

- **`words.json`** — single atomic JSON file storing `cards`, `deletedCards` (timestamped tombstones), `reviewLogs` (last 14 study days), `dailyReviewCounts` (compacted daily review counts older than 14 study days), optional `settings`, and `serverTimestamp`.
- **`backups/words_YYYY-MM-DD.json`** — rolling daily pre-edit snapshot (created once per active study day when the existing database is non-empty); strictly the **5 newest snapshots** are retained.
- **Mobile debounced saves:** rapid flashcard grading batches writes with a `2.5 s` idle debounce and flushes immediately on queue end, tab switch, `visibilitychange`, `pagehide`, and app pause/close.

```json
{
  "cards": [
    {
      "alternatives": ["stunning"],
      "createdAt": "2026-12-18T19:00:00Z",
      "dueDate": "2026-12-19T02:00:00Z",
      "easeFactor": 2.5,
      "englishHint": "breathtaking",
      "example": "Ce paysage est vraiment époustouflant.",
      "id": "11111111-1111-1111-1111-111111111111",
      "intervalDays": 1,
      "language": "fr",
      "lapseCount": 0,
      "lastReviewedAt": "2026-12-18T19:00:00Z",
      "repetition": 1,
      "reviewCount": 1,
      "tags": ["B1", "phrases"],
      "term": "époustouflant",
      "translationUA": "приголомшливий",
      "updatedAt": "2026-12-18T19:00:00Z"
    }
  ],
  "dailyReviewCounts": {
    "2026-11-30": 12
  },
  "deletedCards": [
    {
      "deletedAt": "2026-12-18T19:00:00Z",
      "id": "22222222-2222-2222-2222-222222222222"
    }
  ],
  "reviewLogs": [],
  "serverTimestamp": "2026-12-18T19:00:00Z",
  "settings": null
}
```

- **LWW merge & retention rules:**
  1. `deletedCards` are merged by `id`, keeping the newer `deletedAt`. Legacy `"deletedCardIDs": ["<uuid>"]` arrays are read transparently using `serverTimestamp` as `deletedAt` and are never emitted on write.
  2. Tombstones older than **90 days** are pruned (capped at the **500 newest** records) *before* filtering `cards`.
  3. Drop any card whose `id` is in the active `deletedCards` set.
  4. For matching card `id` (or matching normalized `term` + `language`), keep the version with the newer ISO-8601 `updatedAt` (both `Z` and fractional `.SSS Z` formats are supported).
  5. Deduplicate `reviewLogs` by `id`. Keep full log entries for the last **14 study days** (`04:00` local rollover); compact older study days into `dailyReviewCounts["YYYY-MM-DD"] = max(local, incoming, uncompactedCount)` and drop those older entries from `reviewLogs`.
  6. When cross-UUID cards merge by matching normalized `term` + `language`, the absorbed duplicate UUID is recorded in `deletedCards` so a deleted word cannot resurrect from older sync snapshots.
  7. Before persisting edits on macOS or iOS Scriptable, clients LWW-merge against the latest on-disk `words.json`. If a non-empty `words.json` fails to decode, it is quarantined to `words.corrupt_*.json`, recovered from the newest readable `backups/words_YYYY-MM-DD.json` when available, and never silently wiped.
  8. Only update `settings` if `incoming.settings != null`. Portable exports, Android (which stores its daily new-card limit in local `SharedPreferences`), and untouched iOS sessions write `settings: null`. When the daily new-card limit is changed on iOS Scriptable, it exports a partial `{ "dailyNewCardsLimit": n, "updatedAt": "..." }` patch that `launcher.js` merges onto the latest on-disk `settings`. On macOS, `settings` uses object-level LWW by `settings.updatedAt`: un-timestamped legacy snapshots never overwrite timestamped Mac settings, and partial patches update only `dailyNewCardsLimit` without resetting Mac-specific fields.
- **Anki `.tsv` format:** headers `#separator:tab`, `#html:false`, `#tags column:5`. Columns: `term`, `translationUA` (with optional ` [EN: ...]` suffix), `example`, `language`, `tags` (`slovo::<lang>` plus normalized tags with spaces encoded as `_`).

---

## 5. Maintenance Checklists

### Adding a New Card or Settings Field (Backward-Compatible)
1. Add the field with a sensible default in [Models.swift](../Sources/SlovoCore/Models.swift) and decode using `decodeIfPresent(...) ?? <default>`.
2. Add a backward-compatibility test fixture in [Sources/SlovoTests/main.swift](../Sources/SlovoTests/main.swift).
3. If needed on mobile, update [mobile-web/index.html](../mobile-web/index.html), run `python3 scripts/sync_mobile_ui.py`, and mirror the default in [SlovoStorageEngine.java](../android/app/src/main/java/com/slovo/app/SlovoStorageEngine.java).

### Adding a New Study Language (e.g., Polish `pl`)
Thanks to data-driven profiles, only **two code edits + sync** are needed:
1. Add a new case and profile properties in `StudyLanguage` inside [Models.swift](../Sources/SlovoCore/Models.swift). `LanguageFilter`, `LanguageDetector`, `TranslationService`, `SpellingChecker`, `SpeechService`, `TSVCodec`, `DiacriticAccentBar`, and Dictionary counters pick it up automatically.
2. Add the matching entry to `LANG_CONFIG` inside [mobile-web/index.html](../mobile-web/index.html) and run `python3 scripts/sync_mobile_ui.py` (updates both iPhone and Android).

### Adding a New Global Hotkey Preset
1. Add a case to `HotKeyPreset` in [Models.swift](../Sources/SlovoCore/Models.swift) (`displayTitle`, `shortLabel`, virtual `keyCode`, and Carbon modifier flags: `cmd=256`, `shift=512`, `option=2048`, `control=4096`). Settings UI and `HotKeyManager` update automatically.

---

## 6. Security & Repository Hygiene

- **No secrets or hardcoded personal paths** belong in tracked source files or documentation. Use relative paths in Markdown and environment/SDK auto-detection in shell scripts.
- **No external network calls** except user-triggered word translation (`translate.googleapis.com` with `api.mymemory.translated.net` fallback).
- **Local user files stay ignored:** `.gitignore` blocks `words.json`, `words_*.json`, `backups/`, `inbox.txt`, `*.tsv`, IDE folders (`.idea/`, `.gradle/`, `local.properties`), build artifacts, and signing credentials.
