import Foundation

public struct TranslationResult: Equatable, Sendable {
    public let translationUA: String
    public let englishHint: String?
    public let alternativesUA: [String]

    public init(translationUA: String, englishHint: String?, alternativesUA: [String]) {
        self.translationUA = translationUA
        self.englishHint = englishHint
        self.alternativesUA = alternativesUA
    }
}

public enum TranslationService {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 5.0
        config.timeoutIntervalForResource = 7.0
        return URLSession(configuration: config)
    }()

    public static func translate(text: String, source: StudyLanguage) async -> TranslationResult? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 500 else { return nil }

        if source.supportsEnglishBridgeHint {
            async let uaOutcome = translatePair(text: cleaned, source: source.rawValue, target: "uk")
            async let enOutcome = translatePair(text: cleaned, source: source.rawValue, target: "en")

            let (ua, en) = await (uaOutcome, enOutcome)
            guard let uaPrimary = ua?.primary, !uaPrimary.isEmpty else {
                return nil
            }
            let enHint = (en?.primary.isEmpty == false) ? en?.primary : nil
            return TranslationResult(
                translationUA: uaPrimary,
                englishHint: enHint,
                alternativesUA: ua?.alternatives ?? []
            )
        } else {
            guard let ua = await translatePair(text: cleaned, source: source.rawValue, target: "uk"),
                  !ua.primary.isEmpty else {
                return nil
            }
            return TranslationResult(
                translationUA: ua.primary,
                englishHint: nil,
                alternativesUA: ua.alternatives
            )
        }
    }

    private static func isSafeForMyMemory(_ text: String) -> Bool {
        text.count <= 80 && !text.contains("\n") && !text.contains("\r") && !text.contains("://")
    }

    private static func translatePair(
        text: String,
        source: String,
        target: String
    ) async -> (primary: String, alternatives: [String])? {
        if let gtx = await fetchGoogleGTX(text: text, source: source, target: target) {
            return gtx
        }
        if isSafeForMyMemory(text),
           let fallback = await fetchMyMemoryFallback(text: text, source: source, target: target) {
            return (fallback, [])
        }
        return nil
    }

    private static func fetchGoogleGTX(
        text: String,
        source: String,
        target: String
    ) async -> (primary: String, alternatives: [String])? {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: source),
            URLQueryItem(name: "tl", value: target),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "dt", value: "bd"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = root.first as? [Any] else {
                return nil
            }

            var translatedChunks: [String] = []
            for item in sentences {
                if let pair = item as? [Any], let chunk = pair.first as? String {
                    translatedChunks.append(chunk)
                }
            }
            let primary = translatedChunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !primary.isEmpty else { return nil }

            var alternatives: [String] = []
            if root.count > 1, let dictBlocks = root[1] as? [Any] {
                for block in dictBlocks {
                    guard let entry = block as? [Any], entry.count > 1,
                          let terms = entry[1] as? [String] else { continue }
                    for term in terms {
                        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty,
                           clean.caseInsensitiveCompare(primary) != .orderedSame,
                           !alternatives.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
                            alternatives.append(clean)
                            if alternatives.count >= 5 { break }
                        }
                    }
                    if alternatives.count >= 5 { break }
                }
            }

            return (primary, alternatives)
        } catch {
            return nil
        }
    }

    public static func extractMyMemoryTranslation(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let status = json["responseStatus"] {
            if let code = status as? Int, code != 200 {
                return nil
            }
            if let codeStr = status as? String, codeStr.trimmingCharacters(in: .whitespacesAndNewlines) != "200" {
                return nil
            }
        }
        if let quotaFinished = json["quotaFinished"] as? Bool, quotaFinished {
            return nil
        }
        guard let responseData = json["responseData"] as? [String: Any],
              let translated = responseData["translatedText"] as? String else {
            return nil
        }
        let clean = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let upper = clean.uppercased()
        if upper.hasPrefix("MYMEMORY WARNING") ||
            upper.hasPrefix("INVALID LANGUAGE PAIR") ||
            upper.contains("PLEASE SELECT TWO DISTINCT LANGUAGES") {
            return nil
        }
        return clean
    }

    private static func fetchMyMemoryFallback(
        text: String,
        source: String,
        target: String
    ) async -> String? {
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")
        components?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(source)|\(target)")
        ]
        guard let url = components?.url else { return nil }

        do {
            let (data, response) = try await session.data(for: URLRequest(url: url))
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return extractMyMemoryTranslation(from: data)
        } catch {
            return nil
        }
    }
}
