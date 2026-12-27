import Foundation

public enum SpellingResult: Equatable, Sendable {
    case exact
    case synonym(matched: String, expected: String)
    case nearMatch(reason: String, expected: String)
    case incorrect(expected: String)

    public var isPass: Bool {
        switch self {
        case .exact, .synonym, .nearMatch: return true
        case .incorrect: return false
        }
    }
}

public enum SpellingChecker {
    private static let apostropheSet = CharacterSet(charactersIn: "'")
    private static let optionalPunctuationSet = CharacterSet(charactersIn: ".,!?;:\"“”„«»…¡¿()[]-–—")

    public static func normalize(_ text: String) -> String {
        var result = text
            .precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
            .replacingOccurrences(of: "`", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing parenthetical annotations like "maison (f)", "(m)", or "l'eau(f)"
        // without stripping attached inflectional suffixes like "ami(e)" or "prêt(e)".
        if let range = result.range(
            of: #"(?:\s+\([^)]*\)|^\([^)]*\)|\((?:m|f|masc|fem|fém|pl)\.?\))\s*$"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            result.removeSubrange(range)
        }

        // Ignore sentence punctuation and dashes while keeping `/` and internal apostrophes
        result = result.replacingOccurrences(
            of: #"[.,!?;:"“”„«»…¡¿()\[\]\-–—]"#,
            with: " ",
            options: .regularExpression
        )

        // Collapse internal whitespace and trim stray leading/trailing apostrophes
        let components = result
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: apostropheSet) }
            .filter { !$0.isEmpty }
        return components.joined(separator: " ").lowercased()
    }

    public static func check(
        expected: String,
        actual: String,
        language: StudyLanguage,
        acceptedSynonyms: [String] = []
    ) -> SpellingResult {
        let actualNorm = normalize(actual)
        guard !actualNorm.isEmpty else {
            return .incorrect(expected: expected)
        }
        let actualExpanded = language.expandContractions(actualNorm)

        let expectedVariants = expandSlashVariants(expected)
        var firstNear: SpellingResult?
        for variant in expectedVariants {
            let res = compareSingle(
                expected: variant,
                actualNorm: actualNorm,
                actualExpanded: actualExpanded,
                language: language
            )
            switch res {
            case .exact:
                return .exact
            case .nearMatch(let reason, _):
                if firstNear == nil {
                    firstNear = .nearMatch(reason: reason, expected: expected)
                }
            case .synonym, .incorrect:
                break
            }
        }
        if let firstNear {
            return firstNear
        }

        for syn in acceptedSynonyms {
            for variant in expandSlashVariants(syn) {
                let res = compareSingle(
                    expected: variant,
                    actualNorm: actualNorm,
                    actualExpanded: actualExpanded,
                    language: language
                )
                switch res {
                case .exact, .nearMatch:
                    return .synonym(matched: syn, expected: expected)
                case .synonym, .incorrect:
                    break
                }
            }
        }

        return .incorrect(expected: expected)
    }

    private static let attachedOptionalSuffixRegex = try? NSRegularExpression(
        pattern: #"([^\s()/]+)\(([^)\s/]{1,6})\)"#
    )
    private static let grammarMarkerOnlyRegex = try? NSRegularExpression(
        pattern: #"^(?:m|f|masc|fem|fém|pl)\.?$"#,
        options: [.caseInsensitive]
    )

    private static func expandAttachedSuffixes(_ text: String) -> String {
        guard text.contains("("), let regex = attachedOptionalSuffixRegex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = text
        for match in matches.reversed() {
            let stem = ns.substring(with: match.range(at: 1))
            let suffix = ns.substring(with: match.range(at: 2))
            if let markerRx = grammarMarkerOnlyRegex,
               markerRx.firstMatch(in: suffix, range: NSRange(location: 0, length: (suffix as NSString).length)) != nil {
                continue
            }
            if let swiftRange = Range(match.range, in: out) {
                out.replaceSubrange(swiftRange, with: "\(stem)/\(stem)\(suffix)")
            }
        }
        return out
    }

    private static func expandInlineTokenSlashes(_ phrase: String) -> [String] {
        guard phrase.contains("/") else { return [phrase] }
        let tokens = phrase.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var combos: [[String]] = [[]]
        for token in tokens {
            if token.contains("/") {
                let choices = token
                    .split(separator: "/")
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !choices.isEmpty {
                    var next: [[String]] = []
                    for prefix in combos {
                        for choice in choices {
                            next.append(prefix + [choice])
                            if next.count >= 8 { break }
                        }
                        if next.count >= 8 { break }
                    }
                    combos = next
                    continue
                }
            }
            for i in combos.indices {
                combos[i].append(token)
            }
        }
        return combos.map { $0.joined(separator: " ") }.filter { !$0.isEmpty }
    }

    private static func expandSlashVariants(_ term: String) -> [String] {
        var variants: [String] = [term]
        guard term.contains("/") || term.contains("(") else { return variants }

        let expanded = expandAttachedSuffixes(term)
        let spacedParts = expanded
            .replacingOccurrences(of: #"\s+/\s*|\s*/\s+"#, with: "\u{0000}", options: .regularExpression)
            .split(separator: "\u{0000}")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for part in spacedParts {
            for candidate in expandInlineTokenSlashes(part) where !variants.contains(candidate) {
                variants.append(candidate)
            }
        }
        return variants
    }

    private static func compareSingle(
        expected: String,
        actualNorm: String,
        actualExpanded: String,
        language: StudyLanguage
    ) -> SpellingResult {
        let expNorm = normalize(expected)
        guard !expNorm.isEmpty else {
            return .incorrect(expected: expected)
        }
        let expExpanded = language.expandContractions(expNorm)

        if expNorm == actualNorm || language.areExpandedStringsEquivalent(expExpanded, actualExpanded) {
            return .exact
        }

        let locale = Locale(identifier: language.voiceLocale)
        let foldedExp = expNorm.folding(options: .diacriticInsensitive, locale: locale)
        let foldedAct = actualNorm.folding(options: .diacriticInsensitive, locale: locale)
        let foldedExpExpanded = expExpanded.folding(options: .diacriticInsensitive, locale: locale)
        let foldedActExpanded = actualExpanded.folding(options: .diacriticInsensitive, locale: locale)

        if foldedExp == foldedAct || language.areExpandedStringsEquivalent(foldedExpExpanded, foldedActExpanded) {
            return .nearMatch(reason: "Майже! Зверни увагу на діакритичні знаки / наголоси", expected: expected)
        }

        if !language.articlePrefixes.isEmpty {
            let coreExpected = stripArticle(expNorm, prefixes: language.articlePrefixes)
            let coreActual = stripArticle(actualNorm, prefixes: language.articlePrefixes)
            if coreExpected != expNorm {
                if coreExpected == coreActual {
                    return .nearMatch(reason: "Слово правильне, але не забудь артикль", expected: expected)
                }
                let foldedCoreExpected = coreExpected.folding(options: .diacriticInsensitive, locale: locale)
                let foldedCoreActual = coreActual.folding(options: .diacriticInsensitive, locale: locale)
                if foldedCoreExpected == foldedCoreActual {
                    return .nearMatch(reason: "Слово вгадано, але перевір артикль та наголоси", expected: expected)
                }
            }
        }

        return .incorrect(expected: expected)
    }

    private static func comparableChar(_ ch: Character) -> String {
        if ch.isWhitespace { return " " }
        switch ch {
        case "’", "‘", "ʼ", "`": return "'"
        case "–", "—": return "-"
        default: return String(ch).lowercased()
        }
    }

    private static func isOptionalPunctuation(_ ch: Character) -> Bool {
        ch.unicodeScalars.allSatisfy { optionalPunctuationSet.contains($0) }
    }

    public static func characterDiff(expected: String, actual: String) -> [(Character, Bool)] {
        let expChars = Array(
            expected
                .precomposedStringWithCanonicalMapping
                .trimmingCharacters(in: .whitespacesAndNewlines)
        )
        let rawAct = actual
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let collapsedAct = rawAct
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let rawActChars = Array(collapsedAct)
        let actLimit = min(rawActChars.count, min(512, max(expChars.count * 2, 256)))
        let actChars = Array(rawActChars.prefix(actLimit))

        let m = expChars.count
        let n = actChars.count
        guard m > 0 else { return [] }

        let expKeys = expChars.map(comparableChar)
        let actKeys = actChars.map(comparableChar)

        if m * n > 40_000 {
            return expChars.enumerated().map { idx, ch in
                let ok = (idx < actKeys.count && expKeys[idx] == actKeys[idx]) || isOptionalPunctuation(ch)
                return (ch, ok)
            }
        }

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if expKeys[i] == actKeys[j] {
                        dp[i][j] = 1 + dp[i + 1][j + 1]
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        var result: [(Character, Bool)] = []
        result.reserveCapacity(m)
        var i = 0
        var j = 0
        while i < m {
            if j < n && expKeys[i] == actKeys[j] {
                result.append((expChars[i], true))
                i += 1
                j += 1
            } else if j == n || dp[i + 1][j] >= dp[i][j + 1] {
                let ch = expChars[i]
                result.append((ch, isOptionalPunctuation(ch)))
                i += 1
            } else {
                j += 1
            }
        }
        return result
    }

    public static func maskableLetterCount(for term: String) -> Int {
        let trimmed = term
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var count = 0
        for ch in trimmed {
            if !(ch.isWhitespace || ch.isPunctuation || ch == "'" || ch == "’" || ch == "-") {
                count += 1
            }
        }
        return count
    }

    public static func hintStep(for totalLetters: Int) -> Int {
        max(1, min(3, totalLetters / 6))
    }

    public static func maskedHint(for term: String, revealedCount: Int) -> String {
        let trimmed = term
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var output = ""
        var letterIndex = 0
        for ch in trimmed {
            if ch.isWhitespace || ch.isPunctuation || ch == "'" || ch == "’" || ch == "-" {
                output.append(ch)
            } else {
                if letterIndex < revealedCount {
                    output.append(ch)
                } else {
                    output.append("_")
                }
                letterIndex += 1
            }
        }
        return output
    }

    private static func stripArticle(_ normalized: String, prefixes: [String]) -> String {
        for article in prefixes {
            if normalized.hasPrefix(article) {
                return String(normalized.dropFirst(article.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return normalized
    }
}
