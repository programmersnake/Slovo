import Foundation

public enum SpellingResult: Equatable, Sendable {
    case exact
    case nearMatch(reason: String, expected: String)
    case incorrect(expected: String)
}

public enum SpellingChecker {
    public static func normalize(_ text: String) -> String {
        var result = text
            .precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "ʼ", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing parenthetical annotations like "(f)", "(m)", "(pl)"
        if let range = result.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) {
            result.removeSubrange(range)
        }

        // Collapse internal whitespace
        let components = result.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return components.joined(separator: " ").lowercased()
    }

    public static func check(expected: String, actual: String, language: StudyLanguage) -> SpellingResult {
        let normalizedExpected = normalize(expected)
        let normalizedActual = normalize(actual)

        guard !normalizedActual.isEmpty else {
            return .incorrect(expected: expected)
        }

        if normalizedExpected == normalizedActual {
            return .exact
        }

        let foldedExpected = normalizedExpected.folding(options: .diacriticInsensitive, locale: Locale(identifier: language.voiceLocale))
        let foldedActual = normalizedActual.folding(options: .diacriticInsensitive, locale: Locale(identifier: language.voiceLocale))

        if foldedExpected == foldedActual {
            return .nearMatch(reason: "Майже! Зверни увагу на діакритичні знаки / наголоси", expected: expected)
        }

        if !language.articlePrefixes.isEmpty {
            let coreExpected = stripArticle(normalizedExpected, prefixes: language.articlePrefixes)
            let coreActual = stripArticle(normalizedActual, prefixes: language.articlePrefixes)
            if coreExpected != normalizedExpected {
                if coreExpected == coreActual {
                    return .nearMatch(reason: "Слово правильне, але не забудь артикль", expected: expected)
                }
                let locale = Locale(identifier: language.voiceLocale)
                let foldedCoreExpected = coreExpected.folding(options: .diacriticInsensitive, locale: locale)
                let foldedCoreActual = coreActual.folding(options: .diacriticInsensitive, locale: locale)
                if foldedCoreExpected == foldedCoreActual {
                    return .nearMatch(reason: "Слово вгадано, але перевір артикль та наголоси", expected: expected)
                }
            }
        }

        return .incorrect(expected: expected)
    }

    public static func characterDiff(expected: String, actual: String) -> [(Character, Bool)] {
        let normActualChars = Array(normalize(actual))
        let cleanExpected = expected
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [(Character, Bool)] = []

        for (index, ch) in cleanExpected.enumerated() {
            let normExpectedCh = normalize(String(ch))
            if index < normActualChars.count {
                let isMatch = String(normActualChars[index]) == normExpectedCh
                result.append((ch, isMatch))
            } else {
                result.append((ch, false))
            }
        }
        return result
    }

    public static func maskedHint(for term: String, revealedCount: Int) -> String {
        let trimmed = term
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var output = ""
        var letterIndex = 0
        for ch in trimmed {
            if ch.isWhitespace || ch == "'" || ch == "’" || ch == "-" {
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
