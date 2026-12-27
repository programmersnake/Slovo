import Foundation

public enum SlovoJSON {
    public static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    private static let isoLock = NSLock()
    private static let standardISOFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let fractionalISOFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)

            isoLock.lock()
            let parsed = standardISOFormatter.date(from: str) ?? fractionalISOFormatter.date(from: str)
            isoLock.unlock()

            if let date = parsed {
                return date
            }

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date string: \(str)"
            )
        }
        return dec
    }

    public static func decodeLossyCardArray(from data: Data, using decoder: JSONDecoder = makeDecoder()) throws -> [WordCard] {
        let elements = try decoder.decode([LossyElement<WordCard>].self, from: data)
        return elements.compactMap(\.value)
    }
}

private struct LossyElement<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: Decoder) throws {
        self.value = try? Element(from: decoder)
    }
}

public enum StudyLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case french = "fr"
    case english = "en"

    public var id: String { rawValue }

    public var flag: String {
        switch self {
        case .french: return "🇫🇷"
        case .english: return "🇬🇧"
        }
    }

    public var shortCode: String {
        rawValue.uppercased()
    }

    public var title: String {
        switch self {
        case .french: return "Французька"
        case .english: return "Англійська"
        }
    }

    public var recallPrompt: String {
        switch self {
        case .french: return "Згадай французькою"
        case .english: return "Згадай англійською"
        }
    }

    public var voiceLocale: String {
        switch self {
        case .french: return "fr-FR"
        case .english: return "en-US"
        }
    }

    public var diacritics: [String] {
        switch self {
        case .french: return ["é", "è", "ê", "ë", "à", "â", "ç", "ù", "û", "ô", "î", "ï", "œ", "'"]
        case .english: return []
        }
    }

    public var articlePrefixes: [String] {
        switch self {
        case .french: return ["l'", "le ", "la ", "les ", "un ", "une ", "des "]
        case .english: return []
        }
    }

    public var detectorUniqueCharacters: String {
        switch self {
        case .french: return "éèêëàâäçùûüôöîïÿœæÉÈÊËÀÂÄÇÙÛÜÔÖÎÏŸŒÆ"
        case .english: return ""
        }
    }

    public var detectorPrefixes: [String] {
        switch self {
        case .french:
            return ["le ", "la ", "les ", "un ", "une ", "des ", "du ", "au ", "aux ",
                    "l'", "l’", "d'", "d’", "s'", "s’", "qu'", "qu’", "c'est ", "se ", "ne ", "avoir ", "être "]
        case .english:
            return ["to ", "the "]
        }
    }

    public var preferredVoiceLocales: [String] {
        switch self {
        case .french: return ["fr-FR", "fr-CA"]
        case .english: return ["en-US", "en-GB"]
        }
    }

    public var supportsEnglishBridgeHint: Bool {
        switch self {
        case .french: return true
        case .english: return false
        }
    }

    public var termPlaceholder: String {
        switch self {
        case .french: return "Слово або фраза (напр. l'écureuil)..."
        case .english: return "Слово або фраза (напр. take care)..."
        }
    }

    private static let englishContractions: [String: String] = [
        "cannot": "can not",
        "can't": "can not",
        "won't": "will not",
        "i'm": "i am",
        "you're": "you are",
        "we're": "we are",
        "they're": "they are",
        "let's": "let us",
        "i'll": "i will",
        "you'll": "you will",
        "he'll": "he will",
        "she'll": "she will",
        "it'll": "it will",
        "we'll": "we will",
        "they'll": "they will",
        "i've": "i have",
        "you've": "you have",
        "we've": "we have",
        "they've": "they have",
        "don't": "do not",
        "doesn't": "does not",
        "didn't": "did not",
        "couldn't": "could not",
        "wouldn't": "would not",
        "shouldn't": "should not",
        "isn't": "is not",
        "aren't": "are not",
        "wasn't": "was not",
        "weren't": "were not",
        "haven't": "have not",
        "hasn't": "has not",
        "hadn't": "had not",
        "mustn't": "must not"
    ]

    private static let ambiguousSContractionStems: [String: String] = [
        "he's": "he", "she's": "she", "it's": "it",
        "that's": "that", "there's": "there", "here's": "here",
        "what's": "what", "who's": "who", "where's": "where", "how's": "how"
    ]
    private static let ambiguousDContractionStems: [String: String] = [
        "i'd": "i", "you'd": "you", "he'd": "he",
        "she'd": "she", "it'd": "it", "we'd": "we", "they'd": "they"
    ]

    public func expandContractions(_ normalized: String) -> String {
        switch self {
        case .french:
            return normalized
        case .english:
            return normalized
                .split(separator: " ")
                .map { token -> String in
                    let word = String(token)
                    return Self.englishContractions[word] ?? word
                }
                .joined(separator: " ")
        }
    }

    public func areExpandedStringsEquivalent(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        guard self == .english else { return false }
        let a = lhs.split(separator: " ").map(String.init)
        let b = rhs.split(separator: " ").map(String.init)
        var i = 0
        var j = 0
        while i < a.count && j < b.count {
            if a[i] == b[j] {
                i += 1
                j += 1
            } else if let stem = Self.ambiguousSContractionStems[a[i]],
                      j + 1 < b.count, b[j] == stem, (b[j + 1] == "is" || b[j + 1] == "has") {
                i += 1
                j += 2
            } else if let stem = Self.ambiguousSContractionStems[b[j]],
                      i + 1 < a.count, a[i] == stem, (a[i + 1] == "is" || a[i + 1] == "has") {
                i += 2
                j += 1
            } else if let stem = Self.ambiguousDContractionStems[a[i]],
                      j + 1 < b.count, b[j] == stem, (b[j + 1] == "would" || b[j + 1] == "had") {
                i += 1
                j += 2
            } else if let stem = Self.ambiguousDContractionStems[b[j]],
                      i + 1 < a.count, a[i] == stem, (a[i + 1] == "would" || a[i + 1] == "had") {
                i += 2
                j += 1
            } else {
                return false
            }
        }
        return i == a.count && j == b.count
    }
}

public enum LanguageFilter: Hashable, CaseIterable, Identifiable, Sendable {
    case all
    case language(StudyLanguage)

    public static var allCases: [LanguageFilter] {
        [.all] + StudyLanguage.allCases.map { .language($0) }
    }

    public var id: String {
        switch self {
        case .all: return "all"
        case .language(let lang): return lang.rawValue
        }
    }

    public var title: String {
        switch self {
        case .all: return "Усі"
        case .language(let lang): return "\(lang.flag) \(lang.shortCode)"
        }
    }

    public func matches(_ language: StudyLanguage) -> Bool {
        switch self {
        case .all: return true
        case .language(let target): return language == target
        }
    }
}

/// Kept for backward-compatible decoding of existing `reviews.json` and `settings.json`.
public enum StudyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case flashcard
    case typing

    public var id: String { rawValue }
}

public enum FlashcardDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    case direct = "direct"
    case reverse = "reverse"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .direct: return "Іноземна → UA"
        case .reverse: return "UA → Іноземна"
        }
    }

    public var shortTitle: String {
        switch self {
        case .direct: return "Прямі"
        case .reverse: return "Реверс"
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = (raw == "reverse") ? .reverse : .direct
    }
}

public enum GrammaticalGender: String, Codable, Equatable, Hashable, Sendable {
    case masculine
    case feminine

    public var shortBadge: String {
        self == .masculine ? "m." : "f."
    }

    public var articleLabel: String {
        self == .masculine ? "le / un" : "la / une"
    }
}

public enum DictionarySortOrder: String, CaseIterable, Identifiable, Sendable {
    case newest = "Новіші"
    case alphabetical = "За алфавітом"
    case hardest = "Найскладніші"
    case dueSoonest = "Найближчі до повторення"

    public var id: String { rawValue }

    public static func sort(_ cards: [WordCard], by order: DictionarySortOrder) -> [WordCard] {
        switch order {
        case .newest:
            return cards.sorted { $0.createdAt > $1.createdAt }
        case .alphabetical:
            return cards.sorted { lhs, rhs in
                let cmp = lhs.term.localizedCaseInsensitiveCompare(rhs.term)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.createdAt > rhs.createdAt
            }
        case .hardest:
            return cards.sorted { lhs, rhs in
                if lhs.lapseCount != rhs.lapseCount { return lhs.lapseCount > rhs.lapseCount }
                if lhs.easeFactor != rhs.easeFactor { return lhs.easeFactor < rhs.easeFactor }
                if lhs.reviewCount != rhs.reviewCount { return lhs.reviewCount > rhs.reviewCount }
                return lhs.createdAt > rhs.createdAt
            }
        case .dueSoonest:
            return cards.sorted { lhs, rhs in
                if lhs.dueDate != rhs.dueDate { return lhs.dueDate < rhs.dueDate }
                let lhsReviewed = lhs.reviewCount > 0
                let rhsReviewed = rhs.reviewCount > 0
                if lhsReviewed != rhsReviewed { return lhsReviewed }
                return lhs.createdAt > rhs.createdAt
            }
        }
    }
}

public enum PracticeGame: String, Codable, CaseIterable, Identifiable, Sendable {
    case pairs
    case choice
    case spelling

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pairs: return "Пари"
        case .choice: return "Вибір 1 з 4"
        case .spelling: return "Правопис"
        }
    }

    public var subtitle: String {
        switch self {
        case .pairs: return "З'єднай слова та переклади"
        case .choice: return "Спокійний раунд на твоїх словах"
        case .spelling: return "За перекладом або на слух"
        }
    }

    public var icon: String {
        switch self {
        case .pairs: return "square.grid.2x2.fill"
        case .choice: return "checklist"
        case .spelling: return "pencil.and.outline"
        }
    }
}

public enum ReviewGrade: Int, Codable, CaseIterable, Identifiable, Sendable {
    case again = 1
    case hard = 2
    case good = 3
    case easy = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .again: return "Ще раз"
        case .hard: return "Важко"
        case .good: return "Добре"
        case .easy: return "Легко"
        }
    }

    public var keyHint: String {
        "\(rawValue)"
    }
}

public enum HotKeyPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case optionSpace
    case ctrlOptionSpace
    case optionA
    case cmdShiftL

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .optionSpace: return "⌥ + Space (рекомендовано)"
        case .ctrlOptionSpace: return "⌃ + ⌥ + Space"
        case .optionA: return "⌥ + A"
        case .cmdShiftL: return "⌘ + ⇧ + L"
        }
    }

    public var shortLabel: String {
        switch self {
        case .optionSpace: return "⌥Space"
        case .ctrlOptionSpace: return "⌃⌥Space"
        case .optionA: return "⌥A"
        case .cmdShiftL: return "⌘⇧L"
        }
    }

    public var keyCode: UInt32 {
        switch self {
        case .optionSpace, .ctrlOptionSpace: return 49
        case .optionA: return 0
        case .cmdShiftL: return 37
        }
    }

    public var carbonModifiers: UInt32 {
        switch self {
        case .optionSpace: return 2048
        case .ctrlOptionSpace: return 4096 | 2048
        case .optionA: return 2048
        case .cmdShiftL: return 256 | 512
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let dailyNewCardsLimitOptions: [Int] = [5, 10, 15, 20, 30, 0]

    public var defaultLanguage: StudyLanguage
    public var flashcardDirection: FlashcardDirection
    public var autoSpeakOnReveal: Bool
    public var showEnglishHintInTyping: Bool
    public var hotKeyPreset: HotKeyPreset
    /// Maximum number of brand-new (`reviewCount == 0`) cards surfaced per study day. `0` = unlimited.
    public var dailyNewCardsLimit: Int
    public var updatedAt: Date?
    public private(set) var isFullMacSettings: Bool = true

    private enum CodingKeys: String, CodingKey {
        case defaultLanguage
        case flashcardDirection
        case autoSpeakOnReveal
        case showEnglishHintInTyping
        case hotKeyPreset
        case dailyNewCardsLimit
        case updatedAt
    }

    public init(
        defaultLanguage: StudyLanguage = .french,
        flashcardDirection: FlashcardDirection = .direct,
        autoSpeakOnReveal: Bool = true,
        showEnglishHintInTyping: Bool = true,
        hotKeyPreset: HotKeyPreset = .optionSpace,
        dailyNewCardsLimit: Int = 20,
        updatedAt: Date? = nil
    ) {
        self.defaultLanguage = defaultLanguage
        self.flashcardDirection = flashcardDirection
        self.autoSpeakOnReveal = autoSpeakOnReveal
        self.showEnglishHintInTyping = showEnglishHintInTyping
        self.hotKeyPreset = hotKeyPreset
        self.dailyNewCardsLimit = max(0, dailyNewCardsLimit)
        self.updatedAt = updatedAt
        self.isFullMacSettings = true
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.defaultLanguage = try container.decodeIfPresent(StudyLanguage.self, forKey: .defaultLanguage) ?? .french
        self.flashcardDirection = try container.decodeIfPresent(FlashcardDirection.self, forKey: .flashcardDirection) ?? .direct
        self.autoSpeakOnReveal = try container.decodeIfPresent(Bool.self, forKey: .autoSpeakOnReveal) ?? true
        self.showEnglishHintInTyping = try container.decodeIfPresent(Bool.self, forKey: .showEnglishHintInTyping) ?? true
        self.hotKeyPreset = try container.decodeIfPresent(HotKeyPreset.self, forKey: .hotKeyPreset) ?? .optionSpace
        self.dailyNewCardsLimit = max(0, try container.decodeIfPresent(Int.self, forKey: .dailyNewCardsLimit) ?? 20)
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        self.isFullMacSettings = container.contains(.defaultLanguage) && container.contains(.hotKeyPreset)
    }

    public static func == (lhs: AppSettings, rhs: AppSettings) -> Bool {
        lhs.defaultLanguage == rhs.defaultLanguage &&
        lhs.flashcardDirection == rhs.flashcardDirection &&
        lhs.autoSpeakOnReveal == rhs.autoSpeakOnReveal &&
        lhs.showEnglishHintInTyping == rhs.showEnglishHintInTyping &&
        lhs.hotKeyPreset == rhs.hotKeyPreset &&
        lhs.dailyNewCardsLimit == rhs.dailyNewCardsLimit
    }
}

public struct ReviewLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let cardId: UUID
    public let timestamp: Date
    public let grade: ReviewGrade
    public let mode: StudyMode

    public init(
        id: UUID = UUID(),
        cardId: UUID,
        timestamp: Date = Date(),
        grade: ReviewGrade,
        mode: StudyMode = .flashcard
    ) {
        self.id = id
        self.cardId = cardId
        self.timestamp = timestamp
        self.grade = grade
        self.mode = mode
    }
}

public enum MaturityStage: String, Codable, CaseIterable, Identifiable, Sendable {
    case new = "Нове"
    case learning = "Вивчається"
    case familiar = "Знайоме"
    case mastered = "Засвоєне"

    public var id: String { rawValue }
}

public struct WordCard: Identifiable, Codable, Equatable, Sendable {
    public static let cefrTags: [String] = ["A1", "A2", "B1", "B2", "C1", "C2"]
    public static let suggestedCategoryTags: [String] = [
        "basics", "phrases", "travel", "food", "shopping", "work", "daily", "feelings", "help", "verbs"
    ]
    public static let suggestedTags: [String] = suggestedCategoryTags + ["A1", "A2", "B1", "B2"]
    public static let untaggedFilterValue: String = "__untagged__"

    public let id: UUID
    public var term: String
    public var translationUA: String
    public var englishHint: String?
    public var example: String?
    public var alternatives: [String]
    public var tags: [String]
    public var language: StudyLanguage

    public var repetition: Int
    public var intervalDays: Double
    public var easeFactor: Double
    public var dueDate: Date
    public var lastReviewedAt: Date?
    public var reviewCount: Int
    public var lapseCount: Int
    public let createdAt: Date
    public var updatedAt: Date

    public static func normalizeTag(_ raw: String) -> String? {
        var cleaned = raw.precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        cleaned = cleaned
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !cleaned.isEmpty else { return nil }
        let upper = cleaned.uppercased()
        if cefrTags.contains(upper) {
            return upper
        }
        return cleaned.lowercased()
    }

    public static func normalizeTags(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            guard let tag = normalizeTag(item), !seen.contains(tag) else { continue }
            seen.insert(tag)
            result.append(tag)
        }
        return result
    }

    public static func parseTagsInput(_ input: String) -> [String] {
        let parts = input.split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
        return normalizeTags(parts)
    }

    public func hasTag(_ tag: String) -> Bool {
        guard let target = Self.normalizeTag(tag) else { return false }
        return tags.contains(target)
    }

    public func matchesTagFilter(_ tagFilter: String?) -> Bool {
        guard let tagFilter, !tagFilter.isEmpty else { return true }
        if tagFilter == Self.untaggedFilterValue { return tags.isEmpty }
        return hasTag(tagFilter)
    }

    public init(
        id: UUID = UUID(),
        term: String,
        translationUA: String,
        englishHint: String? = nil,
        example: String? = nil,
        alternatives: [String] = [],
        tags: [String] = [],
        language: StudyLanguage,
        repetition: Int = 0,
        intervalDays: Double = 0,
        easeFactor: Double = 2.5,
        dueDate: Date = Date(),
        lastReviewedAt: Date? = nil,
        reviewCount: Int = 0,
        lapseCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.term = term.precomposedStringWithCanonicalMapping
        self.translationUA = translationUA.precomposedStringWithCanonicalMapping
        let cleanHint = englishHint?.precomposedStringWithCanonicalMapping
        self.englishHint = cleanHint
        let cleanExample = example?.precomposedStringWithCanonicalMapping
        self.example = cleanExample
        self.alternatives = alternatives.map(\.precomposedStringWithCanonicalMapping)
        self.tags = Self.normalizeTags(tags)
        self.language = language
        self.repetition = repetition
        self.intervalDays = intervalDays
        self.easeFactor = easeFactor
        self.dueDate = dueDate
        self.lastReviewedAt = lastReviewedAt
        self.reviewCount = reviewCount
        self.lapseCount = lapseCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? lastReviewedAt ?? createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.term = (try container.decode(String.self, forKey: .term)).precomposedStringWithCanonicalMapping
        self.translationUA = (try container.decode(String.self, forKey: .translationUA)).precomposedStringWithCanonicalMapping
        self.englishHint = (try container.decodeIfPresent(String.self, forKey: .englishHint))?.precomposedStringWithCanonicalMapping
        self.example = (try container.decodeIfPresent(String.self, forKey: .example))?.precomposedStringWithCanonicalMapping
        self.alternatives = (try container.decodeIfPresent([String].self, forKey: .alternatives) ?? []).map(\.precomposedStringWithCanonicalMapping)
        self.tags = Self.normalizeTags(try container.decodeIfPresent([String].self, forKey: .tags) ?? [])
        self.language = try container.decode(StudyLanguage.self, forKey: .language)
        self.repetition = try container.decodeIfPresent(Int.self, forKey: .repetition) ?? 0
        self.intervalDays = try container.decodeIfPresent(Double.self, forKey: .intervalDays) ?? 0
        self.easeFactor = try container.decodeIfPresent(Double.self, forKey: .easeFactor) ?? 2.5
        self.dueDate = try container.decodeIfPresent(Date.self, forKey: .dueDate) ?? Date()
        self.lastReviewedAt = try container.decodeIfPresent(Date.self, forKey: .lastReviewedAt)
        self.reviewCount = try container.decodeIfPresent(Int.self, forKey: .reviewCount) ?? 0
        self.lapseCount = try container.decodeIfPresent(Int.self, forKey: .lapseCount) ?? 0
        let decodedCreatedAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.createdAt = decodedCreatedAt
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
            ?? self.lastReviewedAt
            ?? decodedCreatedAt
    }

    public static let leechLapseThreshold: Int = 5

    public func isDue(at now: Date = Date()) -> Bool {
        dueDate <= now
    }

    public var isLeech: Bool {
        lapseCount >= Self.leechLapseThreshold
    }

    public var maturityStage: MaturityStage {
        if reviewCount == 0 {
            return .new
        } else if intervalDays < 7 {
            return .learning
        } else if intervalDays < 21 {
            return .familiar
        } else {
            return .mastered
        }
    }

    /// Detects unambiguous French grammatical gender from articles or explicit `(m)`/`(f)` markers.
    /// Ambiguous `l'`, `les`, `des` without an explicit marker intentionally return `nil`.
    public var frenchGender: GrammaticalGender? {
        guard language == .french else { return nil }
        let lower = term
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
        guard !lower.isEmpty else { return nil }

        // Check explicit parenthetical markers first (e.g., "l'arbre (m)", "l'eau (f)")
        let mascMarkers = ["(m)", "(m.)", "(masc)", "(masc.)"]
        let femMarkers = ["(f)", "(f.)", "(fem)", "(fem.)", "(fém)", "(fém.)"]
        if mascMarkers.contains(where: { lower.contains($0) }) { return .masculine }
        if femMarkers.contains(where: { lower.contains($0) }) { return .feminine }

        // Skip common non-noun idioms and object-pronoun + infinitive phrases
        let nonNounPrefixes = [
            "un peu", "une fois", "la plupart", "le plus", "le moins", "le mieux",
            "le même", "la même", "un autre", "une autre",
            "le faire", "la faire", "le voir", "la voir", "le dire", "la dire",
            "le prendre", "la prendre", "le mettre", "la mettre"
        ]
        if nonNounPrefixes.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") }) {
            return nil
        }

        // Unambiguous leading noun articles only (exclude preposition contractions du/au/de la/à la)
        let mascPrefixes = ["le ", "un "]
        let femPrefixes = ["la ", "une "]
        if mascPrefixes.contains(where: { lower.hasPrefix($0) }) { return .masculine }
        if femPrefixes.contains(where: { lower.hasPrefix($0) }) { return .feminine }

        return nil
    }
}

public struct DeletedCardRecord: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var deletedAt: Date

    public init(id: UUID, deletedAt: Date = Date()) {
        self.id = id
        self.deletedAt = deletedAt
    }
}

public struct SyncPayload: Codable, Equatable, Sendable {
    public var cards: [WordCard]
    public var deletedCards: [DeletedCardRecord]
    public var reviewLogs: [ReviewLogEntry]
    public var dailyReviewCounts: [String: Int]
    public var settings: AppSettings?
    public var serverTimestamp: Date

    public var deletedCardIDs: [UUID] {
        deletedCards.map(\.id)
    }

    private enum CodingKeys: String, CodingKey {
        case cards
        case deletedCards
        case deletedCardIDs
        case reviewLogs
        case dailyReviewCounts
        case settings
        case serverTimestamp
    }

    public init(
        cards: [WordCard],
        deletedCards: [DeletedCardRecord] = [],
        deletedCardIDs: [UUID] = [],
        reviewLogs: [ReviewLogEntry],
        dailyReviewCounts: [String: Int] = [:],
        settings: AppSettings? = nil,
        serverTimestamp: Date = Date()
    ) {
        self.cards = cards
        var mergedDeleted: [UUID: Date] = [:]
        for record in deletedCards {
            if let existing = mergedDeleted[record.id] {
                if record.deletedAt > existing {
                    mergedDeleted[record.id] = record.deletedAt
                }
            } else {
                mergedDeleted[record.id] = record.deletedAt
            }
        }
        for id in deletedCardIDs where mergedDeleted[id] == nil {
            mergedDeleted[id] = serverTimestamp
        }
        self.deletedCards = mergedDeleted
            .map { DeletedCardRecord(id: $0.key, deletedAt: $0.value) }
            .sorted { lhs, rhs in
                if lhs.deletedAt != rhs.deletedAt { return lhs.deletedAt > rhs.deletedAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        self.reviewLogs = reviewLogs
        self.dailyReviewCounts = dailyReviewCounts.filter { $0.value > 0 }
        self.settings = settings
        self.serverTimestamp = serverTimestamp
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let serverTimestamp = try container.decodeIfPresent(Date.self, forKey: .serverTimestamp) ?? Date()
        let cards = (try container.decodeIfPresent([LossyElement<WordCard>].self, forKey: .cards) ?? []).compactMap(\.value)
        let deletedRecords = (try container.decodeIfPresent([LossyElement<DeletedCardRecord>].self, forKey: .deletedCards) ?? []).compactMap(\.value)
        let legacyIDs = try container.decodeIfPresent([UUID].self, forKey: .deletedCardIDs) ?? []
        let reviewLogs = (try container.decodeIfPresent([LossyElement<ReviewLogEntry>].self, forKey: .reviewLogs) ?? []).compactMap(\.value)
        let dailyCounts = try container.decodeIfPresent([String: Int].self, forKey: .dailyReviewCounts) ?? [:]
        let settings = try container.decodeIfPresent(AppSettings.self, forKey: .settings)

        self.init(
            cards: cards,
            deletedCards: deletedRecords,
            deletedCardIDs: legacyIDs,
            reviewLogs: reviewLogs,
            dailyReviewCounts: dailyCounts,
            settings: settings,
            serverTimestamp: serverTimestamp
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cards, forKey: .cards)
        try container.encode(deletedCards, forKey: .deletedCards)
        try container.encode(reviewLogs, forKey: .reviewLogs)
        try container.encode(dailyReviewCounts.filter { $0.value > 0 }, forKey: .dailyReviewCounts)
        try container.encodeIfPresent(settings, forKey: .settings)
        try container.encode(serverTimestamp, forKey: .serverTimestamp)
    }
}
