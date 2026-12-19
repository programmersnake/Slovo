import Foundation
import NaturalLanguage

public enum LanguageDetector {
    public static func detect(_ text: String, fallback: StudyLanguage = .french) -> StudyLanguage {
        let trimmed = text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }

        // 1. Unique language diacritics / characters are deterministic
        for lang in StudyLanguage.allCases where !lang.detectorUniqueCharacters.isEmpty {
            let charSet = CharacterSet(charactersIn: lang.detectorUniqueCharacters)
            if trimmed.rangeOfCharacter(from: charSet) != nil {
                return lang
            }
        }

        let lower = trimmed.lowercased()

        // 2. Language-specific articles / clitics / prefixes
        for lang in StudyLanguage.allCases where !lang.detectorUniqueCharacters.isEmpty {
            for prefix in lang.detectorPrefixes where lower.hasPrefix(prefix) {
                return lang
            }
        }

        // 3. Strong English-specific orthographic patterns
        let englishHintMarkers = StudyLanguage.english.detectorPrefixes.contains(where: { lower.hasPrefix($0) })
            || lower.contains("th")
            || lower.contains("sh")
            || lower.contains("wh")
            || lower.contains("ght")
            || lower.hasSuffix("ing")
            || lower.contains("oo")
            || lower.contains("ee")
            || lower.contains("w")
            || lower.contains("k")

        // 4. Apple NaturalLanguage recognizer constrained to active StudyLanguage cases
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = StudyLanguage.allCases.map { NLLanguage(rawValue: $0.rawValue) }
        recognizer.processString(trimmed)
        let hypotheses = recognizer.languageHypotheses(withMaximum: StudyLanguage.allCases.count)
        let frScore = hypotheses[NLLanguage(rawValue: StudyLanguage.french.rawValue)] ?? 0.0

        if englishHintMarkers && frScore < 0.78 {
            return .english
        }

        let ranked = StudyLanguage.allCases
            .map { (lang: $0, score: hypotheses[NLLanguage(rawValue: $0.rawValue)] ?? 0.0) }
            .sorted { $0.score > $1.score }

        if let best = ranked.first {
            let secondScore = ranked.dropFirst().first?.score ?? 0.0
            if best.lang == .english && best.score >= 0.62 && best.score > secondScore {
                return .english
            }
            if best.lang != .english && best.score >= 0.55 && best.score > secondScore {
                return best.lang
            }
        }

        return fallback
    }
}
