import Foundation

public enum TSVCodec {
    public static func exportAnkiTSV(cards: [WordCard]) -> String {
        var lines: [String] = [
            "#separator:tab",
            "#html:false",
            "#tags column:5"
        ]

        for card in cards {
            let term = sanitizeField(card.term)
            var back = sanitizeField(card.translationUA)
            if card.language.supportsEnglishBridgeHint, let hint = card.englishHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                back += " [EN: \(sanitizeField(hint))]"
            }
            let example = sanitizeField(card.example ?? "")
            let lang = card.language.rawValue
            let userTags = card.tags.map { sanitizeField($0).replacingOccurrences(of: " ", with: "_") }.filter { !$0.isEmpty }
            let tags = (["slovo::\(lang)"] + userTags).joined(separator: " ")
            lines.append("\(term)\t\(back)\t\(example)\t\(lang)\t\(tags)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func importSeparatedText(_ content: String, defaultLanguage: StudyLanguage = .french) -> [WordCard] {
        var imported: [WordCard] = []
        let lines = content.components(separatedBy: .newlines)

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            let separator: Character = line.contains("\t") ? "\t" : ";"
            let columns = line.split(separator: separator, omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            guard columns.count >= 2 else { continue }
            let term = columns[0]
            let rawBack = columns[1]
            guard !term.isEmpty, !rawBack.isEmpty else { continue }

            let (translationUA, parsedHint) = extractEnglishHint(from: rawBack)
            let example: String? = (columns.count > 2 && !columns[2].isEmpty) ? columns[2] : nil

            let language: StudyLanguage
            if columns.count > 3, let explicit = StudyLanguage(rawValue: columns[3].lowercased()) {
                language = explicit
            } else {
                language = LanguageDetector.detect(term, fallback: defaultLanguage)
            }

            let tags: [String]
            if columns.count > 4 && !columns[4].isEmpty {
                let tokens = columns[4]
                    .split(whereSeparator: { $0.isWhitespace || $0 == "," })
                    .map(String.init)
                    .filter { !$0.lowercased().hasPrefix("slovo::") }
                    .map { $0.replacingOccurrences(of: "_", with: " ") }
                tags = WordCard.normalizeTags(tokens)
            } else {
                tags = []
            }

            let card = WordCard(
                term: term,
                translationUA: translationUA,
                englishHint: parsedHint,
                example: example,
                tags: tags,
                language: language
            )
            imported.append(card)
        }

        return imported
    }

    private static func sanitizeField(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractEnglishHint(from back: String) -> (translationUA: String, englishHint: String?) {
        let pattern = #"\s*\[EN:\s*([^\]]+)\]\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: back, range: NSRange(back.startIndex..., in: back)),
              let hintRange = Range(match.range(at: 1), in: back),
              let fullRange = Range(match.range(at: 0), in: back) else {
            return (back, nil)
        }

        let hint = String(back[hintRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        var ua = back
        ua.removeSubrange(fullRange)
        return (ua.trimmingCharacters(in: .whitespacesAndNewlines), hint.isEmpty ? nil : hint)
    }
}
