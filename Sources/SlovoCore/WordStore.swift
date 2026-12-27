import Foundation

@MainActor
public final class WordStore: ObservableObject {
    @Published public private(set) var cards: [WordCard] = []
    @Published public private(set) var reviewLogs: [ReviewLogEntry] = []
    @Published public private(set) var dailyReviewCounts: [String: Int] = [:]
    @Published public private(set) var deletedCards: [UUID: Date] = [:]
    public var deletedCardIDs: Set<UUID> {
        Set(deletedCards.keys)
    }
    @Published public private(set) var directoryURL: URL
    @Published public private(set) var lastLoadError: String?
    @Published public private(set) var sessionExtraNewCards: Int = 0
    @Published public var settings: AppSettings {
        didSet {
            guard !isLoading, settings != oldValue else { return }
            isLoading = true
            settings.updatedAt = Date()
            isLoading = false
            saveDatabase()
        }
    }

    public func dismissLoadError() {
        lastLoadError = nil
    }

    private static let customDirDefaultsKey = "SlovoCustomStorageDirectory"
    private static let legacyAppSettingsDefaultsKey = "SlovoAppSettingsV2"
    private static let legacySidecarFilenames = [
        "reviews.json",
        "deleted_ids.json",
        "settings.json",
        "words.backup.json",
        "game_stats.json",
        "Slovo-iPhone.html"
    ]
    private static let ownedFilenames = [
        "words.json"
    ] + legacySidecarFilenames

    public static let maxDailyBackups: Int = 5
    public static let tombstoneRetentionDays: Int = 90
    public static let maxTombstones: Int = 500
    public static let detailedReviewLogRetentionDays: Int = 14
    private static let backupsFolderName = "backups"
    private static let preRestoreBackupFilename = "words_before_restore.json"
    private static let backupFilenameRegex = #"^words_\d{4}-\d{2}-\d{2}\.json$"#

    private let isIsolatedInstance: Bool
    private var wordsURL: URL
    private var inboxURL: URL

    private var isLoading = false
    private var isSavingDatabase = false
    private var isProcessingInbox = false
    private var hasUnrecoveredCorruptPrimaryFile = false
    private var sessionExtraNewCardsDayKey: String = ""
    private var lastKnownWordsModDate: Date?
    private var lastPersistedCardCount: Int = 0

    private static let encoder = SlovoJSON.makeEncoder()
    private static let decoder = SlovoJSON.makeDecoder()

    public static var defaultStorageDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("Slovo", isDirectory: true)
    }

    public static var iCloudDriveRootURL: URL? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url
        }
        return nil
    }

    public static var iCloudDriveSlovoURL: URL? {
        iCloudDriveRootURL?.appendingPathComponent("Slovo", isDirectory: true)
    }

    public var isUsingCustomDirectory: Bool {
        directoryURL.standardizedFileURL != Self.defaultStorageDirectoryURL.standardizedFileURL
    }

    public var isUsingICloudDirectory: Bool {
        directoryURL.path.contains("Mobile Documents/com~apple~CloudDocs")
    }

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let custom = directoryURL {
            baseDir = custom
            self.isIsolatedInstance = true
        } else {
            self.isIsolatedInstance = false
            // Remove any leftover ~/Library/Caches/Slovo backup folder from older builds
            if let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
                let legacyCacheDir = cachesDir.appendingPathComponent("Slovo", isDirectory: true)
                if FileManager.default.fileExists(atPath: legacyCacheDir.path) {
                    try? FileManager.default.removeItem(at: legacyCacheDir)
                }
            }

            let defaultDir = Self.defaultStorageDirectoryURL
            let iCloudDir = Self.iCloudDriveSlovoURL
            if let savedPath = UserDefaults.standard.string(forKey: Self.customDirDefaultsKey),
               !savedPath.isEmpty {
                let candidate = URL(fileURLWithPath: savedPath, isDirectory: true)
                if FileManager.default.fileExists(atPath: candidate.path) ||
                    FileManager.default.isWritableFile(atPath: candidate.deletingLastPathComponent().path) {
                    baseDir = candidate
                } else {
                    baseDir = defaultDir
                }
            } else if let iCloudDir,
                      FileManager.default.fileExists(atPath: iCloudDir.appendingPathComponent("words.json").path),
                      !FileManager.default.fileExists(atPath: defaultDir.appendingPathComponent("words.json").path) {
                baseDir = iCloudDir
            } else {
                baseDir = defaultDir
            }
        }

        self.directoryURL = baseDir
        self.wordsURL = baseDir.appendingPathComponent("words.json")
        self.inboxURL = baseDir.appendingPathComponent("inbox.txt")
        self.settings = AppSettings()

        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        loadAndMigrateFromDisk()
    }

    // MARK: - Folder Switching & iCloud Sync

    public func changeStorageDirectory(to newURL: URL) throws {
        let oldDir = directoryURL.standardizedFileURL
        let standardizedNew = newURL.standardizedFileURL
        guard standardizedNew != oldDir else { return }

        try FileManager.default.createDirectory(at: standardizedNew, withIntermediateDirectories: true)

        // Merge any existing Slovo cards/logs/deletions in the target folder while keeping current settings
        let targetResult = decodeDirectoryPayload(at: standardizedNew)
        if let targetPayload = targetResult.payload {
            let dataOnlyPayload = SyncPayload(
                cards: targetPayload.cards,
                deletedCards: targetPayload.deletedCards,
                reviewLogs: targetPayload.reviewLogs,
                dailyReviewCounts: targetPayload.dailyReviewCounts,
                settings: nil,
                serverTimestamp: targetPayload.serverTimestamp
            )
            _ = mergeSyncPayload(dataOnlyPayload, persistAfter: false)
        }

        assignDirectoryURLs(standardizedNew)
        let targetBackupsDir = standardizedNew.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        let oldBackupsDir = oldDir.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: oldBackupsDir.path),
           let files = try? FileManager.default.contentsOfDirectory(atPath: oldBackupsDir.path) {
            let matching = files.filter { Self.isBackupFilename($0) }
            if !matching.isEmpty {
                try? FileManager.default.createDirectory(at: targetBackupsDir, withIntermediateDirectories: true)
                for file in matching {
                    let src = oldBackupsDir.appendingPathComponent(file)
                    let dst = targetBackupsDir.appendingPathComponent(file)
                    if !FileManager.default.fileExists(atPath: dst.path) {
                        try? FileManager.default.copyItem(at: src, to: dst)
                    }
                }
                pruneBackups(in: targetBackupsDir)
            }
        }
        if FileManager.default.fileExists(atPath: wordsURL.path) {
            lastPersistedCardCount = targetResult.payload?.cards.count ?? 0
        } else {
            lastPersistedCardCount = 0
        }

        if !isIsolatedInstance {
            if standardizedNew == Self.defaultStorageDirectoryURL.standardizedFileURL ||
                standardizedNew == Self.iCloudDriveSlovoURL?.standardizedFileURL {
                UserDefaults.standard.removeObject(forKey: Self.customDirDefaultsKey)
            } else {
                UserDefaults.standard.set(standardizedNew.path, forKey: Self.customDirDefaultsKey)
            }
        }

        saveDatabase()

        // Remove Slovo's own files from the old folder (and remove old folder only if now empty)
        if FileManager.default.fileExists(atPath: wordsURL.path) {
            cleanupOwnedFiles(in: oldDir)
        }
    }

    public func resetToDefaultStorageDirectory() throws {
        try changeStorageDirectory(to: Self.defaultStorageDirectoryURL)
    }

    private func assignDirectoryURLs(_ baseDir: URL) {
        self.directoryURL = baseDir
        self.wordsURL = baseDir.appendingPathComponent("words.json")
        self.inboxURL = baseDir.appendingPathComponent("inbox.txt")
        self.lastKnownWordsModDate = fileModificationDate(of: wordsURL)
    }

    @discardableResult
    public func reloadExternalChangesIfNeeded() -> Bool {
        guard let diskModDate = fileModificationDate(of: wordsURL) else { return false }
        if let known = lastKnownWordsModDate, diskModDate <= known {
            return false
        }

        let decoded = decodeDirectoryPayload(at: directoryURL)
        guard let payload = decoded.payload else { return false }

        let beforeCards = cards
        let beforeLogs = reviewLogs
        let beforeDailyCounts = dailyReviewCounts
        let beforeDeleted = deletedCards
        let beforeSettings = settings

        _ = mergeSyncPayload(payload, persistAfter: false)
        lastKnownWordsModDate = diskModDate

        return cards != beforeCards
            || reviewLogs != beforeLogs
            || dailyReviewCounts != beforeDailyCounts
            || deletedCards != beforeDeleted
            || settings != beforeSettings
    }

    @discardableResult
    public func processInboxFileIfPresent() async -> Int {
        guard !isProcessingInbox else { return 0 }
        isProcessingInbox = true
        defer { isProcessingInbox = false }

        guard FileManager.default.fileExists(atPath: inboxURL.path),
              let raw = try? String(contentsOf: inboxURL, encoding: .utf8) else {
            return 0
        }

        let rawLines = raw.components(separatedBy: .newlines)
        var addedCount = 0
        var remainingLines: [String] = []
        var batchCards: [WordCard] = []
        var seenBatchKeys = Set<String>()

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            if trimmed.contains("\t") || trimmed.contains(";") {
                let parsed = TSVCodec.importSeparatedText(trimmed, defaultLanguage: settings.defaultLanguage)
                for card in parsed {
                    let key = Self.termKey(term: card.term, language: card.language)
                    if !key.isEmpty && !seenBatchKeys.contains(key) {
                        seenBatchKeys.insert(key)
                        batchCards.append(card)
                    } else if key.isEmpty {
                        batchCards.append(card)
                    }
                }
            } else {
                let lang = LanguageDetector.detect(trimmed, fallback: settings.defaultLanguage)
                let key = Self.termKey(term: trimmed, language: lang)
                if findExisting(term: trimmed, language: lang) != nil || (!key.isEmpty && seenBatchKeys.contains(key)) {
                    continue
                }
                if let translated = await TranslationService.translate(text: trimmed, source: lang) {
                    if !key.isEmpty { seenBatchKeys.insert(key) }
                    let now = Date()
                    batchCards.append(WordCard(
                        term: trimmed,
                        translationUA: translated.translationUA,
                        englishHint: lang.supportsEnglishBridgeHint ? translated.englishHint : nil,
                        alternatives: translated.alternativesUA,
                        language: lang,
                        dueDate: now,
                        createdAt: now,
                        updatedAt: now
                    ))
                } else {
                    remainingLines.append(trimmed)
                }
            }
        }

        if !batchCards.isEmpty {
            addedCount = importCards(batchCards)
        }

        // Preserve any lines appended to inbox.txt while async translations were running
        if let latestRaw = try? String(contentsOf: inboxURL, encoding: .utf8), latestRaw != raw {
            if latestRaw.hasPrefix(raw) {
                let tail = String(latestRaw.dropFirst(raw.count))
                for line in tail.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        remainingLines.append(trimmed)
                    }
                }
            } else {
                let originalSet = Set(rawLines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                for line in latestRaw.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && !originalSet.contains(trimmed) {
                        remainingLines.append(trimmed)
                    }
                }
            }
        }

        if remainingLines.isEmpty {
            try? FileManager.default.removeItem(at: inboxURL)
        } else {
            let updatedContent = remainingLines.joined(separator: "\n") + "\n"
            try? updatedContent.write(to: inboxURL, atomically: true, encoding: .utf8)
        }
        return addedCount
    }

    // MARK: - Portable Payload & Merge

    private var sortedDeletedCardRecords: [DeletedCardRecord] {
        deletedCards
            .map { DeletedCardRecord(id: $0.key, deletedAt: $0.value) }
            .sorted { lhs, rhs in
                if lhs.deletedAt != rhs.deletedAt { return lhs.deletedAt > rhs.deletedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    public func compactHistory(now: Date = Date(), calendar: Calendar = .current) {
        let tombstoneCutoff = calendar.date(byAdding: .day, value: -Self.tombstoneRetentionDays, to: now)
            ?? now.addingTimeInterval(-Double(Self.tombstoneRetentionDays) * 86_400)

        var activeTombstones = deletedCards
            .filter { $0.value >= tombstoneCutoff }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.uuidString < rhs.key.uuidString
            }
        if activeTombstones.count > Self.maxTombstones {
            activeTombstones = Array(activeTombstones.prefix(Self.maxTombstones))
        }
        deletedCards = Dictionary(uniqueKeysWithValues: activeTombstones.map { ($0.key, $0.value) })

        let currentStudyDay = SpacedRepetition.studyDayStart(for: now, calendar: calendar)
        let logCutoffDay = calendar.date(byAdding: .day, value: -Self.detailedReviewLogRetentionDays, to: currentStudyDay)
            ?? currentStudyDay.addingTimeInterval(-Double(Self.detailedReviewLogRetentionDays) * 86_400)

        var keptLogs: [ReviewLogEntry] = []
        var compactedCounts: [String: Int] = [:]
        for entry in reviewLogs {
            let entryStudyDay = SpacedRepetition.studyDayStart(for: entry.timestamp, calendar: calendar)
            if entryStudyDay < logCutoffDay {
                let key = SpacedRepetition.studyDayKey(for: entry.timestamp, calendar: calendar)
                compactedCounts[key, default: 0] += 1
            } else {
                keptLogs.append(entry)
            }
        }

        var mergedDaily = dailyReviewCounts.filter { $0.value > 0 }
        for (dayKey, count) in compactedCounts where count > 0 {
            mergedDaily[dayKey] = max(mergedDaily[dayKey] ?? 0, count)
        }
        dailyReviewCounts = mergedDaily
        reviewLogs = keptLogs.sorted { $0.timestamp < $1.timestamp }
    }

    /// Portable JSON payload without Mac-specific `settings` (for export / Scriptable / Android).
    public func exportSyncPayload() -> SyncPayload {
        SyncPayload(
            cards: cards,
            deletedCards: sortedDeletedCardRecords,
            reviewLogs: reviewLogs,
            dailyReviewCounts: dailyReviewCounts,
            settings: nil,
            serverTimestamp: Date()
        )
    }

    /// Unified payload persisted to `words.json` (includes `settings`).
    private func exportDatabasePayload() -> SyncPayload {
        SyncPayload(
            cards: cards,
            deletedCards: sortedDeletedCardRecords,
            reviewLogs: reviewLogs,
            dailyReviewCounts: dailyReviewCounts,
            settings: settings,
            serverTimestamp: Date()
        )
    }

    public func exportPortableJSON() throws -> Data {
        try Self.encoder.encode(exportSyncPayload())
    }

    @discardableResult
    public func importPortableJSON(_ data: Data) throws -> Int {
        let incoming: SyncPayload
        if let payload = try? Self.decoder.decode(SyncPayload.self, from: data) {
            incoming = SyncPayload(
                cards: payload.cards,
                deletedCards: payload.deletedCards,
                reviewLogs: payload.reviewLogs,
                dailyReviewCounts: payload.dailyReviewCounts,
                settings: nil,
                serverTimestamp: payload.serverTimestamp
            )
        } else {
            let legacyCards = try SlovoJSON.decodeLossyCardArray(from: data, using: Self.decoder)
            incoming = SyncPayload(
                cards: legacyCards,
                deletedCards: [],
                reviewLogs: [],
                dailyReviewCounts: [:],
                settings: nil,
                serverTimestamp: Date()
            )
        }

        let beforeByID = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        let beforeDeleted = deletedCardIDs
        _ = mergeSyncPayload(incoming, persistAfter: true)

        var changedCount = 0
        for card in cards {
            if let old = beforeByID[card.id] {
                if card.updatedAt > old.updatedAt {
                    changedCount += 1
                }
            } else if !beforeDeleted.contains(card.id) {
                changedCount += 1
            }
        }
        return changedCount
    }

    public func exportSyncPayloadData() -> Data {
        (try? Self.encoder.encode(exportSyncPayload())) ?? Data("{}".utf8)
    }

    public func exportSyncPayloadJSONString() -> String? {
        String(data: exportSyncPayloadData(), encoding: .utf8)
    }

    private static func termKey(term: String, language: StudyLanguage) -> String {
        let norm = SpellingChecker.normalize(term)
        return norm.isEmpty ? "" : "\(language.rawValue)::\(norm)"
    }

    private static func deduplicateCards(_ list: [WordCard]) -> [WordCard] {
        var byKey: [String: WordCard] = [:]
        var unkeyed: [WordCard] = []
        for card in list {
            let key = termKey(term: card.term, language: card.language)
            if key.isEmpty {
                unkeyed.append(card)
                continue
            }
            if let existing = byKey[key] {
                if card.reviewCount > existing.reviewCount ||
                    (card.reviewCount == existing.reviewCount && card.updatedAt > existing.updatedAt) {
                    byKey[key] = card
                }
            } else {
                byKey[key] = card
            }
        }
        return (Array(byKey.values) + unkeyed).sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    public func mergeSyncPayload(_ incoming: SyncPayload, persistAfter: Bool = true, now: Date = Date()) -> SyncPayload {
        for record in incoming.deletedCards {
            if let existing = deletedCards[record.id] {
                if record.deletedAt > existing {
                    deletedCards[record.id] = record.deletedAt
                }
            } else {
                deletedCards[record.id] = record.deletedAt
            }
        }
        // Prune expired/overflow tombstones BEFORE filtering cards
        let tombstoneCutoff = Calendar.current.date(byAdding: .day, value: -Self.tombstoneRetentionDays, to: now)
            ?? now.addingTimeInterval(-Double(Self.tombstoneRetentionDays) * 86_400)
        var prunedTombstones = deletedCards
            .filter { $0.value >= tombstoneCutoff }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.uuidString < rhs.key.uuidString
            }
        if prunedTombstones.count > Self.maxTombstones {
            prunedTombstones = Array(prunedTombstones.prefix(Self.maxTombstones))
        }
        deletedCards = Dictionary(uniqueKeysWithValues: prunedTombstones.map { ($0.key, $0.value) })
        let activeDeletedIDs = deletedCardIDs

        var byID: [UUID: WordCard] = [:]
        var termKeyToID: [String: UUID] = [:]
        for card in cards where !activeDeletedIDs.contains(card.id) {
            let key = Self.termKey(term: card.term, language: card.language)
            if !key.isEmpty, let existingID = termKeyToID[key], let existing = byID[existingID] {
                if existingID != card.id {
                    deletedCards[card.id] = now
                }
                if card.reviewCount > existing.reviewCount ||
                    (card.reviewCount == existing.reviewCount && card.updatedAt > existing.updatedAt) {
                    byID[existingID] = WordCard(
                        id: existingID,
                        term: card.term,
                        translationUA: card.translationUA,
                        englishHint: card.englishHint,
                        example: card.example,
                        alternatives: card.alternatives,
                        tags: card.tags,
                        language: card.language,
                        repetition: card.repetition,
                        intervalDays: card.intervalDays,
                        easeFactor: card.easeFactor,
                        dueDate: card.dueDate,
                        lastReviewedAt: card.lastReviewedAt,
                        reviewCount: card.reviewCount,
                        lapseCount: card.lapseCount,
                        createdAt: card.createdAt,
                        updatedAt: card.updatedAt
                    )
                }
                continue
            }
            byID[card.id] = card
            if !key.isEmpty {
                termKeyToID[key] = card.id
            }
        }

        for remote in incoming.cards where !activeDeletedIDs.contains(remote.id) {
            let key = Self.termKey(term: remote.term, language: remote.language)
            let targetID: UUID
            if byID[remote.id] != nil {
                targetID = remote.id
            } else if !key.isEmpty, let matchedID = termKeyToID[key] {
                targetID = matchedID
                if targetID != remote.id {
                    deletedCards[remote.id] = now
                }
            } else {
                targetID = remote.id
            }

            if let local = byID[targetID] {
                if remote.updatedAt > local.updatedAt {
                    let mergedCard = WordCard(
                        id: targetID,
                        term: remote.term,
                        translationUA: remote.translationUA,
                        englishHint: remote.englishHint,
                        example: remote.example,
                        alternatives: remote.alternatives,
                        tags: remote.tags,
                        language: remote.language,
                        repetition: remote.repetition,
                        intervalDays: remote.intervalDays,
                        easeFactor: remote.easeFactor,
                        dueDate: remote.dueDate,
                        lastReviewedAt: remote.lastReviewedAt,
                        reviewCount: remote.reviewCount,
                        lapseCount: remote.lapseCount,
                        createdAt: remote.createdAt,
                        updatedAt: remote.updatedAt
                    )
                    byID[targetID] = mergedCard
                    if !key.isEmpty {
                        termKeyToID[key] = targetID
                    }
                }
            } else {
                byID[targetID] = remote
                if !key.isEmpty {
                    termKeyToID[key] = targetID
                }
            }
        }

        self.cards = byID.values.sorted { $0.createdAt > $1.createdAt }

        var logsByID: [UUID: ReviewLogEntry] = [:]
        for entry in reviewLogs { logsByID[entry.id] = entry }
        for entry in incoming.reviewLogs { logsByID[entry.id] = entry }
        self.reviewLogs = logsByID.values.sorted { $0.timestamp < $1.timestamp }

        var mergedDaily = dailyReviewCounts.filter { $0.value > 0 }
        for (dayKey, count) in incoming.dailyReviewCounts where count > 0 {
            mergedDaily[dayKey] = max(mergedDaily[dayKey] ?? 0, count)
        }
        self.dailyReviewCounts = mergedDaily
        compactHistory(now: now)

        // Only update settings if payload explicitly carries them (never overwrite from stale mobile sync)
        if let incomingSettings = incoming.settings {
            let localTs = self.settings.updatedAt ?? .distantPast
            let incomingTs: Date
            if let explicitTs = incomingSettings.updatedAt {
                incomingTs = explicitTs
            } else if self.settings.updatedAt == nil {
                incomingTs = incoming.serverTimestamp
            } else {
                incomingTs = .distantPast
            }
            if incomingTs >= localTs {
                isLoading = true
                if incomingSettings.isFullMacSettings {
                    var next = incomingSettings
                    next.updatedAt = incomingSettings.updatedAt
                    self.settings = next
                } else {
                    // Partial mobile patch (e.g., iOS dailyNewCardsLimit) must never reset Mac fields
                    self.settings.dailyNewCardsLimit = max(0, incomingSettings.dailyNewCardsLimit)
                    self.settings.updatedAt = incomingSettings.updatedAt ?? incomingTs
                }
                isLoading = false
            }
        }

        if persistAfter {
            saveDatabase()
        }

        return exportSyncPayload()
    }

    // MARK: - CRUD

    public func tagCounts(filter: LanguageFilter = .all) -> [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for card in cards where filter.matches(card.language) {
            for tag in card.tags {
                counts[tag, default: 0] += 1
            }
        }
        return counts.map { (tag: $0.key, count: $0.value) }.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            let lCefr = WordCard.cefrTags.firstIndex(of: lhs.tag)
            let rCefr = WordCard.cefrTags.firstIndex(of: rhs.tag)
            switch (lCefr, rCefr) {
            case let (l?, r?): return l < r
            case (_?, nil): return false
            case (nil, _?): return true
            case (nil, nil): return lhs.tag < rhs.tag
            }
        }
    }

    public func untaggedCount(filter: LanguageFilter = .all) -> Int {
        cards.reduce(into: 0) { count, card in
            if filter.matches(card.language) && card.tags.isEmpty {
                count += 1
            }
        }
    }

    public var allTagsByFrequency: [String] {
        tagCounts(filter: .all).map(\.tag)
    }

    @discardableResult
    public func renameTag(from oldRaw: String, to newRaw: String) -> Int {
        guard let oldTag = WordCard.normalizeTag(oldRaw),
              let newTag = WordCard.normalizeTag(newRaw),
              oldTag != newTag else {
            return 0
        }
        let now = Date()
        var changed = 0
        for idx in cards.indices where cards[idx].tags.contains(oldTag) {
            cards[idx].tags = WordCard.normalizeTags(cards[idx].tags.map { $0 == oldTag ? newTag : $0 })
            cards[idx].updatedAt = now
            changed += 1
        }
        if changed > 0 {
            saveDatabase()
        }
        return changed
    }

    @discardableResult
    public func removeTag(_ rawTag: String) -> Int {
        guard let target = WordCard.normalizeTag(rawTag) else { return 0 }
        let now = Date()
        var changed = 0
        for idx in cards.indices where cards[idx].tags.contains(target) {
            cards[idx].tags.removeAll { $0 == target }
            cards[idx].updatedAt = now
            changed += 1
        }
        if changed > 0 {
            saveDatabase()
        }
        return changed
    }

    @discardableResult
    public func addTag(_ rawTag: String, toCardIDs ids: Set<UUID>) -> Int {
        guard let target = WordCard.normalizeTag(rawTag), !ids.isEmpty else { return 0 }
        let now = Date()
        var changed = 0
        for idx in cards.indices where ids.contains(cards[idx].id) && !cards[idx].tags.contains(target) {
            cards[idx].tags = WordCard.normalizeTags(cards[idx].tags + [target])
            cards[idx].updatedAt = now
            changed += 1
        }
        if changed > 0 {
            saveDatabase()
        }
        return changed
    }

    public func acceptedSynonyms(for card: WordCard) -> [String] {
        let targetUA = SpellingChecker.normalize(card.translationUA)
        guard !targetUA.isEmpty else { return [] }
        return cards
            .filter {
                $0.id != card.id &&
                $0.language == card.language &&
                SpellingChecker.normalize($0.translationUA) == targetUA
            }
            .map(\.term)
    }

    public var allTags: [String] {
        var unique = Set<String>()
        for card in cards {
            for tag in card.tags {
                unique.insert(tag)
            }
        }
        let orderedCEFR = WordCard.cefrTags.filter { unique.contains($0) }
        let others = unique.filter { !WordCard.cefrTags.contains($0) }.sorted()
        return orderedCEFR + others
    }

    @discardableResult
    public func addCard(
        term: String,
        translationUA: String,
        englishHint: String? = nil,
        example: String? = nil,
        alternatives: [String] = [],
        tags: [String] = [],
        language: StudyLanguage
    ) -> WordCard {
        let now = Date()
        let cleanTerm = term.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        if let existing = findExisting(term: cleanTerm, language: language) {
            return existing
        }
        let cleanUA = translationUA.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let cleanHint = englishHint?.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let cleanExample = example?.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let cleanAlternatives = alternatives
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping }
            .filter { !$0.isEmpty }
        let cleanTags = WordCard.normalizeTags(tags)

        let card = WordCard(
            term: cleanTerm,
            translationUA: cleanUA,
            englishHint: (cleanHint?.isEmpty == false) ? cleanHint : nil,
            example: (cleanExample?.isEmpty == false) ? cleanExample : nil,
            alternatives: cleanAlternatives,
            tags: cleanTags,
            language: language,
            createdAt: now,
            updatedAt: now
        )
        deletedCards.removeValue(forKey: card.id)
        cards.insert(card, at: 0)
        hasUnrecoveredCorruptPrimaryFile = false
        saveDatabase()
        return card
    }

    @discardableResult
    public func updateCard(_ updated: WordCard) -> Bool {
        guard let idx = cards.firstIndex(where: { $0.id == updated.id }) else { return false }
        var copy = updated
        copy.term = copy.term.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        if findExisting(term: copy.term, language: copy.language, excludingID: copy.id) != nil {
            return false
        }
        copy.translationUA = copy.translationUA.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let cleanHint = copy.englishHint?.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        copy.englishHint = (cleanHint?.isEmpty == false) ? cleanHint : nil
        let cleanExample = copy.example?.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        copy.example = (cleanExample?.isEmpty == false) ? cleanExample : nil
        copy.alternatives = copy.alternatives
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping }
            .filter { !$0.isEmpty }
        copy.tags = WordCard.normalizeTags(copy.tags)
        copy.updatedAt = Date()
        cards[idx] = copy
        saveDatabase()
        return true
    }

    public func deleteCard(id: UUID, now: Date = Date()) {
        cards.removeAll { $0.id == id }
        deletedCards[id] = now
        compactHistory(now: now)
        saveDatabase()
    }

    public func resetProgress(id: UUID) {
        guard let idx = cards.firstIndex(where: { $0.id == id }) else { return }
        var card = cards[idx]
        card.repetition = 0
        card.intervalDays = 0
        card.easeFactor = 2.5
        card.dueDate = Date()
        card.lastReviewedAt = nil
        card.reviewCount = 0
        card.lapseCount = 0
        card.updatedAt = Date()
        cards[idx] = card
        saveDatabase()
    }

    public func findExisting(term: String, language: StudyLanguage? = nil, excludingID: UUID? = nil) -> WordCard? {
        let normalizedQuery = SpellingChecker.normalize(term)
        guard !normalizedQuery.isEmpty else { return nil }

        return cards.first { card in
            if let excludingID, card.id == excludingID {
                return false
            }
            if let language, card.language != language {
                return false
            }
            return SpellingChecker.normalize(card.term) == normalizedQuery
        }
    }

    public func gradeCard(
        id: UUID,
        grade: ReviewGrade,
        mode: StudyMode,
        now: Date = Date()
    ) {
        guard let idx = cards.firstIndex(where: { $0.id == id }) else { return }
        var updated = SpacedRepetition.schedule(card: cards[idx], grade: grade, now: now)
        updated.updatedAt = now
        cards[idx] = updated

        let entry = ReviewLogEntry(cardId: id, timestamp: now, grade: grade, mode: mode)
        reviewLogs.append(entry)
        compactHistory(now: now)

        saveDatabase()
    }

    @discardableResult
    public func importCards(_ incoming: [WordCard]) -> Int {
        var toInsert: [WordCard] = []
        var seenKeys = Set<String>()
        for item in incoming {
            let key = Self.termKey(term: item.term, language: item.language)
            if findExisting(term: item.term, language: item.language) == nil &&
                (key.isEmpty || seenKeys.insert(key).inserted) {
                deletedCards.removeValue(forKey: item.id)
                toInsert.append(item)
            }
        }
        if !toInsert.isEmpty {
            cards.insert(contentsOf: toInsert, at: 0)
            hasUnrecoveredCorruptPrimaryFile = false
            saveDatabase()
        }
        return toInsert.count
    }

    public func addSampleCards() {
        let samples: [(String, String, String?, String?, StudyLanguage)] = [
            ("époustouflant", "приголомшливий, неймовірний", "breathtaking, stunning", "Ce paysage est vraiment époustouflant.", .french),
            ("l'écureuil", "білка", "squirrel", "Un petit écureuil court dans le parc.", .french),
            ("avoir hâte de", "з нетерпінням чекати на", "to look forward to", "J'ai hâte de partir en vacances.", .french),
            ("ubiquitous", "всюдисущий, поширений скрізь", nil, "Smartphones have become ubiquitous in daily life.", .english),
            ("serendipity", "щасливий випадок, інтуїтивна знахідка", nil, "Finding that cozy café was pure serendipity.", .english)
        ]

        for (term, ua, enHint, example, lang) in samples.reversed() {
            if findExisting(term: term, language: lang) == nil {
                addCard(
                    term: term,
                    translationUA: ua,
                    englishHint: enHint,
                    example: example,
                    language: lang
                )
            }
        }
    }

    // MARK: - Queries & Stats

    public func addExtraNewCardsForToday(_ count: Int, now: Date = Date(), calendar: Calendar = .current) {
        let todayKey = SpacedRepetition.studyDayKey(for: now, calendar: calendar)
        if sessionExtraNewCardsDayKey != todayKey {
            sessionExtraNewCardsDayKey = todayKey
            sessionExtraNewCards = 0
        }
        sessionExtraNewCards += max(0, count)
    }

    public func todayNewCardsStudiedCount(now: Date = Date(), calendar: Calendar = .current) -> Int {
        let todayKey = SpacedRepetition.studyDayKey(for: now, calendar: calendar)
        var todayCountsByCard: [UUID: Int] = [:]
        for log in reviewLogs {
            if SpacedRepetition.studyDayKey(for: log.timestamp, calendar: calendar) == todayKey {
                todayCountsByCard[log.cardId, default: 0] += 1
            }
        }
        guard !todayCountsByCard.isEmpty else { return 0 }
        var studiedNew = 0
        for card in cards {
            if let todayCount = todayCountsByCard[card.id], todayCount > 0, card.reviewCount > 0, card.reviewCount <= todayCount {
                studiedNew += 1
            }
        }
        return studiedNew
    }

    public func remainingNewCardsQuota(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard settings.dailyNewCardsLimit > 0 else { return nil }
        let todayKey = SpacedRepetition.studyDayKey(for: now, calendar: calendar)
        let bonus = (sessionExtraNewCardsDayKey == todayKey) ? sessionExtraNewCards : 0
        let studied = todayNewCardsStudiedCount(now: now, calendar: calendar)
        return max(0, settings.dailyNewCardsLimit + bonus - studied)
    }

    public func queuedNewCardsCount(filter: LanguageFilter = .all, tag: String? = nil, now: Date = Date()) -> Int {
        guard let quota = remainingNewCardsQuota(now: now) else { return 0 }
        let totalNewDue = cards.reduce(into: 0) { count, card in
            if filter.matches(card.language) && card.matchesTagFilter(tag) && card.reviewCount == 0 && card.isDue(at: now) {
                count += 1
            }
        }
        return max(0, totalNewDue - quota)
    }

    public func dueCards(filter: LanguageFilter = .all, tag: String? = nil, now: Date = Date()) -> [WordCard] {
        var reviewDue: [WordCard] = []
        var newDue: [WordCard] = []
        for card in cards where filter.matches(card.language) && card.matchesTagFilter(tag) && card.isDue(at: now) {
            if card.reviewCount > 0 {
                reviewDue.append(card)
            } else {
                newDue.append(card)
            }
        }
        let sortDue: (WordCard, WordCard) -> Bool = { lhs, rhs in
            if lhs.dueDate != rhs.dueDate {
                return lhs.dueDate < rhs.dueDate
            }
            return lhs.createdAt > rhs.createdAt
        }
        reviewDue.sort(by: sortDue)
        newDue.sort(by: sortDue)

        if let quota = remainingNewCardsQuota(now: now) {
            return reviewDue + Array(newDue.prefix(quota))
        }
        return reviewDue + newDue
    }

    public func cramCards(filter: LanguageFilter = .all, tag: String? = nil, limit: Int = 10) -> [WordCard] {
        let filtered = cards.filter { filter.matches($0.language) && $0.matchesTagFilter(tag) }
        let sorted = filtered.sorted { lhs, rhs in
            let lDate = lhs.lastReviewedAt ?? .distantPast
            let rDate = rhs.lastReviewedAt ?? .distantPast
            if lDate != rDate {
                return lDate < rDate
            }
            return lhs.createdAt > rhs.createdAt
        }
        return Array(sorted.prefix(limit))
    }

    public func dueCount(filter: LanguageFilter = .all, tag: String? = nil, now: Date = Date()) -> Int {
        dueCards(filter: filter, tag: tag, now: now).count
    }

    public func todayReviewedCount(now: Date = Date()) -> Int {
        let calendar = Calendar.current
        let todayKey = SpacedRepetition.studyDayKey(for: now, calendar: calendar)
        let logCount = reviewLogs.reduce(into: 0) { count, log in
            if SpacedRepetition.studyDayKey(for: log.timestamp, calendar: calendar) == todayKey {
                count += 1
            }
        }
        return max(logCount, dailyReviewCounts[todayKey] ?? 0)
    }

    public func currentStreakDays(now: Date = Date()) -> Int {
        let calendar = Calendar.current
        var activeDays = Set(reviewLogs.map { SpacedRepetition.studyDayKey(for: $0.timestamp, calendar: calendar) })
        for (dayKey, count) in dailyReviewCounts where count > 0 {
            activeDays.insert(dayKey)
        }
        guard !activeDays.isEmpty else { return 0 }

        var streak = 0
        var cursor = SpacedRepetition.studyDayStart(for: now, calendar: calendar)

        if !activeDays.contains(SpacedRepetition.studyDayKey(for: cursor, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor),
                  activeDays.contains(SpacedRepetition.studyDayKey(for: yesterday, calendar: calendar)) else {
                return 0
            }
            cursor = yesterday
        }

        while activeDays.contains(SpacedRepetition.studyDayKey(for: cursor, calendar: calendar)) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }

        return streak
    }

    // MARK: - Persistence & Migration

    private func quarantineCorruptFile(_ fileURL: URL, in dir: URL) {
        guard let corruptData = try? Data(contentsOf: fileURL),
              let rawText = String(data: corruptData, encoding: .utf8),
              !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        // Avoid spamming duplicate quarantine files with identical bytes
        if let existing = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for name in existing where name.hasPrefix("words.corrupt_") && name.hasSuffix(".json") {
                if let prev = try? Data(contentsOf: dir.appendingPathComponent(name)), prev == corruptData {
                    return
                }
            }
        }
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        let stamp = fmt.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let quarantineURL = dir.appendingPathComponent("words.corrupt_\(stamp).json")
        try? corruptData.write(to: quarantineURL, options: .atomic)
    }

    private func decodeSinglePayload(data: Data) -> (payload: SyncPayload, hasLegacyTombstones: Bool)? {
        let hasLegacy = (String(data: data, encoding: .utf8)?.contains("\"deletedCardIDs\"") == true)
        if let unified = try? Self.decoder.decode(SyncPayload.self, from: data) {
            return (unified, hasLegacy)
        }
        if let legacyCards = try? SlovoJSON.decodeLossyCardArray(from: data, using: Self.decoder) {
            let wrapped = SyncPayload(
                cards: legacyCards,
                deletedCards: [],
                reviewLogs: [],
                dailyReviewCounts: [:],
                settings: nil,
                serverTimestamp: Date()
            )
            return (wrapped, hasLegacy)
        }
        return nil
    }

    private func decodeDirectoryPayload(at dir: URL) -> (payload: SyncPayload?, legacySettings: AppSettings?, foundLegacySidecars: Bool, needsLegacyTombstoneRewrite: Bool, unrecoveredCorruptPrimary: Bool, loadErrorMessage: String?) {
        let dirWordsURL = dir.appendingPathComponent("words.json")
        let dirBackupURL = dir.appendingPathComponent("words.backup.json")
        let dirReviewsURL = dir.appendingPathComponent("reviews.json")
        let dirDeletedURL = dir.appendingPathComponent("deleted_ids.json")
        let dirSettingsURL = dir.appendingPathComponent("settings.json")

        var cardsResult: [WordCard] = []
        var deletedResult: [UUID: Date] = [:]
        var logsByID: [UUID: ReviewLogEntry] = [:]
        var dailyCountsResult: [String: Int] = [:]
        var embeddedSettings: AppSettings?
        var serverTimestamp = Date()
        var foundAnyData = false
        var needsLegacyTombstoneRewrite = false
        var primaryWasCorrupt = false
        var loadErrorMessage: String?

        if let data = try? Data(contentsOf: dirWordsURL) {
            let isBlank = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? false
            if !isBlank {
                if let decoded = decodeSinglePayload(data: data) {
                    let unified = decoded.payload
                    cardsResult = unified.cards
                    serverTimestamp = unified.serverTimestamp
                    for rec in unified.deletedCards {
                        if let existing = deletedResult[rec.id] {
                            if rec.deletedAt > existing { deletedResult[rec.id] = rec.deletedAt }
                        } else {
                            deletedResult[rec.id] = rec.deletedAt
                        }
                    }
                    for log in unified.reviewLogs { logsByID[log.id] = log }
                    for (dayKey, count) in unified.dailyReviewCounts where count > 0 {
                        dailyCountsResult[dayKey] = max(dailyCountsResult[dayKey] ?? 0, count)
                    }
                    embeddedSettings = unified.settings
                    needsLegacyTombstoneRewrite = decoded.hasLegacyTombstones
                    foundAnyData = true
                } else {
                    quarantineCorruptFile(dirWordsURL, in: dir)
                    primaryWasCorrupt = true
                }
            }
        }

        // If primary words.json was missing or corrupt, try legacy words.backup.json and newest rolling backup
        if !foundAnyData {
            var recoveryCandidates: [URL] = [dirBackupURL]
            let backupsDir = dir.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
            if let files = try? FileManager.default.contentsOfDirectory(atPath: backupsDir.path) {
                let newestFirst = files.filter { Self.isBackupFilename($0) }.sorted().reversed()
                for name in newestFirst {
                    recoveryCandidates.append(backupsDir.appendingPathComponent(name))
                }
            }
            for candidate in recoveryCandidates {
                guard let data = try? Data(contentsOf: candidate),
                      let decoded = decodeSinglePayload(data: data) else { continue }
                let unified = decoded.payload
                cardsResult = unified.cards
                serverTimestamp = unified.serverTimestamp
                for rec in unified.deletedCards {
                    if let existing = deletedResult[rec.id] {
                        if rec.deletedAt > existing { deletedResult[rec.id] = rec.deletedAt }
                    } else {
                        deletedResult[rec.id] = rec.deletedAt
                    }
                }
                for log in unified.reviewLogs { logsByID[log.id] = log }
                for (dayKey, count) in unified.dailyReviewCounts where count > 0 {
                    dailyCountsResult[dayKey] = max(dailyCountsResult[dayKey] ?? 0, count)
                }
                embeddedSettings = unified.settings
                needsLegacyTombstoneRewrite = decoded.hasLegacyTombstones
                foundAnyData = true
                if primaryWasCorrupt {
                    loadErrorMessage = "Пошкоджений words.json збережено в карантин і відновлено з резервної копії."
                }
                break
            }
        }

        let unrecoveredCorruptPrimary = primaryWasCorrupt && !foundAnyData
        if unrecoveredCorruptPrimary {
            loadErrorMessage = "Не вдалося прочитати words.json. Оригінал збережено поруч у words.corrupt_*.json."
        }

        if let data = try? Data(contentsOf: dirDeletedURL),
           let legacyDeleted = try? Self.decoder.decode([UUID].self, from: data) {
            for id in legacyDeleted where deletedResult[id] == nil {
                deletedResult[id] = serverTimestamp
            }
            needsLegacyTombstoneRewrite = true
            foundAnyData = true
        }
        if let data = try? Data(contentsOf: dirReviewsURL),
           let legacyLogs = try? Self.decoder.decode([ReviewLogEntry].self, from: data) {
            for log in legacyLogs { logsByID[log.id] = log }
            foundAnyData = true
        }

        var legacySettings: AppSettings?
        if let data = try? Data(contentsOf: dirSettingsURL),
           let decoded = try? Self.decoder.decode(AppSettings.self, from: data) {
            legacySettings = decoded
        }

        let foundLegacySidecars = Self.legacySidecarFilenames.contains {
            FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path)
        }

        let deletedRecords = deletedResult.map { DeletedCardRecord(id: $0.key, deletedAt: $0.value) }
        let payload: SyncPayload? = foundAnyData
            ? SyncPayload(
                cards: cardsResult,
                deletedCards: deletedRecords,
                reviewLogs: logsByID.values.sorted { $0.timestamp < $1.timestamp },
                dailyReviewCounts: dailyCountsResult,
                settings: embeddedSettings ?? legacySettings,
                serverTimestamp: serverTimestamp
            )
            : nil

        return (payload, legacySettings, foundLegacySidecars, needsLegacyTombstoneRewrite, unrecoveredCorruptPrimary, loadErrorMessage)
    }

    private func loadAndMigrateFromDisk() {
        isLoading = true

        let result = decodeDirectoryPayload(at: directoryURL)
        self.lastLoadError = result.loadErrorMessage
        self.hasUnrecoveredCorruptPrimaryFile = result.unrecoveredCorruptPrimary
        var migratedFromUserDefaults = false
        var compactedOnLoad = false

        if let payload = result.payload {
            let beforeDeletedCount = payload.deletedCards.count
            let beforeLogsCount = payload.reviewLogs.count

            self.deletedCards = Dictionary(uniqueKeysWithValues: payload.deletedCards.map { ($0.id, $0.deletedAt) })
            self.reviewLogs = payload.reviewLogs
            self.dailyReviewCounts = payload.dailyReviewCounts
            compactHistory(now: Date())
            compactedOnLoad = (deletedCards.count != beforeDeletedCount) || (reviewLogs.count != beforeLogsCount)

            let activeDeletedIDs = deletedCardIDs
            self.cards = Self.deduplicateCards(payload.cards.filter { !activeDeletedIDs.contains($0.id) })
            if let embedded = payload.settings {
                self.settings = embedded
            }
        }

        // One-time migration from previous UserDefaults key -> inside words.json, then delete the key
        if !isIsolatedInstance,
           let defaultsData = UserDefaults.standard.data(forKey: Self.legacyAppSettingsDefaultsKey) {
            if result.payload?.settings == nil,
               let decoded = try? Self.decoder.decode(AppSettings.self, from: defaultsData) {
                self.settings = decoded
                migratedFromUserDefaults = true
            }
            UserDefaults.standard.removeObject(forKey: Self.legacyAppSettingsDefaultsKey)
        }

        isLoading = false
        lastPersistedCardCount = FileManager.default.fileExists(atPath: wordsURL.path) ? cards.count : 0

        let needsWrite = !result.unrecoveredCorruptPrimary && (
            migratedFromUserDefaults
            || result.foundLegacySidecars
            || result.needsLegacyTombstoneRewrite
            || compactedOnLoad
            || result.loadErrorMessage != nil
            || result.payload?.settings == nil
            || !FileManager.default.fileExists(atPath: wordsURL.path)
        )

        if needsWrite {
            saveDatabase()
        } else {
            lastKnownWordsModDate = fileModificationDate(of: wordsURL)
        }
    }

    public struct BackupSnapshotInfo: Identifiable, Equatable, Sendable {
        public let id: String
        public let dateLabel: String
        public let url: URL
        public let modifiedAt: Date
        public let fileSizeBytes: Int
        public let cardCount: Int
        public let totalReviews: Int
        public let isPreRestoreSafetyCopy: Bool
    }

    public static func backupFilename(for date: Date, calendar: Calendar = .current) -> String {
        "words_\(SpacedRepetition.studyDayKey(for: date, calendar: calendar)).json"
    }

    private static func isBackupFilename(_ name: String) -> Bool {
        name.range(of: backupFilenameRegex, options: .regularExpression) != nil
    }

    private static func isAllowedBackupFilename(_ name: String) -> Bool {
        isBackupFilename(name) || name == preRestoreBackupFilename
    }

    public func listDailyBackups() -> [BackupSnapshotInfo] {
        let backupsDir = directoryURL.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: backupsDir.path) else {
            return []
        }
        let allowed = contents.filter { Self.isAllowedBackupFilename($0) }
        let sorted = allowed.sorted { lhs, rhs in
            if lhs == Self.preRestoreBackupFilename { return true }
            if rhs == Self.preRestoreBackupFilename { return false }
            return lhs > rhs
        }

        return sorted.compactMap { name in
            let url = backupsDir.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let decoded = decodeSinglePayload(data: data) else {
                return nil
            }
            let payload = decoded.payload
            let activeDeleted = Set(payload.deletedCards.map(\.id))
            let cardCount = Self.deduplicateCards(payload.cards.filter { !activeDeleted.contains($0.id) }).count
            let activity = StudyAnalytics.dailyActivityMap(
                reviewLogs: payload.reviewLogs,
                dailyReviewCounts: payload.dailyReviewCounts
            )
            let totalReviews = activity.values.reduce(0, +)
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modDate = (attrs?[.modificationDate] as? Date) ?? payload.serverTimestamp
            let size = (attrs?[.size] as? Int) ?? data.count
            let isSafety = (name == Self.preRestoreBackupFilename)
            let dateLabel: String
            if isSafety {
                dateLabel = "Перед останнім відновленням"
            } else {
                dateLabel = name
                    .replacingOccurrences(of: "words_", with: "")
                    .replacingOccurrences(of: ".json", with: "")
            }
            return BackupSnapshotInfo(
                id: name,
                dateLabel: dateLabel,
                url: url,
                modifiedAt: modDate,
                fileSizeBytes: size,
                cardCount: cardCount,
                totalReviews: totalReviews,
                isPreRestoreSafetyCopy: isSafety
            )
        }
    }

    public func previewBackup(filename: String) -> SyncPayload? {
        guard Self.isAllowedBackupFilename(filename) else { return nil }
        let backupsDir = directoryURL.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        let targetURL = backupsDir.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: targetURL),
              let decoded = decodeSinglePayload(data: data) else {
            return nil
        }
        return decoded.payload
    }

    @discardableResult
    public func restoreFromBackup(filename: String, now: Date = Date()) throws -> Int {
        guard Self.isAllowedBackupFilename(filename) else {
            throw NSError(domain: "Slovo", code: 400, userInfo: [NSLocalizedDescriptionKey: "Неприпустиме ім'я файлу бекапу"])
        }
        let backupsDir = directoryURL.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        let targetURL = backupsDir.appendingPathComponent(filename)
        let targetData = try Data(contentsOf: targetURL)
        guard let decoded = decodeSinglePayload(data: targetData) else {
            throw NSError(domain: "Slovo", code: 422, userInfo: [NSLocalizedDescriptionKey: "Не вдалося прочитати вибрану резервну копію"])
        }

        // Snapshot current words.json BEFORE overwriting so every restore is reversible
        let preRestoreData = try? Data(contentsOf: wordsURL)
        if let preRestoreData, !preRestoreData.isEmpty {
            try? FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
            let safetyURL = backupsDir.appendingPathComponent(Self.preRestoreBackupFilename)
            try? preRestoreData.write(to: safetyURL, options: .atomic)
        }

        let payload = decoded.payload
        isLoading = true
        self.deletedCards = Dictionary(uniqueKeysWithValues: payload.deletedCards.map { ($0.id, $0.deletedAt) })
        self.reviewLogs = payload.reviewLogs
        self.dailyReviewCounts = payload.dailyReviewCounts
        compactHistory(now: now)
        let activeDeleted = deletedCardIDs
        self.cards = Self.deduplicateCards(payload.cards.filter { !activeDeleted.contains($0.id) })
        if let embeddedSettings = payload.settings {
            self.settings = embeddedSettings
        }
        isLoading = false

        hasUnrecoveredCorruptPrimaryFile = false
        lastLoadError = nil
        sessionExtraNewCards = 0
        sessionExtraNewCardsDayKey = ""

        if let encoded = try? Self.encoder.encode(exportDatabasePayload()) {
            try encoded.write(to: wordsURL, options: .atomic)
            lastPersistedCardCount = cards.count
            lastKnownWordsModDate = fileModificationDate(of: wordsURL)
        }
        return cards.count
    }

    private func rotateDailyBackupIfNeeded(now: Date = Date()) {
        guard lastPersistedCardCount > 0,
              FileManager.default.fileExists(atPath: wordsURL.path) else {
            return
        }
        let backupsDir = directoryURL.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        let todayURL = backupsDir.appendingPathComponent(Self.backupFilename(for: now))
        if !FileManager.default.fileExists(atPath: todayURL.path) {
            try? FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: wordsURL, to: todayURL)
        }
        pruneBackups(in: backupsDir)
    }

    private func pruneBackups(in backupsDir: URL) {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: backupsDir.path) else {
            return
        }
        let matching = contents.filter { Self.isBackupFilename($0) }.sorted()
        guard matching.count > Self.maxDailyBackups else { return }
        let removeCount = matching.count - Self.maxDailyBackups
        for name in matching.prefix(removeCount) {
            try? FileManager.default.removeItem(at: backupsDir.appendingPathComponent(name))
        }
    }

    private func saveDatabase() {
        guard !isSavingDatabase else { return }
        if hasUnrecoveredCorruptPrimaryFile && cards.isEmpty {
            return
        }
        isSavingDatabase = true
        defer { isSavingDatabase = false }

        if !isLoading && lastKnownWordsModDate != nil && FileManager.default.fileExists(atPath: wordsURL.path) {
            _ = reloadExternalChangesIfNeeded()
        }

        guard let data = try? Self.encoder.encode(exportDatabasePayload()) else { return }
        do {
            rotateDailyBackupIfNeeded()
            try data.write(to: wordsURL, options: .atomic)
            hasUnrecoveredCorruptPrimaryFile = false
            lastPersistedCardCount = cards.count
            lastKnownWordsModDate = fileModificationDate(of: wordsURL)
            cleanupLegacySidecarFiles(in: directoryURL)
        } catch {
            // Keep existing files untouched if write failed
        }
    }

    private func cleanupLegacySidecarFiles(in dir: URL) {
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("words.json").path) else {
            return
        }
        for name in Self.legacySidecarFilenames {
            let fileURL = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
    }

    private func cleanupOwnedFiles(in dir: URL) {
        for name in Self.ownedFilenames {
            let fileURL = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        let backupsDir = dir.appendingPathComponent(Self.backupsFolderName, isDirectory: true)
        if let backupFiles = try? FileManager.default.contentsOfDirectory(atPath: backupsDir.path) {
            for name in backupFiles where Self.isBackupFilename(name) {
                try? FileManager.default.removeItem(at: backupsDir.appendingPathComponent(name))
            }
            if let remaining = try? FileManager.default.contentsOfDirectory(atPath: backupsDir.path), remaining.isEmpty {
                try? FileManager.default.removeItem(at: backupsDir)
            }
        }
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    private func fileModificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}
