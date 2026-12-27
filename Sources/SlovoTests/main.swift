import Foundation
import JavaScriptCore
import SlovoCore

private func assertTrue(_ condition: Bool, _ message: String = "", file: String = #file, line: Int = #line) {
    if !condition {
        fputs("❌ ASSERTION FAILED (\(file):\(line)): \(message)\n", stderr)
        exit(1)
    }
}

private func assertEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: String = #file, line: Int = #line) {
    if actual != expected {
        fputs("❌ ASSERTION FAILED (\(file):\(line)): expected \(expected), got \(actual). \(message)\n", stderr)
        exit(1)
    }
}

@MainActor
func runAllTests() async {
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    // 1. SpacedRepetition tests
    do {
        let baseCard = WordCard(term: "l'écureuil", translationUA: "білка", englishHint: "squirrel", language: .french, createdAt: now)

        let again = SpacedRepetition.schedule(card: baseCard, grade: .again, now: now)
        assertEqual(again.repetition, 0, "Again resets repetition")
        assertEqual(again.lapseCount, 0, "First review lapseCount stays 0")
        assertTrue(abs(again.dueDate.timeIntervalSince(now) - 600) < 0.01, "Again due in 10 min")

        let hard = SpacedRepetition.schedule(card: baseCard, grade: .hard, now: now)
        assertEqual(hard.repetition, 1)
        assertTrue(abs(hard.intervalDays - 0.5) < 0.01, "First hard = 12h")

        let good1 = SpacedRepetition.schedule(card: baseCard, grade: .good, now: now)
        assertEqual(good1.repetition, 1)
        assertEqual(good1.intervalDays, 1.0)

        let good2 = SpacedRepetition.schedule(card: good1, grade: .good, now: now)
        assertEqual(good2.repetition, 2)
        assertEqual(good2.intervalDays, 3.0)

        let good3 = SpacedRepetition.schedule(card: good2, grade: .good, now: now)
        assertEqual(good3.repetition, 3)
        assertEqual(good3.intervalDays, 8.0)

        let lapsed = SpacedRepetition.schedule(card: good3, grade: .again, now: now)
        assertEqual(lapsed.repetition, 0)
        assertEqual(lapsed.lapseCount, 1, "Mature card lapse increments lapseCount")

        let easy = SpacedRepetition.schedule(card: baseCard, grade: .easy, now: now)
        assertEqual(easy.intervalDays, 4.0)
        assertTrue(easy.easeFactor > baseCard.easeFactor)

        assertEqual(SpacedRepetition.formatInterval(days: 10.0 / 1440.0), "10 хв")
        assertEqual(SpacedRepetition.formatInterval(days: 0.5), "12 год")
        assertEqual(SpacedRepetition.formatInterval(days: 3.0), "3 дн")

        // 04:00 AM local study-day cutoff tests
        var cal = Calendar.current
        cal.timeZone = .current
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 30))!
        let sameNight = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 23, minute: 55))!
        let nextMorning401 = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 4, minute: 1))!
        let afterMidnight130 = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 1, minute: 30))!
        let morning800 = cal.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 8, minute: 0))!

        let lateGood = SpacedRepetition.schedule(card: baseCard, grade: .good, now: lateNight)
        assertTrue(!lateGood.isDue(at: sameNight), "23:30 + 1 day must NOT be due at 23:55 same night")
        assertTrue(lateGood.isDue(at: nextMorning401), "23:30 + 1 day MUST be due at 04:01 next morning")

        let midnightGood = SpacedRepetition.schedule(card: baseCard, grade: .good, now: afterMidnight130)
        assertTrue(midnightGood.isDue(at: morning800), "01:30 (before 04:00) + 1 day MUST be due at 08:00 morning")

        let dayDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Day-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dayDir) }
        let dayStore = WordStore(directoryURL: dayDir)
        let dc = dayStore.addCard(term: "jour", translationUA: "день", language: .french)
        dayStore.gradeCard(id: dc.id, grade: .good, mode: .flashcard, now: lateNight)
        dayStore.gradeCard(id: dc.id, grade: .good, mode: .flashcard, now: afterMidnight130)
        assertEqual(dayStore.todayReviewedCount(now: afterMidnight130), 2, "23:30 and 01:30 belong to the same 04:00 study day")
        print("✓ SpacedRepetition & 04:00 study-day cutoff tests passed")
    }

    // 2. SpellingChecker tests
    do {
        assertEqual(
            SpellingChecker.check(expected: "l'arbre", actual: "l’arbre", language: .french),
            .exact,
            "Curly apostrophe should match straight apostrophe"
        )
        assertEqual(
            SpellingChecker.check(expected: "maison (f)", actual: "Maison", language: .french),
            .exact,
            "Trailing parenthetical and case should normalize"
        )

        let accentNear = SpellingChecker.check(expected: "écureuil", actual: "ecureuil", language: .french)
        if case .nearMatch = accentNear {} else {
            assertTrue(false, "Missing diacritic should be nearMatch, got \(accentNear)")
        }

        let articleNear = SpellingChecker.check(expected: "la maison", actual: "maison", language: .french)
        if case .nearMatch = articleNear {} else {
            assertTrue(false, "Missing French article should be nearMatch, got \(articleNear)")
        }

        let wrong = SpellingChecker.check(expected: "ubiquitous", actual: "ambiguous", language: .english)
        if case .incorrect = wrong {} else {
            assertTrue(false, "Wrong word should be incorrect")
        }

        assertEqual(SpellingChecker.maskedHint(for: "l'écureuil", revealedCount: 2), "l'é_______")
        let diff = SpellingChecker.characterDiff(expected: "été", actual: "ete")
        assertEqual(diff.count, 3)
        assertEqual(diff[0].1, false)
        assertEqual(diff[1].1, true)
        assertEqual(diff[2].1, false)

        // Unicode NFC vs NFD test
        let nfdCafe = "cafe\u{0301}"
        let nfcCafe = "caf\u{00E9}"
        assertEqual(
            SpellingChecker.check(expected: nfcCafe, actual: nfdCafe, language: .french),
            .exact,
            "NFD cafe\\u0301 must match NFC café exactly"
        )
        assertEqual(
            SpellingChecker.characterDiff(expected: nfdCafe, actual: nfcCafe).count,
            4,
            "characterDiff must normalize NFD to 4 characters"
        )
        let nfcDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-NFC-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: nfcDir) }
        let nfcStore = WordStore(directoryURL: nfcDir)
        let savedCafe = nfcStore.addCard(term: nfdCafe, translationUA: "кава", language: .french)
        assertEqual(Array(savedCafe.term.utf8), Array(nfcCafe.utf8), "WordStore must persist canonical NFC UTF-8 bytes")
        print("✓ SpellingChecker & Unicode NFC tests passed")
    }

    // 3. LanguageDetector tests
    do {
        assertEqual(LanguageDetector.detect("époustouflant"), .french)
        assertEqual(LanguageDetector.detect("l'oiseau"), .french)
        assertEqual(LanguageDetector.detect("avoir hâte"), .french)
        assertEqual(LanguageDetector.detect("ubiquitous"), .english)
        assertEqual(LanguageDetector.detect("to achieve"), .english)
        assertEqual(LanguageDetector.detect("through"), .english)
        assertEqual(StudyLanguage.french.recallPrompt, "Згадай французькою")
        assertEqual(StudyLanguage.english.recallPrompt, "Згадай англійською")
        print("✓ LanguageDetector tests passed")
    }

    // 4. TSVCodec round-trip tests (including tags)
    do {
        let cards = [
            WordCard(term: "l'écureuil", translationUA: "білка", englishHint: "squirrel", example: "Un écureuil roux", tags: ["#a1", "Animals", "animals"], language: .french),
            WordCard(term: "ubiquitous", translationUA: "всюдисущий", englishHint: nil, example: "Ubiquitous tech", tags: ["B2", "my topic"], language: .english)
        ]
        let tsv = TSVCodec.exportAnkiTSV(cards: cards)
        assertTrue(tsv.contains("#separator:tab"))
        assertTrue(tsv.contains("білка [EN: squirrel]"))
        assertTrue(tsv.contains("slovo::fr A1 animals"))
        assertTrue(tsv.contains("slovo::en B2 my_topic"))

        let reimported = TSVCodec.importSeparatedText(tsv)
        assertEqual(reimported.count, 2)
        assertEqual(reimported[0].term, "l'écureuil")
        assertEqual(reimported[0].translationUA, "білка")
        assertEqual(reimported[0].englishHint, "squirrel")
        assertEqual(reimported[0].tags, ["A1", "animals"])
        assertEqual(reimported[0].language, .french)
        assertEqual(reimported[1].term, "ubiquitous")
        assertEqual(reimported[1].tags, ["B2", "my topic"])
        assertEqual(reimported[1].language, .english)

        // Tag normalization & legacy JSON without tags
        assertEqual(WordCard.normalizeTags(["#a1", "Colors", "colors", " B2 "]), ["A1", "colors", "B2"])
        print("✓ TSVCodec & smart tags tests passed")
    }

    // 5. Legacy v1.0 / v1.1 JSON backward compatibility + fractional ISO-8601 + legacy "mixed" direction
    do {
        let decoder = SlovoJSON.makeDecoder()
        let legacyCardJSON = #"""
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "term": "la maison",
          "translationUA": "дім",
          "language": "fr",
          "repetition": 1,
          "intervalDays": 1,
          "easeFactor": 2.5,
          "dueDate": "2026-12-16T10:00:00.123Z",
          "reviewCount": 1,
          "lapseCount": 0,
          "createdAt": "2026-12-15T10:00:00Z"
        }
        """#
        let decodedCard = try! decoder.decode(WordCard.self, from: Data(legacyCardJSON.utf8))
        assertEqual(decodedCard.term, "la maison")
        assertEqual(decodedCard.alternatives, [])
        assertEqual(decodedCard.tags, [])
        assertEqual(decodedCard.updatedAt, decodedCard.createdAt)

        let legacySettingsJSON = #"""
        {
          "defaultLanguage": "fr",
          "preferredStudyMode": "typing",
          "flashcardDirection": "mixed",
          "autoSpeakOnReveal": true,
          "showEnglishHintInTyping": true,
          "hotKeyPreset": "optionSpace",
          "wifiSyncEnabled": true,
          "wifiSyncPort": 8472
        }
        """#
        let decodedSettings = try! decoder.decode(AppSettings.self, from: Data(legacySettingsJSON.utf8))
        assertEqual(decodedSettings.flashcardDirection, .direct, "Legacy 'mixed' direction must safely fall back to .direct")
        assertEqual(decodedSettings.defaultLanguage, .french)
        assertEqual(decodedSettings.autoSpeakOnReveal, true)

        let reverseSettingsJSON = #"""
        { "flashcardDirection": "reverse" }
        """#
        let decodedReverse = try! decoder.decode(AppSettings.self, from: Data(reverseSettingsJSON.utf8))
        assertEqual(decodedReverse.flashcardDirection, .reverse)

        let legacyLogJSON = #"""
        {
          "id": "22222222-2222-2222-2222-222222222222",
          "cardId": "11111111-1111-1111-1111-111111111111",
          "timestamp": "2026-12-15T10:00:00Z",
          "grade": 3,
          "mode": "typing"
        }
        """#
        let decodedLog = try! decoder.decode(ReviewLogEntry.self, from: Data(legacyLogJSON.utf8))
        assertEqual(decodedLog.mode, .typing)
        print("✓ Backward-compat JSON & fractional ISO-8601 tests passed")
    }

    // 6. GameEngine tests (real words only, nil when < 4)
    do {
        let c1 = WordCard(term: "l'écureuil", translationUA: "білка", language: .french)
        let c2 = WordCard(term: "la boulangerie", translationUA: "пекарня", language: .french)
        let c3 = WordCard(term: "époustouflant", translationUA: "приголомшливий", language: .french)

        let tooSmallPool = [c1, c2, c3]
        assertTrue(
            GameEngine.makeChoiceQuestion(for: c1, pool: tooSmallPool, direction: .direct) == nil,
            "Choice question must return nil with fewer than 4 real cards"
        )

        let c4 = WordCard(term: "la tarte", translationUA: "пиріг", language: .french)
        let fullPool = [c1, c2, c3, c4]

        let qDirect = GameEngine.makeChoiceQuestion(for: c1, pool: fullPool, direction: .direct)
        assertTrue(qDirect != nil)
        assertEqual(qDirect?.prompt, "l'écureuil")
        assertEqual(qDirect?.options.count, 4)
        assertEqual(qDirect?.options[qDirect!.correctIndex], "білка")
        assertEqual(Set(qDirect!.options).count, 4)

        let qReverse = GameEngine.makeChoiceQuestion(for: c1, pool: fullPool, direction: .reverse)
        assertTrue(qReverse != nil)
        assertEqual(qReverse?.prompt, "білка")
        assertEqual(qReverse?.options[qReverse!.correctIndex], "l'écureuil")
        assertTrue(Set(qReverse!.options).isSubset(of: Set(fullPool.map(\.term))), "Options must come strictly from user's real cards")

        let matchCards = GameEngine.makeMatchCards(from: fullPool, count: 5)
        assertEqual(matchCards.count, 4)

        // Leech threshold & weak-word priority selection test
        var leechCards: [WordCard] = []
        for i in 0..<3 {
            leechCards.append(WordCard(
                term: "hard-\(i)",
                translationUA: "складне-\(i)",
                language: .french,
                repetition: 0,
                intervalDays: 1.0,
                easeFactor: 1.3,
                dueDate: now.addingTimeInterval(-3600),
                reviewCount: 6,
                lapseCount: 6
            ))
        }
        assertTrue(leechCards[0].isLeech, "Card with lapseCount >= 5 must be marked as leech")
        assertTrue(!c1.isLeech, "Fresh card must not be leech")

        var masteredCards: [WordCard] = []
        for i in 0..<17 {
            masteredCards.append(WordCard(
                term: "easy-\(i)",
                translationUA: "легке-\(i)",
                language: .french,
                repetition: 8,
                intervalDays: 60.0,
                easeFactor: 2.8,
                dueDate: Date().addingTimeInterval(86_400 * 60),
                reviewCount: 8,
                lapseCount: 0
            ))
        }
        let mixedPool = leechCards + masteredCards
        let round = GameEngine.selectPracticeRound(from: mixedPool, count: 5, now: now)
        let leechIDs = Set(leechCards.map(\.id))
        let pickedLeeches = round.filter { leechIDs.contains($0.id) }.count
        assertTrue(pickedLeeches >= 2, "Priority round must include weak/leech cards, got \(pickedLeeches)")
        print("✓ GameEngine priority & Leech tests passed")
    }

    // 7. WordStore persistence, folder migration & two-way sync merge tests
    do {
        let dir1 = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-A-\(UUID().uuidString)", isDirectory: true)
        let dir2 = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-B-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dir1)
            try? FileManager.default.removeItem(at: dir2)
        }

        let seedStore = WordStore(directoryURL: dir2)
        let existingInDir2 = seedStore.addCard(term: "serendipity", translationUA: "щасливий випадок", language: .english)

        let store1 = WordStore(directoryURL: dir1)
        let added = store1.addCard(
            term: "la boulangerie",
            translationUA: "пекарня",
            englishHint: "bakery",
            example: "Je vais à la boulangerie.",
            language: .french
        )
        assertEqual(store1.cards.count, 1)
        assertEqual(store1.dueCount(), 1)
        assertTrue(store1.findExisting(term: "LA BOULANGERIE", language: .french) != nil)

        store1.gradeCard(id: added.id, grade: .good, mode: .flashcard, now: now)
        store1.settings.autoSpeakOnReveal = false
        store1.settings.flashcardDirection = .reverse
        assertEqual(store1.todayReviewedCount(now: now), 1)
        assertEqual(store1.currentStreakDays(now: now), 1)

        try! store1.changeStorageDirectory(to: dir2)
        assertEqual(store1.cards.count, 2)
        assertTrue(store1.cards.contains(where: { $0.id == added.id }))
        assertTrue(store1.cards.contains(where: { $0.id == existingInDir2.id }))
        assertTrue(!FileManager.default.fileExists(atPath: dir2.appendingPathComponent("Slovo-iPhone.html").path), "Slovo-iPhone.html must no longer be generated")
        assertTrue(!FileManager.default.fileExists(atPath: dir1.appendingPathComponent("words.json").path), "Old directory must be cleaned up after move")

        let mobileCard = WordCard(term: "le matin", translationUA: "ранок", language: .french, createdAt: now, updatedAt: now.addingTimeInterval(500))
        var updatedAdded = store1.cards.first(where: { $0.id == added.id })!
        updatedAdded.translationUA = "пекарня, булочна"
        updatedAdded.updatedAt = Date().addingTimeInterval(120)

        let incoming = SyncPayload(
            cards: [mobileCard, updatedAdded],
            deletedCardIDs: [existingInDir2.id],
            reviewLogs: [],
            settings: nil,
            serverTimestamp: Date()
        )
        let merged = store1.mergeSyncPayload(incoming)
        assertEqual(merged.cards.count, 2)
        assertTrue(!merged.cards.contains(where: { $0.id == existingInDir2.id }), "Deleted card must stay deleted")
        assertEqual(merged.cards.first(where: { $0.id == added.id })?.translationUA, "пекарня, булочна")
        assertTrue(merged.cards.contains(where: { $0.id == mobileCard.id }))
        assertEqual(store1.settings.autoSpeakOnReveal, false, "Mobile sync with nil settings must preserve Mac settings")
        assertEqual(store1.settings.flashcardDirection, .reverse)

        let reloaded = WordStore(directoryURL: dir2)
        assertEqual(reloaded.cards.count, 2)
        assertEqual(reloaded.settings.autoSpeakOnReveal, false, "Settings must persist inside words.json")
        assertEqual(reloaded.settings.flashcardDirection, .reverse)
        assertTrue(!reloaded.cards.contains(where: { $0.id == existingInDir2.id }))

        // Assert storage folder contains only words.json (plus optional backups/ directory)
        let dir2Files = (try! FileManager.default.contentsOfDirectory(atPath: dir2.path)).sorted()
        assertTrue(Set(dir2Files).isSubset(of: ["backups", "words.json"]) && dir2Files.contains("words.json"), "Storage folder must contain only words.json (and optional backups/)")
        print("✓ WordStore migration & merge tests passed")
    }

    // 7a. Rolling Daily Backups (max 5 snapshots) & tag filtering test
    do {
        let bkDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Backups-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: bkDir) }

        let store = WordStore(directoryURL: bkDir)
        let first = store.addCard(term: "bleu", translationUA: "синій", tags: ["A1", "colors"], language: .french)
        assertEqual(store.cards.count, 1)

        // Seed 6 older backup files (total > 5 once today's backup is created)
        let backupsSubdir = bkDir.appendingPathComponent("backups", isDirectory: true)
        try! FileManager.default.createDirectory(at: backupsSubdir, withIntermediateDirectories: true)
        for day in 1...6 {
            let url = backupsSubdir.appendingPathComponent(String(format: "words_2026-11-%02d.json", day))
            try! Data("{}".utf8).write(to: url)
        }

        // Second write triggers daily backup of pre-edit 1-card snapshot and prunes to 5
        _ = store.addCard(term: "rouge", translationUA: "червоний", tags: ["colors"], language: .french)
        let todayName = WordStore.backupFilename(for: Date())
        let todayURL = backupsSubdir.appendingPathComponent(todayName)
        assertTrue(FileManager.default.fileExists(atPath: todayURL.path), "Daily backup file must be created")

        let snapshotBeforeThird = try! SlovoJSON.makeDecoder().decode(SyncPayload.self, from: try! Data(contentsOf: todayURL))
        assertEqual(snapshotBeforeThird.cards.count, 1, "Daily backup must contain pre-edit 1-card snapshot")
        assertEqual(snapshotBeforeThird.cards[0].id, first.id)

        // Third edit on same day must NOT overwrite today's morning snapshot
        _ = store.addCard(term: "le chat", translationUA: "кіт", tags: ["A1", "animals"], language: .french)
        let snapshotAfterThird = try! SlovoJSON.makeDecoder().decode(SyncPayload.self, from: try! Data(contentsOf: todayURL))
        assertEqual(snapshotAfterThird.cards.count, 1, "Same-day edits must preserve first daily backup snapshot")

        let backupFiles = (try! FileManager.default.contentsOfDirectory(atPath: backupsSubdir.path)).sorted()
        assertEqual(backupFiles.count, WordStore.maxDailyBackups, "backups/ must be pruned to strictly 5 files")
        assertTrue(backupFiles.contains(todayName), "Newest daily backup must be kept")
        assertTrue(!backupFiles.contains("words_2026-11-01.json"), "Oldest backup must be pruned")

        // Tag queries
        assertEqual(store.allTags, ["A1", "animals", "colors"])
        assertEqual(store.dueCards(tag: "colors").count, 2)
        assertEqual(store.dueCards(tag: "animals").count, 1)
        assertEqual(store.dueCount(filter: .language(.french), tag: "A1"), 2)
        print("✓ Rolling daily backups (max 5) & tag query tests passed")
    }

    // 7b. Legacy 7-file folder consolidation test (including obsolete Slovo-iPhone.html)
    do {
        let legacyDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Legacy7-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: legacyDir) }
        try! FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)

        let keptCard = WordCard(term: "un croissant", translationUA: "круасан", language: .french, createdAt: now)
        let deletedCard = WordCard(term: "obsolete", translationUA: "застарілий", language: .english, createdAt: now)
        let review = ReviewLogEntry(cardId: keptCard.id, timestamp: now, grade: .good, mode: .flashcard)
        let legacySettings = AppSettings(defaultLanguage: .english, flashcardDirection: .reverse, autoSpeakOnReveal: false)

        let enc = SlovoJSON.makeEncoder()
        try! enc.encode([keptCard, deletedCard]).write(to: legacyDir.appendingPathComponent("words.json"))
        try! enc.encode([keptCard]).write(to: legacyDir.appendingPathComponent("words.backup.json"))
        try! enc.encode([review]).write(to: legacyDir.appendingPathComponent("reviews.json"))
        try! enc.encode([deletedCard.id]).write(to: legacyDir.appendingPathComponent("deleted_ids.json"))
        try! enc.encode(legacySettings).write(to: legacyDir.appendingPathComponent("settings.json"))
        try! Data("{}".utf8).write(to: legacyDir.appendingPathComponent("game_stats.json"))
        try! Data("<html>legacy</html>".utf8).write(to: legacyDir.appendingPathComponent("Slovo-iPhone.html"))

        let migrated = WordStore(directoryURL: legacyDir)
        assertEqual(migrated.cards.count, 1, "Deleted card must be excluded during legacy migration")
        assertEqual(migrated.cards[0].term, "un croissant")
        assertEqual(migrated.reviewLogs.count, 0, "Historical 2023 review log must compact out of reviewLogs")
        assertEqual(migrated.dailyReviewCounts[SpacedRepetition.studyDayKey(for: now)], 1, "Historical 2023 review log must be preserved in dailyReviewCounts")
        assertEqual(migrated.settings.defaultLanguage, .english)
        assertEqual(migrated.settings.flashcardDirection, .reverse)

        let filesAfter = (try! FileManager.default.contentsOfDirectory(atPath: legacyDir.path)).sorted()
        assertEqual(filesAfter, ["backups", "words.json"], "All legacy sidecars including Slovo-iPhone.html must be removed while keeping backups/")
        print("✓ Legacy 7-file folder consolidation test passed")
    }

    // 7c. Portable JSON export/import tests (SyncPayload + legacy [WordCard] + invalid JSON)
    do {
        let dirA = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-ExpA-\(UUID().uuidString)", isDirectory: true)
        let dirB = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-ExpB-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storeA = WordStore(directoryURL: dirA)
        storeA.settings.defaultLanguage = .english
        storeA.settings.flashcardDirection = .reverse
        let c1 = storeA.addCard(term: "bonjour", translationUA: "добрий день", language: .french)
        let c2 = storeA.addCard(term: "ubiquitous", translationUA: "всюдисущий", language: .english)
        storeA.gradeCard(id: c1.id, grade: .good, mode: .flashcard, now: now)

        let exportedData = try! storeA.exportPortableJSON()
        let exportedDecoded = try! SlovoJSON.makeDecoder().decode(SyncPayload.self, from: exportedData)
        assertTrue(exportedDecoded.settings == nil, "Portable JSON export must omit Mac settings")
        assertEqual(exportedDecoded.cards.count, 2)

        let storeB = WordStore(directoryURL: dirB)
        storeB.settings.defaultLanguage = .french
        storeB.settings.flashcardDirection = .direct
        let changedCount = try! storeB.importPortableJSON(exportedData)
        assertEqual(changedCount, 2, "Importing 2 new cards should return 2")
        assertEqual(storeB.cards.count, 2)
        assertEqual(storeB.settings.defaultLanguage, .french, "Portable import must preserve local settings")
        assertEqual(storeB.settings.flashcardDirection, .direct)

        // Update c2 with newer timestamp and re-import
        var updatedC2 = c2
        updatedC2.translationUA = "всюдисущий, поширений"
        updatedC2.updatedAt = Date().addingTimeInterval(300)
        let updatePayload = SyncPayload(cards: [updatedC2], deletedCardIDs: [], reviewLogs: [], settings: nil)
        let updatedCount = try! storeB.importPortableJSON(try! SlovoJSON.makeEncoder().encode(updatePayload))
        assertEqual(updatedCount, 1, "Re-importing 1 newer card should return 1")
        assertEqual(storeB.cards.first(where: { $0.id == c2.id })?.translationUA, "всюдисущий, поширений")

        // Legacy bare [WordCard] array import
        let legacyArrayCard = WordCard(term: "merci", translationUA: "дякую", language: .french)
        let legacyArrayData = try! SlovoJSON.makeEncoder().encode([legacyArrayCard])
        let legacyCount = try! storeB.importPortableJSON(legacyArrayData)
        assertEqual(legacyCount, 1)
        assertEqual(storeB.cards.count, 3)

        // Invalid JSON must throw
        var threw = false
        do {
            _ = try storeB.importPortableJSON(Data("not valid json".utf8))
        } catch {
            threw = true
        }
        assertTrue(threw, "Invalid JSON import must throw")
        print("✓ Portable JSON export/import tests passed")
    }

    // 7d. Duplicate word prevention tests (same language blocked, different language allowed, rename blocked)
    do {
        let dupDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Dup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dupDir) }

        let dupStore = WordStore(directoryURL: dupDir)
        let first = dupStore.addCard(term: "happy", translationUA: "щасливий", language: .english)
        let duplicateAttempt = dupStore.addCard(term: "  Happy ", translationUA: "радісний", language: .english)
        assertEqual(dupStore.cards.count, 1, "Duplicate term in same language must not be added")
        assertEqual(duplicateAttempt.id, first.id, "addCard must return existing card on duplicate")
        assertEqual(dupStore.cards[0].translationUA, "щасливий", "Existing card must remain unchanged")

        _ = dupStore.addCard(term: "happy", translationUA: "щасливий (FR)", language: .french)
        assertEqual(dupStore.cards.count, 2, "Same term in a different language must be allowed")

        var joyful = dupStore.addCard(term: "joyful", translationUA: "радісний", language: .english)
        assertEqual(dupStore.cards.count, 3)
        joyful.term = "HAPPY"
        assertTrue(!dupStore.updateCard(joyful), "Renaming a card to an existing term in the same language must return false")
        assertEqual(dupStore.cards.first(where: { $0.id == joyful.id })?.term, "joyful", "Rejected rename must preserve original term")

        var updatedFirst = first
        updatedFirst.translationUA = "щасливий, радісний"
        assertTrue(dupStore.updateCard(updatedFirst), "Updating a card's own translation must return true")
        assertEqual(dupStore.cards.first(where: { $0.id == first.id })?.translationUA, "щасливий, радісний")
        print("✓ Duplicate word prevention tests passed")
    }

    // 8. Scriptable iPhone script (ios-scriptable/Slovo.js) syntax & quote-safety tests via JavaScriptCore
    do {
        let scriptURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("ios-scriptable/Slovo.js")
        let scriptSource = try! String(contentsOf: scriptURL, encoding: .utf8)

        let expectedHeader = """
        // Variables used by Scriptable.
        // These must be at the very top of the file. Do not edit.
        // icon-color: deep-blue; icon-glyph: book;
        """
        assertTrue(scriptSource.hasPrefix(expectedHeader), "Slovo.js must start with exact Scriptable metadata header")

        let ctx = JSContext()!
        var jsError: String?
        ctx.exceptionHandler = { _, exc in
            jsError = exc?.toString() ?? "Unknown JS exception"
        }

        // 8a. Syntax-check outer Scriptable file without executing main()
        _ = ctx.evaluateScript("(function() {\n" + scriptSource + "\n});")
        assertTrue(jsError == nil, "Outer Slovo.js syntax error: \(jsError ?? "")")

        // 8b. Load definitions (strip trailing main(); call) and render HTML with tricky quotes/apostrophes/$
        let loadable = scriptSource.replacingOccurrences(of: "\nmain();\n", with: "\n")
        _ = ctx.evaluateScript(loadable)
        assertTrue(jsError == nil, "Loading Slovo.js definitions failed: \(jsError ?? "")")

        let testCards = [
            WordCard(term: "un croissant", translationUA: "круасан", tags: ["A1", "food"], language: .french),
            WordCard(term: "l'écureuil", translationUA: "білка ($& \"$1\")", englishHint: "squirrel", tags: ["animals"], language: .french)
        ]
        let payload = SyncPayload(cards: testCards, deletedCardIDs: [], reviewLogs: [])
        let payloadJSON = String(data: try! SlovoJSON.makeEncoder().encode(payload), encoding: .utf8)!
        let payloadArg = payloadJSON.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "'", with: "\\'")
        let htmlVal = ctx.evaluateScript("buildHTML(JSON.parse('\(payloadArg)'))")
        assertTrue(jsError == nil, "buildHTML execution failed: \(jsError ?? "")")
        let html = htmlVal?.toString() ?? ""
        assertTrue(!html.isEmpty, "buildHTML must return non-empty HTML")
        assertTrue(!html.contains("/*__SLOVO_BOOT__*/"), "Boot marker /*__SLOVO_BOOT__*/ must be replaced")
        assertTrue(html.contains("window.__SLOVO_INITIAL_PAYLOAD__"), "Boot script must inject initial payload")
        assertTrue(html.contains("revealStudyCard("), "HTML must use revealStudyCard helper")
        assertTrue(html.contains("speakCard("), "HTML must use speakCard helper")
        assertTrue(html.contains("insertAccentIdx("), "HTML must use index-based insertAccentIdx")
        assertTrue(html.contains("insertSpellAccentIdx("), "HTML must use index-based insertSpellAccentIdx")
        assertTrue(!html.contains("onclick='speak("), "No inline single-quoted speak handlers allowed")
        assertTrue(!html.contains("insertAccent('${"), "No inline character interpolation in insertAccent")
        assertTrue(!html.contains("insertSpellAccent('${"), "No inline character interpolation in insertSpellAccent")
        assertTrue(html.contains("l'écureuil"), "Embedded card term must survive serialization")
        assertTrue(html.contains("$&"), "Literal $& in translation must not be corrupted by replace()")

        // 8c. Extract inner <script>...</script> from rendered HTML, syntax-check it,
        // and verify ZERO inline `state.` references + every inline handler exists on window
        guard let scriptOpen = html.range(of: "<script>"),
              let scriptClose = html.range(of: "</script>", range: scriptOpen.upperBound..<html.endIndex) else {
            assertTrue(false, "Rendered HTML must contain <script>...</script>")
            exit(1)
        }
        let innerJS = String(html[scriptOpen.upperBound..<scriptClose.lowerBound])
        let innerCtx = JSContext()!
        var innerError: String?
        innerCtx.exceptionHandler = { _, exc in
            innerError = exc?.toString() ?? "Unknown inner JS exception"
        }
        _ = innerCtx.evaluateScript("(function() {\n" + innerJS + "\n});")
        assertTrue(innerError == nil, "Inner WebView <script> syntax error: \(innerError ?? "")")

        // 8d. Mock minimal DOM, execute inner script across all tabs/games/modal,
        // assert zero inline `state.` handlers, all referenced functions exist on window, and NFC spelling matches
        let domAuditScript = #"""
        (function() {
          var capturedHTML = [];
          function makeEl(id) {
            return {
              id: id,
              value: "",
              textContent: "",
              style: {},
              classList: { add: function(){}, remove: function(){}, toggle: function(){} },
              setAttribute: function(){},
              setSelectionRange: function(){},
              focus: function(){},
              remove: function(){},
              appendChild: function(){},
              _inner: ""
            };
          }
          var els = {};
          function getEl(id) {
            if (!els[id]) {
              var e = makeEl(id);
              Object.defineProperty(e, "innerHTML", {
                get: function() { return this._inner; },
                set: function(v) { this._inner = String(v || ""); capturedHTML.push(this._inner); }
              });
              els[id] = e;
            }
            return els[id];
          }
          globalThis.window = globalThis;
          globalThis.document = {
            activeElement: null,
            hidden: false,
            documentElement: makeEl("html"),
            getElementById: getEl,
            querySelector: function() { return null; },
            querySelectorAll: function() { return []; },
            createElement: function() { return makeEl("tmp"); },
            addEventListener: function() {}
          };
          globalThis.addEventListener = function() {};
          globalThis.setTimeout = function() { return 1; };
          globalThis.clearTimeout = function() {};
          globalThis.speechSynthesis = { cancel: function(){}, speak: function(){}, getVoices: function(){ return []; } };
          globalThis.SpeechSynthesisUtterance = function(t) { this.text = t; };
        })();
        """#
        // Extract optional boot script right before main <script>
        var bootJS = ""
        if let bootOpen = html.range(of: "<script id=\"slovo-boot\">"),
           let bootClose = html.range(of: "</script>", range: bootOpen.upperBound..<html.endIndex) {
            bootJS = String(html[bootOpen.upperBound..<bootClose.lowerBound])
        }
        _ = innerCtx.evaluateScript(domAuditScript)
        _ = innerCtx.evaluateScript(bootJS)
        _ = innerCtx.evaluateScript(innerJS)
        assertTrue(innerError == nil, "Executing inner WebView script with DOM mock failed: \(innerError ?? "")")

        let auditCheck = #"""
        (function() {
          window.switchTab("add");
          window.switchTab("study");
          window.switchTab("games");
          window.selectGame("pairs");
          window.selectGame("choice");
          window.selectGame("spelling");
          window.switchTab("dict");
          var htmlSamples = [];
          var appEl = document.getElementById("app");
          htmlSamples.push(appEl.innerHTML);
          window.switchTab("add"); htmlSamples.push(appEl.innerHTML);
          window.toggleAddTagsSection(); htmlSamples.push(appEl.innerHTML);
          window.switchTab("study"); htmlSamples.push(appEl.innerHTML);
          window.switchTab("games");
          window.selectGame("pairs"); htmlSamples.push(appEl.innerHTML);
          window.selectGame("choice"); htmlSamples.push(appEl.innerHTML);
          window.selectGame("spelling"); htmlSamples.push(appEl.innerHTML);
          window.switchTab("dict"); htmlSamples.push(appEl.innerHTML);
          var firstCardIdMatch = appEl.innerHTML.match(/openEditModal\('([^']+)'\)/);
          if (firstCardIdMatch && firstCardIdMatch[1]) {
            window.openEditModal(firstCardIdMatch[1]);
          }
          var modalEl = document.getElementById("modalRoot");
          htmlSamples.push(modalEl.innerHTML);
          htmlSamples.push(document.getElementById("tabBar").innerHTML);

          var attrRx = /\bon(?:click|input|keydown|change)\s*=\s*"([^"]*)"/g;
          var callRx = /\b([a-zA-Z_$][a-zA-Z0-9_$]*)\s*\(/g;
          var allowed = { "if": true, "encodeURIComponent": true, "String": true };
          var errors = [];
          for (var i = 0; i < htmlSamples.length; i++) {
            var s = htmlSamples[i] || "";
            var m;
            while ((m = attrRx.exec(s)) !== null) {
              var code = m[1];
              if (/\bstate\./.test(code)) {
                errors.push("Inline handler references private state.: " + code);
              }
              callRx.lastIndex = 0;
              var cm;
              while ((cm = callRx.exec(code)) !== null) {
                var fn = cm[1];
                if (!allowed[fn] && typeof window[fn] !== "function") {
                  errors.push("Missing window handler " + fn + " in: " + code);
                }
              }
            }
          }
          // Verify NFD spelling check matches NFC card
          var nfdSpell = "l'e\u0301cureuil";
          window.switchTab("games");
          window.selectGame("spelling");
          var input = document.getElementById("spellInput");
          if (input) input.value = nfdSpell;
          window.onSpellInput(nfdSpell);
          window.checkSpellAnswer();
          var resultHTML = document.getElementById("app").innerHTML;
          if (!resultHTML.includes("Точний збіг") && !resultHTML.includes("Правильна відповідь:")) {
            errors.push("Spelling check did not render feedback banner after onSpellInput + checkSpellAnswer");
          }
          // Verify duplicate word blocking in Add tab
          var beforeCount = JSON.parse(window.__exportPayloadJSON()).cards.length;
          window.switchTab("add");
          window.setAddLang("fr");
          var termEl = document.getElementById("addTerm");
          var uaEl = document.getElementById("addUA");
          termEl.value = "  UN CROISSANT ";
          uaEl.value = "круасан";
          window.onAddTermInput(termEl.value);
          window.onAddUAInput(uaEl.value);
          if (!document.getElementById("dupWarning").innerHTML.includes("Таке слово вже є у словнику")) {
            errors.push("Duplicate warning missing in Add tab for existing FR word");
          }
          if (!document.getElementById("addSaveBtn").disabled) {
            errors.push("Save button must be disabled for duplicate word");
          }
          window.saveNewCard();
          if (JSON.parse(window.__exportPayloadJSON()).cards.length !== beforeCount) {
            errors.push("saveNewCard must not add duplicate word");
          }
          return JSON.stringify(errors);
        })();
        """#
        let auditOut = innerCtx.evaluateScript(auditCheck)?.toString() ?? "[]"
        assertTrue(innerError == nil, "DOM audit execution failed: \(innerError ?? "")")
        assertEqual(auditOut, "[]", "Slovo.js inline handler audit failed: \(auditOut)")

        print("✓ Scriptable Slovo.js syntax, IIFE handler scope & NFC spelling tests passed (JavaScriptCore)")

        // 9. Android shared UI sync & SlovoAndroid bridge audit (JavaScriptCore)
        let mobileSrcURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("mobile-web/index.html")
        let androidAssetURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("android/app/src/main/assets/index.html")
        let mobileSrc = try! String(contentsOf: mobileSrcURL, encoding: .utf8)
        let androidAsset = try! String(contentsOf: androidAssetURL, encoding: .utf8)
        assertEqual(androidAsset, mobileSrc, "android assets/index.html must match mobile-web/index.html")

        guard let aScriptOpen = androidAsset.range(of: "<script>"),
              let aScriptClose = androidAsset.range(of: "</script>", range: aScriptOpen.upperBound..<androidAsset.endIndex) else {
            assertTrue(false, "Android HTML must contain main <script>...</script>")
            exit(1)
        }
        let aInnerJS = String(androidAsset[aScriptOpen.upperBound..<aScriptClose.lowerBound])
        let aCtx = JSContext()!
        var aError: String?
        aCtx.exceptionHandler = { _, exc in
            aError = exc?.toString() ?? "Unknown Android JS exception"
        }
        _ = aCtx.evaluateScript(domAuditScript)
        let mockAndroidBridge = #"""
        globalThis.__savedCount = 0;
        globalThis.__translateCalls = 0;
        globalThis.__lastTranslateId = 0;
        globalThis.__dailyNewLimit = 20;
        globalThis.SlovoAndroid = {
          readDatabaseJson: function() { return JSON.stringify({ cards: [], deletedCardIDs: [], reviewLogs: [], settings: null }); },
          saveDatabaseJson: function(s) { globalThis.__savedCount++; return true; },
          getDailyNewLimit: function() { return globalThis.__dailyNewLimit; },
          setDailyNewLimit: function(n) { globalThis.__dailyNewLimit = n; },
          speak: function() {},
          translateAsync: function(lang, wantsHint, reqId, query) { globalThis.__translateCalls++; globalThis.__lastTranslateId = reqId; },
          requestImportFile: function() {},
          requestExportFile: function() {}
        };
        """#
        _ = aCtx.evaluateScript(mockAndroidBridge)
        _ = aCtx.evaluateScript(aInnerJS)
        assertTrue(aError == nil, "Android UI boot failed: \(aError ?? "")")

        let aAudit = #"""
        (function() {
          var errors = [];
          window.switchTab("dict");
          var dictHTML = document.getElementById("app").innerHTML;
          if (!dictHTML.includes("triggerAndroidImport()") || !dictHTML.includes("triggerAndroidExport(")) {
            errors.push("Android dictionary must render Import/Export controls");
          }
          window.__onAndroidImportComplete({
            ok: true,
            changed: 1,
            payload: {
              cards: [{ id: "AN1", term: "bonjour", translationUA: "добрий день", language: "fr", tags: ["A1"], createdAt: "2026-12-19T10:00:00Z", updatedAt: "2026-12-19T10:00:00Z" }],
              deletedCardIDs: [],
              reviewLogs: []
            }
          });
          if (!document.getElementById("app").innerHTML.includes("bonjour")) {
            errors.push("Android import callback did not update rendered dictionary");
          }
          if (typeof window.triggerAndroidImport !== "function" || typeof window.triggerAndroidExport !== "function") {
            errors.push("Android import/export window handlers missing");
          }
          if (typeof window.__flushPendingSave !== "function" || typeof window.__closeModalIfOpen !== "function") {
            errors.push("Android lifecycle window hooks missing");
          }
          if (typeof window.onEditTermInput !== "function") {
            errors.push("onEditTermInput handler missing");
          }
          // Verify duplicate blocking on Android UI
          window.switchTab("add");
          window.setAddLang("fr");
          var tEl = document.getElementById("addTerm");
          var uEl = document.getElementById("addUA");
          tEl.value = "  BONJOUR ";
          uEl.value = "привіт";
          window.onAddTermInput(tEl.value);
          window.onAddUAInput(uEl.value);
          if (!document.getElementById("dupWarning").innerHTML.includes("Таке слово вже є у словнику")) {
            errors.push("Android duplicate warning missing for existing FR word");
          }
          if (!document.getElementById("addSaveBtn").disabled) {
            errors.push("Android save button must be disabled for duplicate word");
          }
          window.saveNewCard();
          if (JSON.parse(window.__exportPayloadJSON()).cards.length !== 1) {
            errors.push("Android saveNewCard must not add duplicate word");
          }
          // Verify contractions, punctuation, synonyms, untagged filter & Tag Manager on mobile UI
          window.__onAndroidImportComplete({
            ok: true,
            changed: 3,
            payload: {
              cards: [
                { id: "M1", term: "Hello", translationUA: "привіт", language: "en", tags: ["basics"], createdAt: "2026-12-20T10:00:00Z", updatedAt: "2026-12-20T10:00:00Z" },
                { id: "M2", term: "Hi", translationUA: "привіт", language: "en", tags: ["basics"], createdAt: "2026-12-20T10:01:00Z", updatedAt: "2026-12-20T10:01:00Z" },
                { id: "M3", term: "Where is the restroom?", translationUA: "Де тут туалет?", language: "en", tags: [], createdAt: "2026-12-20T10:02:00Z", updatedAt: "2026-12-20T10:02:00Z" },
                { id: "M4", term: "It is not working", translationUA: "Це не працює", language: "en", tags: ["help"], createdAt: "2026-12-20T10:03:00Z", updatedAt: "2026-12-20T10:03:00Z" }
              ],
              deletedCardIDs: [],
              reviewLogs: []
            }
          });
          window.switchTab("dict");
          window.setTagFilter("__untagged__");
          var untaggedHTML = document.getElementById("app").innerHTML;
          if (!untaggedHTML.includes("Where is the restroom?") || untaggedHTML.includes("Hello")) {
            errors.push("Mobile __untagged__ filter failed");
          }
          window.openTagManager();
          window.onBulkTagInput("trip");
          window.applyBulkTagToFiltered();
          window.setTagFilter("trip");
          if (!document.getElementById("app").innerHTML.includes("Where is the restroom?")) {
            errors.push("applyBulkTagToFiltered did not tag untagged card");
          }
          if (!window.__closeModalIfOpen()) {
            errors.push("__closeModalIfOpen must close Tag Manager");
          }
          window.setTagFilter("");
          window.openTagManager();
          window.startRenameTagIdx(0);
          window.onRenameTagInput("greetings");
          window.saveRenameTagIdx(0);
          var afterRename = JSON.parse(window.__exportPayloadJSON()).cards;
          if (!afterRename.some(function(c) { return c.tags.includes("greetings"); })) {
            errors.push("saveRenameTagIdx failed to rename tag");
          }
          window.closeTagManager();
          window.setLangFilter("all");
          window.setTagFilter("");
          window.switchTab("games");
          window.selectGame("spelling");
          // Test smart EN default after English-only import when draft is clean (settings: null)
          window.onAddTermInput("");
          window.__onAndroidImportComplete({
            ok: true,
            changed: 1,
            payload: {
              cards: [
                { id: "SP1", term: "Do not worry about it", translationUA: "Не хвилюйся через це", language: "en", tags: ["feelings"], createdAt: "2026-12-20T10:00:00Z", updatedAt: "2026-12-20T10:00:00Z" }
              ],
              deletedCardIDs: [],
              reviewLogs: []
            }
          });
          window.switchTab("add");
          var addHTML = document.getElementById("app").innerHTML;
          if (!addHTML.includes("take care")) {
            errors.push("Add tab placeholder must switch to EN example when deck is mostly English");
          }
          // Test LCS diff, stable round counter (1 / N), and retryCurrentSpelling on mobile
          window.switchTab("games");
          window.selectGame("spelling");
          var spInputEl = document.getElementById("spellInput");
          spInputEl.value = "DONOT WORRY ABOUT IT";
          window.onSpellInput(spInputEl.value);
          window.checkSpellAnswer();
          var spHTML = document.getElementById("app").innerHTML;
          if (!spHTML.includes("1 / 1") || spHTML.includes("1 / 2")) {
            errors.push("Spelling counter must stay 1 / 1 after missing question 1");
          }
          if (!spHTML.includes("Правильна відповідь:")) {
            errors.push("Spelling error banner must show 'Правильна відповідь:'");
          }
          if (!spHTML.includes("␣")) {
            errors.push("Missing space must render visible '␣' marker");
          }
          if (!spHTML.includes('<span class="diff-ch diff-ok">w</span>')) {
            errors.push("LCS diff must keep 'worry' green after missed space in DONOT");
          }
          if (!spHTML.includes("retryCurrentSpelling()")) {
            errors.push("Incorrect spelling feedback must include retry button");
          }
          window.retryCurrentSpelling();
          if (document.getElementById("app").innerHTML.includes("Правильна відповідь:")) {
            errors.push("retryCurrentSpelling must unlock input and clear previous result");
          }
          // Verify manual on-demand translation + two-step Enter flow (zero auto-sends while typing)
          globalThis.__translateCalls = 0;
          window.switchTab("add");
          var manualAddHTML = document.getElementById("app").innerHTML;
          if (!manualAddHTML.includes("Перекласти") || manualAddHTML.includes("Автопереклад")) {
            errors.push("Add tab must label button 'Перекласти' instead of 'Автопереклад'");
          }
          var mTermEl = document.getElementById("addTerm");
          var mUAEl = document.getElementById("addUA");
          if (mTermEl) mTermEl.value = "chaton";
          if (mUAEl) mUAEl.value = "";
          window.onAddTermInput("chaton");
          window.setAddLang("fr");
          if (globalThis.__translateCalls !== 0) {
            errors.push("Typing or switching language must trigger 0 automatic translate calls");
          }
          window.onAddTermKeyDown({ key: "Enter", preventDefault: function() {} });
          if (globalThis.__translateCalls !== 1) {
            errors.push("First Enter with empty translation must trigger exactly 1 translate call");
          }
          window.__onTranslateResult({ id: globalThis.__lastTranslateId, ok: true, translationUA: "кошеня", alternativesUA: [] });
          if (mUAEl) mUAEl.value = "кошеня";
          window.onAddTermKeyDown({ key: "Enter", preventDefault: function() {} });
          var afterTwoEnter = JSON.parse(window.__exportPayloadJSON()).cards;
          if (!afterTwoEnter.some(function(c) { return c.term === "chaton" && c.translationUA === "кошеня"; })) {
            errors.push("Second Enter with translation present must save the card");
          }
          // Verify daily new-card limit persists to native Android bridge while keeping settings: null
          window.setDailyNewLimit("10");
          if (globalThis.__dailyNewLimit !== 10) {
            errors.push("Android setDailyNewLimit must persist to SlovoAndroid bridge");
          }
          var exportedAfterLimit = JSON.parse(window.__exportPayloadJSON());
          if (exportedAfterLimit.settings !== null) {
            errors.push("Android export must keep settings: null after changing daily new limit");
          }
          return JSON.stringify(errors);
        })();
        """#
        let aAuditOut = aCtx.evaluateScript(aAudit)?.toString() ?? "[]"
        assertTrue(aError == nil, "Android bridge audit execution failed: \(aError ?? "")")
        assertEqual(aAuditOut, "[]", "Android bridge audit failed: \(aAuditOut)")
        print("✓ Android shared UI sync & SlovoAndroid bridge tests passed (JavaScriptCore)")
    }

    // 10. Punctuation, English contractions, auto-synonyms, cross-UUID JSON merge & Tag Management tests
    do {
        assertEqual(SpellingChecker.check(expected: "Where is the restroom?", actual: "where is the restroom", language: .english), .exact, "Sentence punctuation must be ignored")
        assertEqual(SpellingChecker.check(expected: "What time is check-in?", actual: "what time is check in", language: .english), .exact, "Hyphen and question mark must be ignored")
        assertEqual(SpellingChecker.check(expected: "I am just looking thanks", actual: "I'm just looking, thanks.", language: .english), .exact, "I am <-> I'm + punctuation must match")
        assertEqual(SpellingChecker.check(expected: "It is not working", actual: "It isn't working", language: .english), .exact, "is not <-> isn't must match")
        assertEqual(SpellingChecker.check(expected: "I would like to order", actual: "I'd like to order!", language: .english), .exact, "I would <-> I'd must match")
        assertEqual(SpellingChecker.check(expected: "Let's meet at", actual: "let us meet at", language: .english), .exact, "Let's <-> let us must match")
        assertEqual(SpellingChecker.check(expected: "can't", actual: "cannot", language: .english), .exact, "can't <-> cannot must match")
        assertEqual(SpellingChecker.check(expected: "j'ai", actual: "je ai", language: .french), .incorrect(expected: "j'ai"), "French elision j'ai must stay strict")
        assertEqual(SpellingChecker.check(expected: "Hello / Hi / Hey", actual: "hi", language: .english), .exact, "Slash variants must match any single variant")
        assertEqual(SpellingChecker.check(expected: "Hello", actual: "Hi!", language: .english, acceptedSynonyms: ["Hi", "Hey"]), .synonym(matched: "Hi", expected: "Hello"), "Cross-card synonym must pass")
        assertEqual(SpellingChecker.maskedHint(for: "Hi, ok?", revealedCount: 1), "H_, __?", "maskedHint must keep punctuation visible")

        // LCS characterDiff: missing single space in "DONOT WORRY ABOUT IT" must highlight ONLY the missed space
        let lcsSpaceDiff = SpellingChecker.characterDiff(expected: "Do not worry about it", actual: "DONOT WORRY ABOUT IT")
        let mismatchedPositions = lcsSpaceDiff.enumerated().filter { !$0.element.1 }.map { ($0.offset, $0.element.0) }
        assertEqual(mismatchedPositions.count, 1, "Only the single missing space should be marked wrong, got \(mismatchedPositions)")
        assertEqual(mismatchedPositions[0].0, 2, "Missed space index must be 2")
        assertEqual(mismatchedPositions[0].1, " ", "Mismatched char must be space")

        // LCS characterDiff: omitted optional '?' must stay matched while wrong 'e' is flagged
        let lcsPunctDiff = SpellingChecker.characterDiff(expected: "Could you help me?", actual: "Could you halp me")
        let punctMismatched = lcsPunctDiff.filter { !$0.1 }.map(\.0)
        assertEqual(punctMismatched, ["e"], "Only misspelled 'e' should be marked wrong; omitted '?' is optional")

        // Choice game must never show synonym ("Hi") as a distractor for "Hello"
        let cHello = WordCard(term: "Hello", translationUA: "привіт", language: .english)
        let cHi = WordCard(term: "Hi", translationUA: "привіт", language: .english)
        let cBye = WordCard(term: "Bye", translationUA: "бувай", language: .english)
        let cThanks = WordCard(term: "Thanks", translationUA: "дякую", language: .english)
        let cPlease = WordCard(term: "Please", translationUA: "будь ласка", language: .english)
        if let q = GameEngine.makeChoiceQuestion(for: cHello, pool: [cHello, cHi, cBye, cThanks, cPlease], direction: .reverse) {
            assertTrue(!q.options.contains("Hi"), "Reverse choice must not include synonym Hi alongside Hello")
        } else {
            assertTrue(false, "Expected valid choice question with 3 non-synonym distractors")
        }

        // Cross-UUID JSON merge & Tag management
        let mgDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-TagMgr-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: mgDir) }
        let mgStore = WordStore(directoryURL: mgDir)
        let cardA = mgStore.addCard(term: "Hello", translationUA: "привіт", tags: ["basics", "phrases"], language: .english)
        let cardB = mgStore.addCard(term: "Hi", translationUA: "привіт", tags: ["basics"], language: .english)
        let cardC = mgStore.addCard(term: "How do you spell that?", translationUA: "Як це пишеться?", tags: [], language: .english)

        assertEqual(mgStore.acceptedSynonyms(for: cardA), ["Hi"], "acceptedSynonyms should find matching UA card")
        assertEqual(mgStore.untaggedCount(), 1)
        assertEqual(mgStore.dueCards(tag: WordCard.untaggedFilterValue).map(\.id), [cardC.id])

        // Import same term with punctuation and different UUID -> must merge into cardA, not duplicate
        let incomingPayload = SyncPayload(
            cards: [WordCard(id: UUID(), term: "Hello?", translationUA: "привіт!", tags: ["basics", "phrases"], language: .english, updatedAt: Date().addingTimeInterval(60))],
            deletedCardIDs: [],
            reviewLogs: []
        )
        let encData = try! SlovoJSON.makeEncoder().encode(incomingPayload)
        _ = try! mgStore.importPortableJSON(encData)
        assertEqual(mgStore.cards.count, 3, "Cross-UUID import with same normalized term must not duplicate")

        // Rename & merge tags
        assertEqual(mgStore.renameTag(from: "phrases", to: "basics"), 1, "Rename into existing tag must merge")
        assertEqual(mgStore.tagCounts().first?.tag, "basics")
        assertEqual(mgStore.tagCounts().first?.count, 2)
        assertEqual(mgStore.addTag("clarification", toCardIDs: Set([cardC.id])), 1)
        assertEqual(mgStore.untaggedCount(), 0)
        assertEqual(mgStore.removeTag("basics"), 2)
        assertTrue(!mgStore.allTags.contains("basics"), "Removed tag must disappear")
        assertEqual(mgStore.cards.first(where: { $0.id == cardB.id })?.tags, [])

        print("✓ Punctuation, contractions, synonyms, cross-UUID merge & Tag Manager tests passed")
    }

    // 11. Timestamped tombstones (90d TTL, max 500, legacy migration) & reviewLogs compaction (14d)
    do {
        let cal = Calendar.current
        let now = Date()
        let oldDeletedID = UUID()
        let recentDeletedID = UUID()
        let keptCardID = UUID()
        let expiredTombstoneCardID = UUID()
        let legacyServerTs = cal.date(byAdding: .day, value: -10, to: now)!
        let oldDeletedAt = cal.date(byAdding: .day, value: -95, to: now)!

        // Legacy deletedCardIDs decodes into deletedCards and re-encodes WITHOUT deletedCardIDs
        let isoFmt = ISO8601DateFormatter()
        let legacyJSON = """
        {
          "cards": [
            {
              "id": "\(recentDeletedID.uuidString)",
              "term": "supprimé",
              "translationUA": "видалене",
              "language": "fr",
              "createdAt": "\(isoFmt.string(from: legacyServerTs))",
              "updatedAt": "\(isoFmt.string(from: legacyServerTs))"
            },
            {
              "id": "\(keptCardID.uuidString)",
              "term": "gardé",
              "translationUA": "збережене",
              "language": "fr",
              "createdAt": "\(isoFmt.string(from: legacyServerTs))",
              "updatedAt": "\(isoFmt.string(from: legacyServerTs))"
            }
          ],
          "deletedCardIDs": ["\(recentDeletedID.uuidString)"],
          "reviewLogs": [],
          "serverTimestamp": "\(isoFmt.string(from: legacyServerTs))"
        }
        """
        let compDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Compact-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: compDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: compDir) }
        let compWordsURL = compDir.appendingPathComponent("words.json")
        try! legacyJSON.data(using: .utf8)!.write(to: compWordsURL)

        let compStore = WordStore(directoryURL: compDir)
        assertEqual(compStore.cards.map(\.id), [keptCardID], "Legacy deletedCardIDs must filter out deleted card")
        assertTrue(compStore.deletedCards[recentDeletedID] != nil, "Legacy deletedCardIDs must migrate into deletedCards")
        let rewritten = try! String(contentsOf: compWordsURL, encoding: .utf8)
        assertTrue(rewritten.contains("\"deletedCards\""), "Rewritten words.json must emit deletedCards")
        assertTrue(!rewritten.contains("\"deletedCardIDs\""), "Rewritten words.json must NOT emit legacy deletedCardIDs")

        // Prune >90d tombstones BEFORE filtering cards on merge; keep <90d tombstones
        let expiredTombstonePayload = SyncPayload(
            cards: [
                WordCard(id: expiredTombstoneCardID, term: "ressuscité", translationUA: "відновлене", language: .french),
                WordCard(id: recentDeletedID, term: "supprimé", translationUA: "видалене", language: .french)
            ],
            deletedCards: [
                DeletedCardRecord(id: oldDeletedID, deletedAt: oldDeletedAt),
                DeletedCardRecord(id: expiredTombstoneCardID, deletedAt: oldDeletedAt)
            ],
            reviewLogs: [],
            settings: nil,
            serverTimestamp: now
        )
        _ = compStore.mergeSyncPayload(expiredTombstonePayload, persistAfter: false, now: now)
        assertTrue(compStore.deletedCards[oldDeletedID] == nil, "Tombstone older than 90 days must be pruned")
        assertTrue(compStore.deletedCards[expiredTombstoneCardID] == nil, "Expired tombstone must be pruned")
        assertTrue(compStore.deletedCards[recentDeletedID] != nil, "Tombstone younger than 90 days must be retained")
        assertTrue(compStore.cards.contains(where: { $0.id == expiredTombstoneCardID }), "Card matching >90d tombstone must not be blocked after TTL")
        assertTrue(!compStore.cards.contains(where: { $0.id == recentDeletedID }), "Card matching active <90d tombstone must stay deleted")

        // 20-day streak spanning compacted dailyReviewCounts (days 15..19) + detailed reviewLogs (days 0..14)
        var streakLogs: [ReviewLogEntry] = []
        let todayStudy = SpacedRepetition.studyDayStart(for: now, calendar: cal)
        for dayOffset in 0...19 {
            let ts = cal.date(byAdding: .day, value: -dayOffset, to: todayStudy)!.addingTimeInterval(3600)
            streakLogs.append(ReviewLogEntry(cardId: keptCardID, timestamp: ts, grade: .good, mode: .flashcard))
            if dayOffset == 16 {
                // Extra review on day 16 to verify count == 2 after compaction
                streakLogs.append(ReviewLogEntry(cardId: keptCardID, timestamp: ts.addingTimeInterval(120), grade: .easy, mode: .flashcard))
            }
        }
        let day16Key = SpacedRepetition.studyDayKey(for: cal.date(byAdding: .day, value: -16, to: todayStudy)!.addingTimeInterval(3600), calendar: cal)
        let uncompactedPayload = SyncPayload(cards: [], deletedCards: [], reviewLogs: streakLogs, dailyReviewCounts: [:], settings: nil, serverTimestamp: now)
        _ = compStore.mergeSyncPayload(uncompactedPayload, persistAfter: false, now: now)

        assertEqual(compStore.reviewLogs.count, 15, "Days 0..14 must stay as detailed reviewLogs")
        assertEqual(compStore.dailyReviewCounts[day16Key], 2, "Day 16 must compact to count 2")
        assertEqual(compStore.dailyReviewCounts.count, 5, "Days 15..19 must compact into 5 dailyReviewCounts entries")
        assertEqual(compStore.currentStreakDays(now: now), 20, "20-day streak must span dailyReviewCounts + reviewLogs")

        // Idempotent merge: re-merging the uncompacted payload must NOT double-count day 16
        _ = compStore.mergeSyncPayload(uncompactedPayload, persistAfter: false, now: now)
        assertEqual(compStore.dailyReviewCounts[day16Key], 2, "Re-merging uncompacted logs must stay idempotent (no double count)")
        assertEqual(compStore.reviewLogs.count, 15, "Re-merging uncompacted logs must keep 15 detailed logs")

        // Mobile JavaScriptCore check for deletedCards, legacy migration, compaction & streakDays
        let mobileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("mobile-web/index.html")
        let mobileHTML = try! String(contentsOf: mobileURL, encoding: .utf8)
        let startTag = "<script>"
        let endTag = "</script>"
        let sRange = mobileHTML.range(of: startTag, options: .backwards)!
        let eRange = mobileHTML.range(of: endTag, options: .backwards)!
        let mJS = String(mobileHTML[sRange.upperBound..<eRange.lowerBound])

        let mCtx = JSContext()!
        var mError: String?
        mCtx.exceptionHandler = { _, exc in mError = exc?.toString() ?? "Unknown JS exception" }
        _ = mCtx.evaluateScript("""
        var globalThis = this;
        globalThis.localStorage = { getItem: function() { return null; }, setItem: function() {}, removeItem: function() {} };
        globalThis.setTimeout = function() { return 0; };
        globalThis.clearTimeout = function() {};
        globalThis.__els = {};
        globalThis.document = {
          getElementById: function(id) {
            if (!globalThis.__els[id]) {
              globalThis.__els[id] = { innerHTML: "", value: "", style: {}, focus: function() {}, classList: { add: function(){}, remove: function(){} } };
            }
            return globalThis.__els[id];
          },
          createElement: function() { return { style: {}, remove: function() {}, setAttribute: function() {} }; },
          documentElement: { appendChild: function() {} },
          addEventListener: function() {},
          hidden: false
        };
        globalThis.window = globalThis;
        globalThis.location = { href: "" };
        globalThis.addEventListener = function() {};
        globalThis.speechSynthesis = { cancel: function() {}, speak: function() {} };
        """)

        let oldMs = Int64(oldDeletedAt.timeIntervalSince1970 * 1000)
        let recentMs = Int64(legacyServerTs.timeIntervalSince1970 * 1000)
        var jsLogsArr: [String] = []
        for dayOffset in 0...19 {
            let ts = cal.date(byAdding: .day, value: -dayOffset, to: todayStudy)!.addingTimeInterval(3600)
            jsLogsArr.append("{\"id\":\"L\(dayOffset)\",\"cardId\":\"C1\",\"timestamp\":\"\(isoFmt.string(from: ts))\",\"grade\":3,\"mode\":\"flashcard\"}")
        }
        let bootPayloadJS = """
        window.__SLOVO_INITIAL_PAYLOAD__ = {
          cards: [
            { id: "C1", term: "keep", translationUA: "залишити", language: "en", createdAt: "\(isoFmt.string(from: legacyServerTs))", updatedAt: "\(isoFmt.string(from: legacyServerTs))" },
            { id: "C2", term: "deleteMe", translationUA: "видалити", language: "en", createdAt: "\(isoFmt.string(from: legacyServerTs))", updatedAt: "\(isoFmt.string(from: legacyServerTs))" }
          ],
          deletedCards: [
            { id: "OLD", deletedAt: "\(isoFmt.string(from: Date(timeIntervalSince1970: Double(oldMs) / 1000)))" }
          ],
          deletedCardIDs: ["LEG"],
          reviewLogs: [\(jsLogsArr.joined(separator: ","))],
          dailyReviewCounts: {},
          serverTimestamp: "\(isoFmt.string(from: Date(timeIntervalSince1970: Double(recentMs) / 1000)))"
        };
        """
        _ = mCtx.evaluateScript(bootPayloadJS)
        _ = mCtx.evaluateScript(mJS)
        assertTrue(mError == nil, "Mobile compaction JS boot failed: \(mError ?? "")")

        let mAudit = #"""
        (function() {
          var errors = [];
          window.deleteCardById("C2");
          var exported = JSON.parse(window.__exportPayloadJSON());
          if ("deletedCardIDs" in exported) errors.push("Export must omit deletedCardIDs");
          var ids = (exported.deletedCards || []).map(function(r) { return r.id; });
          if (ids.indexOf("OLD") !== -1) errors.push("Old >90d tombstone must be pruned");
          if (ids.indexOf("LEG") === -1) errors.push("Legacy deletedCardIDs must migrate into deletedCards");
          if (ids.indexOf("C2") === -1) errors.push("deleteCardById must add { id, deletedAt } tombstone");
          if ((exported.reviewLogs || []).length !== 15) errors.push("Expected 15 kept reviewLogs, got " + (exported.reviewLogs || []).length);
          if (Object.keys(exported.dailyReviewCounts || {}).length !== 5) errors.push("Expected 5 compacted dailyReviewCounts, got " + Object.keys(exported.dailyReviewCounts || {}).length);
          window.switchTab("dict");
          var dictHTML = document.getElementById("app").innerHTML;
          if (!dictHTML.includes('>20</div><div class="stat-lbl">Серія</div>')) errors.push("Dictionary stats must show 20-day streak across dailyReviewCounts + reviewLogs");
          return JSON.stringify(errors);
        })();
        """#
        let mAuditOut = mCtx.evaluateScript(mAudit)?.toString() ?? "[]"
        assertTrue(mError == nil, "Mobile compaction audit error: \(mError ?? "")")
        assertEqual(mAuditOut, "[]", "Mobile compaction audit failed: \(mAuditOut)")

        print("✓ Timestamped tombstones (90d TTL, legacy migration) & reviewLogs compaction (14d) tests passed")
    }

    // 12. Security, data-integrity & audit regression tests
    do {
        // 12a. Corrupt words.json must NEVER be wiped and must be quarantined (+ backup recovery)
        let corruptDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Corrupt-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: corruptDir) }
        let corruptURL = corruptDir.appendingPathComponent("words.json")
        let brokenJSON = "{ broken json!!!"
        try! Data(brokenJSON.utf8).write(to: corruptURL)

        let corruptStore = WordStore(directoryURL: corruptDir)
        assertTrue(corruptStore.lastLoadError != nil, "Corrupt words.json must surface lastLoadError")
        assertEqual(try! String(contentsOf: corruptURL, encoding: .utf8), brokenJSON, "Unrecovered corrupt words.json must NOT be overwritten on launch")
        let cFiles = try! FileManager.default.contentsOfDirectory(atPath: corruptDir.path)
        assertTrue(cFiles.contains(where: { $0.hasPrefix("words.corrupt_") }), "Corrupt words.json must be copied to words.corrupt_*.json")

        // Recovery from rolling backup when words.json is corrupt
        let recDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Recover-\(UUID().uuidString)", isDirectory: true)
        let recBackups = recDir.appendingPathComponent("backups", isDirectory: true)
        try! FileManager.default.createDirectory(at: recBackups, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: recDir) }
        let goodCard = WordCard(term: "sauvé", translationUA: "врятоване", language: .french)
        let goodPayload = SyncPayload(cards: [goodCard], deletedCards: [], reviewLogs: [], settings: AppSettings())
        try! SlovoJSON.makeEncoder().encode(goodPayload).write(to: recBackups.appendingPathComponent("words_2026-12-20.json"))
        try! Data(brokenJSON.utf8).write(to: recDir.appendingPathComponent("words.json"))
        let recStore = WordStore(directoryURL: recDir)
        assertEqual(recStore.cards.map(\.id), [goodCard.id], "Corrupt words.json must recover from newest rolling backup")

        // 12b. LossyElement per-card resilient decoding (unknown future language must not drop valid cards)
        let isoNow = ISO8601DateFormatter().string(from: Date())
        let futureCardJSON = """
        {
          "cards": [
            { "id": "\(UUID().uuidString)", "term": "dzień dobry", "translationUA": "добрий день", "language": "pl", "createdAt": "\(isoNow)", "updatedAt": "\(isoNow)" },
            { "id": "\(goodCard.id.uuidString)", "term": "sauvé", "translationUA": "врятоване", "language": "fr", "createdAt": "\(isoNow)", "updatedAt": "\(isoNow)" }
          ],
          "deletedCards": [],
          "reviewLogs": []
        }
        """
        let decodedFuture = try! SlovoJSON.makeDecoder().decode(SyncPayload.self, from: Data(futureCardJSON.utf8))
        assertEqual(decodedFuture.cards.map(\.id), [goodCard.id], "Unknown language card must be skipped without failing entire SyncPayload")

        // 12c. Pre-save external modification merge (Quick Add / saveDatabase must not wipe external iCloud changes)
        let syncDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-PreSave-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: syncDir) }
        let macStore = WordStore(directoryURL: syncDir)
        _ = macStore.addCard(term: "bonjour", translationUA: "привіт", language: .french)
        let extCard = WordCard(term: "merci", translationUA: "дякую", language: .french, createdAt: Date().addingTimeInterval(2), updatedAt: Date().addingTimeInterval(2))
        let extPayload = SyncPayload(cards: macStore.cards + [extCard], deletedCards: [], reviewLogs: [], settings: macStore.settings, serverTimestamp: Date().addingTimeInterval(2))
        let syncWordsURL = syncDir.appendingPathComponent("words.json")
        try! SlovoJSON.makeEncoder().encode(extPayload).write(to: syncWordsURL)
        try! FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(10)], ofItemAtPath: syncWordsURL.path)
        _ = macStore.addCard(term: "au revoir", translationUA: "до побачення", language: .french)
        assertTrue(macStore.cards.contains(where: { $0.term == "merci" }), "Pre-save merge must keep externally added card")
        assertTrue(macStore.cards.contains(where: { $0.term == "au revoir" }), "Pre-save merge must also save local card")

        // 12d. Cross-UUID merge must tombstone absorbed UUID so deleted word never resurrects
        let zombieDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Zombie-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: zombieDir) }
        let zStore = WordStore(directoryURL: zombieDir)
        let zLocal = zStore.addCard(term: "bonjour", translationUA: "привіт", language: .french)
        let absorbedID = UUID()
        let zRemote = WordCard(id: absorbedID, term: "Bonjour!", translationUA: "добрий день", language: .french, updatedAt: Date().addingTimeInterval(30))
        _ = zStore.mergeSyncPayload(SyncPayload(cards: [zRemote], deletedCards: [], reviewLogs: []), persistAfter: false)
        assertTrue(zStore.deletedCards[absorbedID] != nil, "Absorbed cross-UUID must be tombstoned")
        zStore.deleteCard(id: zLocal.id)
        _ = zStore.mergeSyncPayload(SyncPayload(cards: [zRemote], deletedCards: [], reviewLogs: []), persistAfter: false)
        assertEqual(zStore.cards.count, 0, "Deleted cross-UUID card must NOT resurrect on re-merge")

        // 12e. LanguageDetector English prefixes fix (step 2 copy-paste bug)
        assertEqual(LanguageDetector.detect("the restaurant"), .english, "English prefix 'the ' must classify as English")
        assertEqual(LanguageDetector.detect("to sabotage"), .english, "English prefix 'to ' must classify as English")

        // 12f. Inline slash variants vs spaced slash phrases
        assertEqual(SpellingChecker.check(expected: "il/elle a faim", actual: "il", language: .french), .incorrect(expected: "il/elle a faim"), "Inline slash phrase must not accept bare pronoun")
        assertEqual(SpellingChecker.check(expected: "il/elle a faim", actual: "il a faim", language: .french), .exact, "Inline slash phrase must accept 'il a faim'")
        assertEqual(SpellingChecker.check(expected: "il/elle a faim", actual: "elle a faim", language: .french), .exact, "Inline slash phrase must accept 'elle a faim'")
        assertEqual(SpellingChecker.check(expected: "Hello / Hi / Hey", actual: "hi", language: .english), .exact, "Spaced slash variants must still accept single greeting")

        // 12g. TSV import NFC normalization
        let nfdTsv = "cafe\u{0301}\tкава\t\tfr\tfood\n"
        let tsvCards = TSVCodec.importSeparatedText(nfdTsv)
        assertEqual(Array(tsvCards[0].term.utf8), Array("caf\u{00E9}".utf8), "TSV import must normalize NFD to NFC")

        // 12h. Mobile JavaScriptCore regression audit (non-UUID ID, inline slash, empty UA synonym)
        let rMobileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("mobile-web/index.html")
        let rMobileHTML = try! String(contentsOf: rMobileURL, encoding: .utf8)
        let rsRange = rMobileHTML.range(of: "<script>", options: .backwards)!
        let reRange = rMobileHTML.range(of: "</script>", options: .backwards)!
        let rJS = String(rMobileHTML[rsRange.upperBound..<reRange.lowerBound])
        let rCtx = JSContext()!
        var rErr: String?
        rCtx.exceptionHandler = { _, exc in rErr = exc?.toString() ?? "JS error" }
        _ = rCtx.evaluateScript("""
        var globalThis = this;
        globalThis.__els = {};
        globalThis.localStorage = { getItem: function() { return null; }, setItem: function() {}, removeItem: function() {} };
        globalThis.setTimeout = function() { return 0; };
        globalThis.clearTimeout = function() {};
        globalThis.document = {
          getElementById: function(id) {
            if (!globalThis.__els[id]) globalThis.__els[id] = { innerHTML: "", value: "", style: {}, focus: function() {}, classList: { add: function(){}, remove: function(){} } };
            return globalThis.__els[id];
          },
          createElement: function() { return { style: {}, remove: function() {}, setAttribute: function() {} }; },
          documentElement: { appendChild: function() {} },
          addEventListener: function() {},
          hidden: false
        };
        globalThis.window = globalThis;
        globalThis.location = { href: "" };
        globalThis.addEventListener = function() {};
        globalThis.speechSynthesis = { cancel: function() {}, speak: function() {} };
        window.__SLOVO_INITIAL_PAYLOAD__ = {
          cards: [
            { id: "card_01", term: "je suis prêt/prête", translationUA: "(f)", tags: ["slash_only"], language: "fr", createdAt: "\(isoNow)", updatedAt: "\(isoNow)" },
            { id: "card_02", term: "chat", translationUA: "(m)", language: "fr", createdAt: "\(isoNow)", updatedAt: "\(isoNow)" }
          ],
          deletedCards: [],
          reviewLogs: []
        };
        """)
        _ = rCtx.evaluateScript(rJS)
        let rOut = rCtx.evaluateScript(#"""
        (function() {
          var errors = [];
          window.setTagFilter("slash_only");
          window.switchTab("games");
          window.selectGame("spelling");
          var input = document.getElementById("spellInput");
          if (input) input.value = "prête";
          window.onSpellInput("prête");
          window.checkSpellAnswer();
          if (!document.getElementById("app").innerHTML.includes("Правильна відповідь:")) {
            errors.push("Inline slash must reject bare 'prête'");
          }
          window.retryCurrentSpelling();
          if (input) input.value = "chat";
          window.onSpellInput("chat");
          window.checkSpellAnswer();
          if (!document.getElementById("app").innerHTML.includes("Правильна відповідь:")) {
            errors.push("Empty-normalized translationUA '(f)'/'(m)' must not match unrelated card as synonym");
          }
          window.retryCurrentSpelling();
          if (input) input.value = "je suis prête";
          window.onSpellInput("je suis prête");
          window.checkSpellAnswer();
          if (document.getElementById("app").innerHTML.includes("Правильна відповідь:")) {
            errors.push("Inline slash must accept full phrase 'je suis prête'");
          }
          window.setTagFilter("");
          window.deleteCardById("card_01");
          var exp = JSON.parse(window.__exportPayloadJSON());
          if (exp.cards.length !== 1 || exp.cards[0].id !== "card_02") {
            errors.push("Non-UUID id 'card_01' must delete cleanly");
          }
          return JSON.stringify(errors);
        })();
        """#)?.toString() ?? "[]"
        assertTrue(rErr == nil, "Mobile regression JS error: \(rErr ?? "")")
        assertEqual(rOut, "[]", "Mobile regression audit failed: \(rOut)")

        print("✓ Security, data-integrity & audit regression tests passed")
    }

    // 13. Daily new-card limit, French gender/article game, StudyAnalytics, sorting & 1-click backup restore
    do {
        let cal = Calendar.current
        let now = Date()

        // 13a. Daily new-card limit (keeps ALL scheduled reviews unlimited, caps new cards)
        let limDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-DailyLimit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: limDir) }
        let limStore = WordStore(directoryURL: limDir)
        limStore.settings.dailyNewCardsLimit = 10

        var addedNew: [WordCard] = []
        for i in 1...25 {
            addedNew.append(limStore.addCard(term: "word\(i)", translationUA: "слово\(i)", language: .english))
        }
        // Turn 3 cards into overdue scheduled reviews
        for idx in 0..<3 {
            var rev = addedNew[idx]
            rev.reviewCount = 2
            rev.repetition = 2
            rev.intervalDays = 3
            rev.dueDate = now.addingTimeInterval(-3600)
            rev.lastReviewedAt = now.addingTimeInterval(-86_400 * 3)
            _ = limStore.updateCard(rev)
        }
        // Remaining 22 are brand-new due cards; limit 10 -> 3 reviews + 10 new = 13 due, 12 queued
        let checkNow = Date().addingTimeInterval(1)
        assertEqual(limStore.dueCards(now: checkNow).count, 13, "Must show all 3 reviews + 10 new cards")
        assertEqual(limStore.dueCount(now: checkNow), 13, "dueCount must match limited queue")
        assertEqual(limStore.queuedNewCardsCount(now: checkNow), 12, "12 new cards must wait in queue")

        // Grading 1 new card twice (Again + Good) counts as 1 unique new card studied today
        let newCardID = addedNew[10].id
        limStore.gradeCard(id: newCardID, grade: .again, mode: .flashcard, now: checkNow)
        limStore.gradeCard(id: newCardID, grade: .good, mode: .flashcard, now: checkNow.addingTimeInterval(30))
        assertEqual(limStore.todayNewCardsStudiedCount(now: checkNow), 1, "Double-grading same new card must count as 1 new card today")
        assertEqual(limStore.remainingNewCardsQuota(now: checkNow), 9, "Quota must drop from 10 to 9")

        // Bonus +10 unlocks 10 more
        limStore.addExtraNewCardsForToday(10, now: checkNow)
        assertEqual(limStore.remainingNewCardsQuota(now: checkNow), 19, "Bonus +10 must increase quota to 19")

        // Limit 0 = unlimited
        limStore.settings.dailyNewCardsLimit = 0
        assertEqual(limStore.remainingNewCardsQuota(now: checkNow), nil, "0 must mean unlimited")
        assertEqual(limStore.queuedNewCardsCount(now: checkNow), 0, "0 limit must queue 0 new cards")

        // 13b. French gender detection & article (le/la) quiz
        let frMasc1 = WordCard(term: "le croissant", translationUA: "круасан", language: .french)
        let frMasc2 = WordCard(term: "un chat", translationUA: "кіт", language: .french)
        let frFem1 = WordCard(term: "la boulangerie", translationUA: "пекарня", language: .french)
        let frFem2 = WordCard(term: "une table", translationUA: "стіл", language: .french)
        let frAmb1 = WordCard(term: "l'écureuil", translationUA: "білка", language: .french)
        let frAmb2 = WordCard(term: "les amis", translationUA: "друзі", language: .french)
        let frMarked = WordCard(term: "l'arbre (m)", translationUA: "дерево", language: .french)
        let enWord = WordCard(term: "the table", translationUA: "стіл", language: .english)

        assertEqual(frMasc1.frenchGender, .masculine)
        assertEqual(frMasc2.frenchGender, .masculine)
        assertEqual(frFem1.frenchGender, .feminine)
        assertEqual(frFem2.frenchGender, .feminine)
        assertEqual(frAmb1.frenchGender, nil, "Ambiguous l' without marker must be nil")
        assertEqual(frAmb2.frenchGender, nil, "Ambiguous les without marker must be nil")
        assertEqual(frMarked.frenchGender, .masculine, "Explicit (m) must detect masculine")
        assertEqual(enWord.frenchGender, nil, "English cards must not show French gender")

        // 13c. StudyAnalytics (heatmap, stage breakdown, 7-day forecast)
        let todayStart = SpacedRepetition.studyDayStart(for: now, calendar: cal)
        let oldKey = SpacedRepetition.studyDayKey(for: cal.date(byAdding: .day, value: -20, to: todayStart)!, calendar: cal)
        let logToday = ReviewLogEntry(cardId: frMasc1.id, timestamp: now, grade: .good, mode: .flashcard)
        let hm = StudyAnalytics.buildHeatmap(reviewLogs: [logToday], dailyReviewCounts: [oldKey: 12], weeks: 16, now: now, calendar: cal)
        assertTrue(hm.first(where: { $0.id == oldKey })?.count == 12, "Heatmap must include compacted dailyReviewCounts")
        assertTrue(hm.last?.count == 1, "Heatmap must include today's review log")
        assertTrue(hm.first(where: { $0.id == oldKey })?.intensity == 2, "12 reviews must map to intensity 2")

        let sNew = WordCard(term: "a", translationUA: "а", language: .english, dueDate: now, reviewCount: 0)
        let sLearn = WordCard(term: "b", translationUA: "б", language: .english, intervalDays: 3, dueDate: cal.date(byAdding: .day, value: 2, to: todayStart)!.addingTimeInterval(3600), reviewCount: 1)
        let sFam = WordCard(term: "c", translationUA: "в", language: .english, intervalDays: 10, dueDate: now.addingTimeInterval(-600), reviewCount: 3)
        let sMast = WordCard(term: "d", translationUA: "г", language: .english, intervalDays: 30, dueDate: cal.date(byAdding: .day, value: 15, to: todayStart)!, reviewCount: 6)
        let bd = StudyAnalytics.stageBreakdown(cards: [sNew, sLearn, sFam, sMast])
        assertEqual(bd.newCount, 1)
        assertEqual(bd.learningCount, 1)
        assertEqual(bd.familiarCount, 1)
        assertEqual(bd.masteredCount, 1)

        let fc = StudyAnalytics.forecast(cards: [sNew, sLearn, sFam, sMast], days: 7, dailyNewLimit: 10, todayNewStudied: 0, now: now, calendar: cal)
        assertEqual(fc[0].reviewCount, 1, "Day 0 must include overdue review sFam")
        assertEqual(fc[0].newQueuedCount, 1, "Day 0 must include 1 queued new card")
        assertEqual(fc[2].reviewCount, 1, "Day 2 must include sLearn")

        // 13d. DictionarySortOrder
        let hardCard = WordCard(term: "zebra", translationUA: "зебра", language: .english, easeFactor: 1.5, lapseCount: 6, createdAt: now.addingTimeInterval(-100))
        let easyCard = WordCard(term: "apple", translationUA: "яблуко", language: .english, easeFactor: 2.6, dueDate: now.addingTimeInterval(-300), reviewCount: 2, lapseCount: 0, createdAt: now)
        assertEqual(DictionarySortOrder.sort([hardCard, easyCard], by: .alphabetical).first?.term, "apple")
        assertEqual(DictionarySortOrder.sort([hardCard, easyCard], by: .hardest).first?.term, "zebra")
        assertEqual(DictionarySortOrder.sort([hardCard, easyCard], by: .newest).first?.term, "apple")
        assertEqual(DictionarySortOrder.sort([hardCard, easyCard], by: .dueSoonest).first?.term, "apple")

        // 13e. 1-click backup listing, preview, restore & safety copy (+ path traversal rejected)
        let bkDir = FileManager.default.temporaryDirectory.appendingPathComponent("SlovoTests-Restore-\(UUID().uuidString)", isDirectory: true)
        let bkSub = bkDir.appendingPathComponent("backups", isDirectory: true)
        try! FileManager.default.createDirectory(at: bkSub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bkDir) }

        let oldBkCard = WordCard(term: "ancien", translationUA: "давній", language: .french)
        let oldBkPayload = SyncPayload(cards: [oldBkCard], deletedCards: [], reviewLogs: [], settings: AppSettings())
        try! SlovoJSON.makeEncoder().encode(oldBkPayload).write(to: bkSub.appendingPathComponent("words_2026-12-10.json"))

        let curCard = WordCard(term: "nouveau", translationUA: "новий", language: .french)
        let curPayload = SyncPayload(cards: [curCard], deletedCards: [], reviewLogs: [], settings: AppSettings())
        try! SlovoJSON.makeEncoder().encode(curPayload).write(to: bkDir.appendingPathComponent("words.json"))

        let bkStore = WordStore(directoryURL: bkDir)
        let list = bkStore.listDailyBackups()
        assertTrue(list.contains(where: { $0.id == "words_2026-12-10.json" && $0.cardCount == 1 }), "Must list daily backup with cardCount 1")
        assertTrue(bkStore.previewBackup(filename: "../words.json") == nil, "Path traversal must be blocked in previewBackup")

        var threwTraversal = false
        do { _ = try bkStore.restoreFromBackup(filename: "../words.json") } catch { threwTraversal = true }
        assertTrue(threwTraversal, "Path traversal must throw in restoreFromBackup")

        let restoredCount = try! bkStore.restoreFromBackup(filename: "words_2026-12-10.json")
        assertEqual(restoredCount, 1)
        assertEqual(bkStore.cards.map(\.term), ["ancien"], "Restore must replace cards with snapshot")
        let safetyList = bkStore.listDailyBackups()
        assertTrue(safetyList.contains(where: { $0.isPreRestoreSafetyCopy && $0.cardCount == 1 }), "Pre-restore safety copy must be saved")
        _ = try! bkStore.restoreFromBackup(filename: "words_before_restore.json")
        assertEqual(bkStore.cards.map(\.term), ["nouveau"], "Restoring safety copy must revert cleanly")

        // 13f. Mobile JavaScriptCore audit for all new features
        let fMobileURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("mobile-web/index.html")
        let fMobileHTML = try! String(contentsOf: fMobileURL, encoding: .utf8)
        let fsRange = fMobileHTML.range(of: "<script>", options: .backwards)!
        let feRange = fMobileHTML.range(of: "</script>", options: .backwards)!
        let fJS = String(fMobileHTML[fsRange.upperBound..<feRange.lowerBound])
        let fCtx = JSContext()!
        var fErr: String?
        fCtx.exceptionHandler = { _, exc in fErr = exc?.toString() ?? "JS error" }
        _ = fCtx.evaluateScript("""
        var globalThis = this;
        globalThis.__els = {};
        globalThis.__ls = {};
        globalThis.localStorage = {
          getItem: function() { throw new Error("SecurityError"); },
          setItem: function() { throw new Error("SecurityError"); },
          removeItem: function() { throw new Error("SecurityError"); }
        };
        globalThis.setTimeout = function() { return 0; };
        globalThis.clearTimeout = function() {};
        globalThis.document = {
          getElementById: function(id) {
            if (!globalThis.__els[id]) globalThis.__els[id] = { innerHTML: "", value: "", style: {}, focus: function() {}, classList: { add: function(){}, remove: function(){} } };
            return globalThis.__els[id];
          },
          createElement: function() { return { style: {}, remove: function() {}, setAttribute: function() {} }; },
          documentElement: { appendChild: function() {} },
          addEventListener: function() {},
          hidden: false
        };
        globalThis.window = globalThis;
        globalThis.location = { href: "" };
        globalThis.addEventListener = function() {};
        globalThis.speechSynthesis = { cancel: function() {}, speak: function() {} };
        window.__SLOVO_INITIAL_PAYLOAD__ = {
          cards: [
            { id: "FR1", term: "la maison", translationUA: "дім", language: "fr", lapseCount: 6, easeFactor: 1.5, reviewCount: 2, dueDate: "\(ISO8601DateFormatter().string(from: now.addingTimeInterval(-3600)))", createdAt: "\(ISO8601DateFormatter().string(from: now.addingTimeInterval(-100)))", updatedAt: "\(ISO8601DateFormatter().string(from: now))" },
            { id: "FR2", term: "le chat", translationUA: "кіт", language: "fr", lapseCount: 0, easeFactor: 2.5, reviewCount: 0, dueDate: "\(ISO8601DateFormatter().string(from: now.addingTimeInterval(-100)))", createdAt: "\(ISO8601DateFormatter().string(from: now))", updatedAt: "\(ISO8601DateFormatter().string(from: now))" },
            { id: "EN1", term: "apple", translationUA: "яблуко", language: "en", lapseCount: 0, easeFactor: 2.5, reviewCount: 0, dueDate: "\(ISO8601DateFormatter().string(from: now.addingTimeInterval(-50)))", createdAt: "\(ISO8601DateFormatter().string(from: now.addingTimeInterval(-50)))", updatedAt: "\(ISO8601DateFormatter().string(from: now))" }
          ],
          deletedCards: [],
          reviewLogs: [{ id: "RL1", cardId: "FR1", timestamp: "\(ISO8601DateFormatter().string(from: now))", grade: 3, mode: "flashcard" }],
          dailyReviewCounts: {}
        };
        """)
        _ = fCtx.evaluateScript(fJS)
        let fOut = fCtx.evaluateScript(#"""
        (function() {
          var errors = [];
          // Gender badge & sort in Dictionary
          window.switchTab("dict");
          var dictHTML = document.getElementById("app").innerHTML;
          if (!dictHTML.includes("badge-fem") || !dictHTML.includes("badge-masc")) {
            errors.push("French gender badges m./f. must render in dictionary");
          }
          window.setDictSort("hardest");
          if (document.getElementById("dictItemsWrap").innerHTML.indexOf("la maison") > document.getElementById("dictItemsWrap").innerHTML.indexOf("le chat")) {
            errors.push("Hardest sort must place la maison (lapseCount 6) first");
          }
          // Collapsible Stats panel
          window.toggleDictStats();
          var statsHTML = document.getElementById("app").innerHTML;
          if (!statsHTML.includes("hm-grid") || !statsHTML.includes("fc-bars") || !statsHTML.includes("stage-bar") || !statsHTML.includes("stage-dot")) {
            errors.push("Stats panel must render stage bar, colored legend dots, heatmap and 7-day forecast");
          }
          // Verify all inline handlers exist on window and never reference state.
          window.switchTab("games");
          var gamesHTML = document.getElementById("app").innerHTML;
          if (gamesHTML.includes("le / la") || gamesHTML.includes("selectGame('article')")) {
            errors.push("French article game must be completely removed from Games tab");
          }
          var samples = [statsHTML, gamesHTML, document.getElementById("app").innerHTML];
          // Verify daily limit works on iOS Scriptable even when localStorage throws SecurityError and settings === null
          window.switchTab("dict");
          window.setDailyNewLimit("5");
          var expIOS = JSON.parse(window.__exportPayloadJSON());
          if (!expIOS.settings || expIOS.settings.dailyNewCardsLimit !== 5) {
            errors.push("iOS Scriptable setDailyNewLimit must persist into settings.dailyNewCardsLimit even without localStorage");
          }
          var statsAfterLimit = document.getElementById("app").innerHTML;
          if (!statsAfterLimit.includes('value="5" selected')) {
            errors.push("Daily limit select must retain value 5 when localStorage is unavailable");
          }
          var attrRx = /\bon(?:click|input|keydown|change)\s*=\s*"([^"]*)"/g;
          var callRx = /\b([a-zA-Z_$][a-zA-Z0-9_$]*)\s*\(/g;
          var allowed = { "if": true, "encodeURIComponent": true, "String": true };
          for (var i = 0; i < samples.length; i++) {
            var m;
            while ((m = attrRx.exec(samples[i] || "")) !== null) {
              if (/\bstate\./.test(m[1])) errors.push("Handler references state.: " + m[1]);
              callRx.lastIndex = 0;
              var cm;
              while ((cm = callRx.exec(m[1])) !== null) {
                if (!allowed[cm[1]] && typeof window[cm[1]] !== "function") {
                  errors.push("Missing window handler " + cm[1]);
                }
              }
            }
          }
          return JSON.stringify(errors);
        })();
        """#)?.toString() ?? "[]"
        assertTrue(fErr == nil, "Mobile features JS error: \(fErr ?? "")")
        assertEqual(fOut, "[]", "Mobile features audit failed: \(fOut)")

        print("✓ Daily new-card limit, French gender badges, analytics, sorting & backup restore tests passed")
    }

    // 14. Critical audit regressions: Cram mode, settings isolation, MyMemory guard, linguistics, forecast & cursor 0
    do {
        // 14a. MyMemory quota / warning guard
        let quota429 = Data(#"{"responseData":{"translatedText":"MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY"},"responseStatus":429,"quotaFinished":true}"#.utf8)
        assertTrue(TranslationService.extractMyMemoryTranslation(from: quota429) == nil, "MyMemory 429 warning must be rejected")
        let warningOnly200 = Data(#"{"responseData":{"translatedText":"MYMEMORY WARNING: SOMETHING"},"responseStatus":200}"#.utf8)
        assertTrue(TranslationService.extractMyMemoryTranslation(from: warningOnly200) == nil, "MyMemory warning text must be rejected even with 200")
        let validMM = Data(#"{"responseData":{"translatedText":"привіт"},"responseStatus":200,"quotaFinished":false}"#.utf8)
        assertEqual(TranslationService.extractMyMemoryTranslation(from: validMM), "привіт", "Valid MyMemory 200 translation must pass")

        // 14b. Linguistic fixes
        assertEqual(SpellingChecker.check(expected: "ami(e)", actual: "ami", language: .french), .exact, "ami(e) must accept ami")
        assertEqual(SpellingChecker.check(expected: "ami(e)", actual: "amie", language: .french), .exact, "ami(e) must accept amie")
        assertEqual(SpellingChecker.check(expected: "un/une ami / copain", actual: "un ami", language: .french), .exact, "Mixed slash must accept un ami")
        assertEqual(SpellingChecker.check(expected: "un/une ami / copain", actual: "une ami", language: .french), .exact, "Mixed slash must accept une ami")
        assertEqual(SpellingChecker.check(expected: "un/une ami / copain", actual: "copain", language: .french), .exact, "Mixed slash must accept copain")
        assertEqual(SpellingChecker.check(expected: "He has been waiting", actual: "He's been waiting", language: .english), .exact, "Present perfect 's must match has")
        assertEqual(SpellingChecker.check(expected: "He's already here", actual: "He is already here", language: .english), .exact, "'s before already must match is")
        assertEqual(SpellingChecker.check(expected: "He's already left", actual: "He has already left", language: .english), .exact, "'s before already must match has")
        assertEqual(SpellingChecker.check(expected: "It's just fine", actual: "It is just fine", language: .english), .exact, "'s before just must match is")
        assertEqual(SpellingChecker.check(expected: "I'd never go", actual: "I would never go", language: .english), .exact, "'d before never must match would")
        assertEqual(SpellingChecker.check(expected: "I'd never been", actual: "I had never been", language: .english), .exact, "'d before never must match had")
        assertEqual(SpellingChecker.check(expected: "You'd better go", actual: "You had better go", language: .english), .exact, "you'd better must match you had better")
        assertTrue(!SpellingChecker.check(expected: "He is waiting", actual: "He has waiting", language: .english).isPass, "is must not equal has")
        assertTrue(!SpellingChecker.check(expected: "I would go", actual: "I had go", language: .english).isPass, "would must not equal had")
        assertTrue(!SpellingChecker.check(expected: "d'accord", actual: "accord", language: .french).isPass, "d'accord must not pass bare accord")
        assertTrue(!SpellingChecker.check(expected: "du coup", actual: "coup", language: .french).isPass, "du coup must not pass bare coup")

        // French gender detection
        assertEqual(WordCard(term: "le croissant", translationUA: "круасан", language: .french).frenchGender, .masculine)
        assertEqual(WordCard(term: "la maison", translationUA: "будинок", language: .french).frenchGender, .feminine)
        assertEqual(WordCard(term: "l'eau (f)", translationUA: "вода", language: .french).frenchGender, .feminine)
        assertTrue(WordCard(term: "au revoir", translationUA: "до побачення", language: .french).frenchGender == nil, "au revoir must not get gender badge")
        assertTrue(WordCard(term: "un peu", translationUA: "трохи", language: .french).frenchGender == nil, "un peu must not get gender badge")
        assertTrue(WordCard(term: "du coup", translationUA: "отже", language: .french).frenchGender == nil, "du coup must not get gender badge")
        assertTrue(WordCard(term: "le faire", translationUA: "робити це", language: .french).frenchGender == nil, "le faire must not get gender badge")

        // Bounded characterDiff for very large pasted inputs
        let longDiff = SpellingChecker.characterDiff(expected: "bonjour", actual: String(repeating: "x", count: 5000))
        assertEqual(longDiff.count, 7, "characterDiff must return expected length safely on huge input")

        // 14c. Partial mobile settings patch must preserve Mac settings
        let macDir = FileManager.default.temporaryDirectory.appendingPathComponent("slovo-settings-iso-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: macDir) }
        let macStore = WordStore(directoryURL: macDir)
        macStore.settings.defaultLanguage = .english
        macStore.settings.flashcardDirection = .reverse
        macStore.settings.hotKeyPreset = .optionA
        let patchDate = Date().addingTimeInterval(10)
        let partialJSON = #"{"cards":[],"deletedCards":[],"reviewLogs":[],"settings":{"dailyNewCardsLimit":7,"updatedAt":"\#(ISO8601DateFormatter().string(from: patchDate))"},"serverTimestamp":"\#(ISO8601DateFormatter().string(from: patchDate))"}"#
        let partialPayload = try! SlovoJSON.makeDecoder().decode(SyncPayload.self, from: Data(partialJSON.utf8))
        _ = macStore.mergeSyncPayload(partialPayload)
        assertEqual(macStore.settings.dailyNewCardsLimit, 7, "Partial mobile patch must update dailyNewCardsLimit")
        assertEqual(macStore.settings.defaultLanguage, .english, "Partial mobile patch must preserve defaultLanguage")
        assertEqual(macStore.settings.flashcardDirection, .reverse, "Partial mobile patch must preserve flashcardDirection")
        assertEqual(macStore.settings.hotKeyPreset, .optionA, "Partial mobile patch must preserve hotKeyPreset")

        // Stale legacy full settings (updatedAt == nil) with newer serverTimestamp must NOT overwrite Mac settings
        let laterDate = patchDate.addingTimeInterval(600)
        let staleLegacyJSON = #"{"cards":[],"deletedCards":[],"reviewLogs":[],"settings":{"defaultLanguage":"fr","flashcardDirection":"direct","autoSpeakOnReveal":true,"showEnglishHintInTyping":true,"hotKeyPreset":"optionSpace","dailyNewCardsLimit":20},"serverTimestamp":"\#(ISO8601DateFormatter().string(from: laterDate))"}"#
        let staleLegacyPayload = try! SlovoJSON.makeDecoder().decode(SyncPayload.self, from: Data(staleLegacyJSON.utf8))
        _ = macStore.mergeSyncPayload(staleLegacyPayload)
        assertEqual(macStore.settings.defaultLanguage, .english, "Legacy un-timestamped settings must not overwrite Mac defaultLanguage")
        assertEqual(macStore.settings.flashcardDirection, .reverse, "Legacy un-timestamped settings must not overwrite Mac flashcardDirection")
        assertEqual(macStore.settings.hotKeyPreset, .optionA, "Legacy un-timestamped settings must not overwrite Mac hotKeyPreset")
        assertEqual(macStore.settings.dailyNewCardsLimit, 7, "Legacy un-timestamped settings must not overwrite Mac dailyNewCardsLimit")

        // 14d. Forecast distributes queued new cards across days 0..6 & reset card does not consume quota
        let fcNow = Date()
        var fcCards: [WordCard] = []
        for i in 0..<50 {
            fcCards.append(WordCard(term: "new\(i)", translationUA: "нове\(i)", language: .english, dueDate: fcNow))
        }
        let fcDays = StudyAnalytics.forecast(cards: fcCards, days: 7, dailyNewLimit: 20, todayNewStudied: 0, now: fcNow)
        assertEqual(fcDays[0].newQueuedCount, 20, "Forecast day 0 must queue 20")
        assertEqual(fcDays[1].newQueuedCount, 20, "Forecast day 1 must queue 20")
        assertEqual(fcDays[2].newQueuedCount, 10, "Forecast day 2 must queue 10")
        assertEqual(fcDays[3].newQueuedCount, 0, "Forecast day 3 must queue 0")

        let quotaDir = FileManager.default.temporaryDirectory.appendingPathComponent("slovo-quota-reset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: quotaDir) }
        let qStore = WordStore(directoryURL: quotaDir)
        let qCard = qStore.addCard(term: "hello", translationUA: "привіт", language: .english)
        qStore.gradeCard(id: qCard.id, grade: .good, mode: .flashcard)
        assertEqual(qStore.todayNewCardsStudiedCount(), 1)
        qStore.resetProgress(id: qCard.id)
        assertEqual(qStore.todayNewCardsStudiedCount(), 0, "Reset card (reviewCount 0) must not consume new-card slot")

        // 14e. Mobile JS regressions: Cram isolation/reset, untouched settings: null, cursor index 0 & comma-append pickAltIdx
        let repoRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let mobileHTML = try! String(contentsOf: repoRoot.appendingPathComponent("mobile-web/index.html"), encoding: .utf8)
        let sStart = mobileHTML.range(of: "<script>", options: .backwards)!
        let sEnd = mobileHTML.range(of: "</script>", options: .backwards)!
        let jsSource = String(mobileHTML[sStart.upperBound..<sEnd.lowerBound])
        let rCtx = JSContext()!
        var rErr: String?
        rCtx.exceptionHandler = { _, exc in rErr = exc?.toString() }
        rCtx.evaluateScript(#"""
        var globalThis = this;
        var __els = {};
        function mkEl(id) {
          return {
            id: id, innerHTML: "", textContent: "", value: "", selectionStart: 0, selectionEnd: 0,
            classList: { add: function(){}, remove: function(){}, toggle: function(){}, contains: function(){ return false; } },
            style: {}, focus: function(){}, remove: function(){}, appendChild: function(){},
            setSelectionRange: function(s, e){ this.selectionStart = s; this.selectionEnd = e; },
            addEventListener: function(){}
          };
        }
        globalThis.setTimeout = function() { return 0; };
        globalThis.clearTimeout = function() {};
        globalThis.window = globalThis;
        globalThis.location = { href: "" };
        globalThis.addEventListener = function() {};
        globalThis.speechSynthesis = { cancel: function() {}, speak: function() {} };
        var __lastBridgeUrl = "";
        globalThis.document = {
          documentElement: { appendChild: function(el){ if (el && el.src) __lastBridgeUrl = el.src; } },
          createElement: function() { return mkEl("tmp"); },
          getElementById: function(id) { if (!__els[id]) __els[id] = mkEl(id); return __els[id]; },
          querySelectorAll: function() { return []; },
          addEventListener: function() {},
          hidden: false
        };
        globalThis.localStorage = { getItem: function(){ return null; }, setItem: function(){} };
        var __now = new Date().toISOString();
        window.__SLOVO_INITIAL_PAYLOAD__ = {
          cards: [{
            id: "C1", term: "le chat", translationUA: "кіт", language: "fr",
            repetition: 3, intervalDays: 14, easeFactor: 2.5,
            dueDate: new Date(Date.now() + 14 * 86400000).toISOString(),
            reviewCount: 3, lapseCount: 0, createdAt: __now, updatedAt: __now
          }, {
            id: "C2", term: "la maison", translationUA: "будинок", language: "fr",
            repetition: 0, intervalDays: 0, easeFactor: 2.5,
            dueDate: __now, reviewCount: 0, lapseCount: 0, createdAt: __now, updatedAt: __now
          }],
          deletedCards: [], reviewLogs: [],
          settings: { defaultLanguage: "en", flashcardDirection: "reverse", autoSpeakOnReveal: true, showEnglishHintInTyping: true, hotKeyPreset: "optionA", dailyNewCardsLimit: 20 },
          serverTimestamp: __now
        };
        """#)
        rCtx.evaluateScript(jsSource)
        let rOut = rCtx.evaluateScript(#"""
        (function() {
          var errors = [];
          // Untouched iOS export must send settings: null
          var initialExport = JSON.parse(window.__exportPayloadJSON());
          if (initialExport.settings !== null) {
            errors.push("Untouched iOS export must keep settings: null");
          }
          // Cram mode must NOT mutate SM-2 or reviewLogs, and must reset studyCram = false when done
          window.switchTab("study");
          window.startCram();
          window.gradeStudyCard("C2", 1); // re-queue
          window.gradeStudyCard("C1", 3);
          window.gradeStudyCard("C2", 3);
          var afterCram = JSON.parse(window.__exportPayloadJSON());
          var c1 = afterCram.cards.find(function(c) { return c.id === "C1"; });
          if (c1.reviewCount !== 3 || c1.intervalDays !== 14) {
            errors.push("Cram mode must not mutate card SM-2 fields");
          }
          if (afterCram.reviewLogs.length !== 0) {
            errors.push("Cram mode must not add reviewLogs");
          }
          // After cram finishes, due card C2 must reappear in study tab
          if (!document.getElementById("app").innerHTML.includes("la maison") && !document.getElementById("app").innerHTML.includes("будинок")) {
            errors.push("Study queue must resume due cards after cram finishes");
          }
          // insertAccentIdx at cursor 0 must insert at index 0
          window.switchTab("add");
          window.setAddLang("fr");
          var addInput = document.getElementById("addTerm");
          addInput.value = "cole";
          addInput.selectionStart = 0;
          addInput.selectionEnd = 0;
          window.onAddTermInput("cole");
          window.insertAccentIdx(0); // é
          if (addInput.value !== "école") {
            errors.push("insertAccentIdx at index 0 expected 'école', got '" + addInput.value + "'");
          }
          // pickAltIdx must append via comma
          window.onAddUAInput("дім");
          window.triggerTranslateNow(false);
          var idMatch = /id=(\d+)/.exec(__lastBridgeUrl);
          if (idMatch) {
            window.__onTranslateResult({ id: parseInt(idMatch[1], 10), ok: true, translationUA: "будинок", alternativesUA: ["оселя", "дім"] });
            window.pickAltIdx(0);
            window.pickAltIdx(1); // case-insensitive duplicate must not re-append
            var altVal = document.getElementById("addUA").value;
            if (altVal !== "дім, оселя") {
              errors.push("pickAltIdx must comma-append unique alt, got '" + altVal + "'");
            }
          } else {
            errors.push("Expected translate bridge URL with id");
          }
          // English ambiguous 's / 'd contractions in mobile spelling game
          function verifyMobileSpelling(tag, term, typed, shouldPass) {
            window.setTagFilter("");
            window.setLangFilter("en");
            window.switchTab("add");
            window.setAddLang("en");
            document.getElementById("addTerm").value = term;
            document.getElementById("addUA").value = "тест " + tag;
            document.getElementById("addCustomTag").value = tag;
            window.saveNewCard();
            window.setTagFilter(tag);
            window.switchTab("games");
            window.selectGame("spelling");
            window.restartGame();
            document.getElementById("spellInput").value = typed;
            window.checkSpellAnswer();
            var html = document.getElementById("app").innerHTML;
            var passed = html.includes("Точний збіг") || html.includes("Майже");
            if (passed !== shouldPass) {
              errors.push("Mobile spelling '" + term + "' vs '" + typed + "' expected pass=" + shouldPass + ", got " + passed);
            }
          }
          verifyMobileSpelling("ct1", "He's already here", "He is already here", true);
          verifyMobileSpelling("ct2", "He's already left", "He has already left", true);
          verifyMobileSpelling("ct3", "It's just fine", "It is just fine", true);
          verifyMobileSpelling("ct4", "I'd never go", "I would never go", true);
          verifyMobileSpelling("ct5", "I'd never been", "I had never been", true);
          verifyMobileSpelling("ct6", "You'd better go", "You had better go", true);
          verifyMobileSpelling("ct7", "He is waiting", "He has waiting", false);
          verifyMobileSpelling("ct8", "I would go", "I had go", false);
          window.setTagFilter("");
          window.setLangFilter("all");
          // Deleting all cards during active Cram session must reset studyCram = false
          window.switchTab("study");
          window.startCram();
          var allIds = JSON.parse(window.__exportPayloadJSON()).cards.map(function(c) { return c.id; });
          for (var di = 0; di < allIds.length; di++) {
            window.deleteCardById(allIds[di]);
          }
          window.switchTab("add");
          window.setAddLang("en");
          document.getElementById("addTerm").value = "aftercram";
          document.getElementById("addUA").value = "після краму";
          window.saveNewCard();
          window.switchTab("study");
          var afterDelCramHTML = document.getElementById("app").innerHTML;
          if (!afterDelCramHTML.includes("aftercram") && !afterDelCramHTML.includes("після краму")) {
            errors.push("Deleting all cards during cram must reset studyCram so new cards appear");
          }
          // Searching 'e' across 250 matching cards must paginate to 200 items + showMoreDictItems button
          for (var ki = 0; ki < 250; ki++) {
            window.switchTab("add");
            window.setAddLang("en");
            document.getElementById("addTerm").value = "exampleword" + ki;
            document.getElementById("addUA").value = "приклад" + ki;
            window.saveNewCard();
          }
          window.switchTab("dict");
          window.onSearchInput("e");
          var searchWrapHTML = document.getElementById("dictItemsWrap").innerHTML;
          var renderedCount = (searchWrapHTML.match(/class="dict-item"/g) || []).length;
          if (renderedCount !== 200 || !searchWrapHTML.includes("showMoreDictItems")) {
            errors.push("Search 'e' across 250+ cards must paginate at 200 with showMoreDictItems, got " + renderedCount);
          }
          return JSON.stringify(errors);
        })();
        """#)?.toString() ?? "[]"
        assertTrue(rErr == nil, "Regression JS error: \(rErr ?? "")")
        assertEqual(rOut, "[]", "Regression JS audit failed: \(rOut)")

        print("✓ Critical audit regression tests passed")
    }

    print("ALL TESTS PASSED")
}

await runAllTests()
