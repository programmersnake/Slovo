import Foundation

public struct QuizQuestion: Equatable, Sendable {
    public let card: WordCard
    public let prompt: String
    public let promptLanguageLabel: String
    public let options: [String]
    public let correctIndex: Int
    public let isReverse: Bool

    public init(
        card: WordCard,
        prompt: String,
        promptLanguageLabel: String,
        options: [String],
        correctIndex: Int,
        isReverse: Bool
    ) {
        self.card = card
        self.prompt = prompt
        self.promptLanguageLabel = promptLanguageLabel
        self.options = options
        self.correctIndex = correctIndex
        self.isReverse = isReverse
    }
}

public enum GameEngine {
    /// Builds a 4-option question strictly from the user's real cards.
    /// Returns `nil` when there are fewer than 3 distinct distractor cards in `pool`.
    public static func makeChoiceQuestion(
        for card: WordCard,
        pool: [WordCard],
        direction: FlashcardDirection
    ) -> QuizQuestion? {
        let isReverse = (direction == .reverse)
        let prompt: String
        let promptLabel: String
        let correctAnswer: String
        let candidates: [String]

        let cardTermNorm = SpellingChecker.normalize(card.term)
        let cardUANorm = SpellingChecker.normalize(card.translationUA)
        let nonSynonymPool = pool.filter {
            $0.id != card.id &&
            SpellingChecker.normalize($0.term) != cardTermNorm &&
            SpellingChecker.normalize($0.translationUA) != cardUANorm
        }

        if isReverse {
            prompt = card.translationUA
            promptLabel = "🇺🇦 → \(card.language.flag) \(card.language.shortCode)"
            correctAnswer = card.term
            let sameLang = nonSynonymPool
                .filter { $0.language == card.language }
                .map(\.term)
            let otherLang = nonSynonymPool
                .filter { $0.language != card.language }
                .map(\.term)
            candidates = sameLang + otherLang
        } else {
            prompt = card.term
            promptLabel = "\(card.language.flag) \(card.language.shortCode) → 🇺🇦"
            correctAnswer = card.translationUA
            let sameLang = nonSynonymPool
                .filter { $0.language == card.language }
                .map(\.translationUA)
            let otherLang = nonSynonymPool
                .filter { $0.language != card.language }
                .map(\.translationUA)
            candidates = sameLang + otherLang
        }

        let correctNorm = SpellingChecker.normalize(correctAnswer)
        var seenNorms = Set<String>([correctNorm])
        var distractors: [String] = []

        // Prefer similar-length words from the same language first
        let sorted = candidates.sorted {
            abs($0.count - correctAnswer.count) < abs($1.count - correctAnswer.count)
        }
        let ordered = Array(sorted.prefix(8)).shuffled() + Array(sorted.dropFirst(8)).shuffled()

        for candidate in ordered {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = SpellingChecker.normalize(trimmed)
            guard !trimmed.isEmpty, !seenNorms.contains(norm) else { continue }
            seenNorms.insert(norm)
            distractors.append(trimmed)
            if distractors.count >= 3 {
                break
            }
        }

        guard distractors.count == 3 else {
            return nil
        }

        var options = distractors
        options.append(correctAnswer)
        options.shuffle()
        let correctIndex = options.firstIndex(of: correctAnswer) ?? 0

        return QuizQuestion(
            card: card,
            prompt: prompt,
            promptLanguageLabel: promptLabel,
            options: options,
            correctIndex: correctIndex,
            isReverse: isReverse
        )
    }

    /// Higher score means the card should appear earlier in practice games.
    public static func practicePriority(
        for card: WordCard,
        now: Date = Date(),
        jitter: Double = Double.random(in: 0...2.2)
    ) -> Double {
        let lapseBoost = Double(min(card.lapseCount, 8)) * 1.8
        let easePenaltyBoost = max(0.0, 2.5 - card.easeFactor) * 4.0
        let stageBoost: Double = (card.reviewCount == 0) ? 1.5 : (card.intervalDays < 7.0 ? 2.0 : 0.0)
        let dueBoost: Double = card.isDue(at: now) ? 1.5 : 0.0
        return lapseBoost + easePenaltyBoost + stageBoost + dueBoost + jitter
    }

    /// Picks up to `count` cards prioritizing weaker / due words, then shuffles round order.
    public static func selectPracticeRound(
        from pool: [WordCard],
        count: Int,
        now: Date = Date()
    ) -> [WordCard] {
        guard count > 0, !pool.isEmpty else { return [] }
        let prioritized = pool
            .map { (card: $0, score: practicePriority(for: $0, now: now)) }
            .sorted { $0.score > $1.score }
            .prefix(count)
            .map(\.card)
        return prioritized.shuffled()
    }

    public static func makeMatchCards(from pool: [WordCard], count: Int = 5) -> [WordCard] {
        var seenTerms = Set<String>()
        var seenUA = Set<String>()
        var unique: [WordCard] = []

        let ordered = pool
            .map { (card: $0, score: practicePriority(for: $0)) }
            .sorted { $0.score > $1.score }
            .map(\.card)

        for card in ordered {
            let normTerm = SpellingChecker.normalize(card.term)
            let normUA = SpellingChecker.normalize(card.translationUA)
            guard !normTerm.isEmpty, !normUA.isEmpty else { continue }
            guard !seenTerms.contains(normTerm), !seenUA.contains(normUA) else { continue }
            seenTerms.insert(normTerm)
            seenUA.insert(normUA)
            unique.append(card)
            if unique.count >= count {
                break
            }
        }
        return unique.shuffled()
    }
}
