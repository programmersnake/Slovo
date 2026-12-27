import AppKit
import SlovoCore
import SwiftUI

struct GamesArcadeView: View {
    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService

    @State private var selectedGame: PracticeGame = .pairs
    @State private var languageFilter: LanguageFilter = .all
    @State private var selectedTag: String? = nil
    @State private var keyMonitor: Any?
    @State private var hostWindow: NSWindow?
    @State private var isViewActive: Bool = false

    // Pairs state
    @State private var pairsCards: [WordCard] = []
    @State private var pairsLeft: [WordCard] = []
    @State private var pairsRight: [WordCard] = []
    @State private var pairsSelectedLeft: UUID?
    @State private var pairsSelectedRight: UUID?
    @State private var pairsDoneIDs: Set<UUID> = []
    @State private var pairsTriedLeftIDs: Set<UUID> = []
    @State private var pairsFirstTryCount: Int = 0
    @State private var pairsErrorPair: (UUID, UUID)?

    // Choice 1-of-4 round state
    @State private var choiceDirection: FlashcardDirection = .direct
    @State private var choiceQueueIDs: [UUID] = []
    @State private var choiceTotal: Int = 0
    @State private var choiceFirstTryCount: Int = 0
    @State private var choiceAttemptedIDs: Set<UUID> = []
    @State private var choiceMissedCards: [WordCard] = []
    @State private var choiceQuestion: QuizQuestion?
    @State private var choicePickedIndex: Int?
    @State private var choiceRoundFinished: Bool = false

    // Spelling (merged with audio dictation) round state
    @State private var spellingByAudio: Bool = false
    @State private var spellingPeekTranslation: Bool = false
    @State private var spellingQueueIDs: [UUID] = []
    @State private var spellingTotal: Int = 0
    @State private var spellingFirstTryCount: Int = 0
    @State private var spellingAttemptedIDs: Set<UUID> = []
    @State private var spellingMissedCards: [WordCard] = []
    @State private var spellingTyped: String = ""
    @State private var spellingResult: SpellingResult?
    @State private var spellingRevealedLetters: Int = 0
    @State private var spellingRoundFinished: Bool = false

    @FocusState private var spellingFocused: Bool

    private var filteredPool: [WordCard] {
        store.cards.filter { languageFilter.matches($0.language) && $0.matchesTagFilter(selectedTag) }
    }

    var body: some View {
        VStack(spacing: 16) {
            headerBar

            gameSelectorStrip

            Divider()

            if filteredPool.isEmpty {
                emptyPoolView
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        switch selectedGame {
                        case .pairs:
                            pairsView
                        case .choice:
                            choiceView
                        case .spelling:
                            spellingView
                        }
                    }
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(HostingWindowFinder { hostWindow = $0 })
        .onAppear {
            isViewActive = true
            installKeyMonitor()
            prepareSelectedGame()
        }
        .onDisappear {
            isViewActive = false
            removeKeyMonitor()
        }
        .onChange(of: selectedGame) { _, _ in
            prepareSelectedGame()
        }
        .onChange(of: languageFilter) { _, _ in
            prepareSelectedGame()
        }
        .onChange(of: selectedTag) { _, _ in
            prepareSelectedGame()
        }
    }

    // MARK: - Header & Mode Selector

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ігри та практика")
                    .font(.title2.bold())
                Text("Раунди на твоїх словах — без впливу на інтервали повторень")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            PillSegmentedControl(
                options: LanguageFilter.allCases,
                selection: $languageFilter,
                label: { $0.title }
            )

            TagFilterMenu(
                tagCounts: store.tagCounts(filter: languageFilter),
                untaggedCount: store.untaggedCount(filter: languageFilter),
                selectedTag: $selectedTag
            )
        }
    }

    private var gameSelectorStrip: some View {
        HStack(spacing: 10) {
            ForEach(PracticeGame.allCases) { game in
                let isSelected = (selectedGame == game)
                Button {
                    selectedGame = game
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: game.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                            Text(game.title)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        Text(game.subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 11)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11)
                            .strokeBorder(isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.07), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyPoolView: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "gamecontroller")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Немає слів для цієї мови")
                .font(.headline)
            if store.cards.isEmpty {
                Button("Додати 5 демо-слів для старту") {
                    store.addSampleCards()
                    prepareSelectedGame()
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 1. Pairs

    private var pairsView: some View {
        VStack(spacing: 14) {
            if pairsCards.count < 2 {
                messageCard(
                    icon: "square.grid.2x2",
                    title: "Потрібно щонайменше 2 слова",
                    subtitle: "Додай ще \(max(0, 2 - filteredPool.count)) слово, щоб збирати пари."
                )
            } else if pairsDoneIDs.count == pairsCards.count {
                roundSummaryCard(
                    total: pairsCards.count,
                    firstTry: pairsFirstTryCount,
                    missed: [],
                    restartAction: startPairsRound,
                    retryMissedAction: nil
                )
            } else {
                HStack {
                    roundProgressPill("Зібрано: \(pairsDoneIDs.count) / \(pairsCards.count)")
                    Text("З першої спроби: \(pairsFirstTryCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("↻ Новий набір") {
                        startPairsRound()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }

                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 8) {
                        ForEach(pairsLeft) { card in
                            let isDone = pairsDoneIDs.contains(card.id)
                            let isSelected = (pairsSelectedLeft == card.id)
                            let isErr = (pairsErrorPair?.0 == card.id)
                            Button {
                                tapPairsLeft(card.id)
                            } label: {
                                Text("\(card.language.flag) \(card.term)")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .padding(.horizontal, 10)
                                    .background(tileColor(isDone: isDone, isSelected: isSelected, isError: isErr), in: RoundedRectangle(cornerRadius: 11))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11)
                                            .strokeBorder(tileBorder(isDone: isDone, isSelected: isSelected, isError: isErr), lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isDone)
                            .opacity(isDone ? 0.35 : 1.0)
                        }
                    }

                    VStack(spacing: 8) {
                        ForEach(pairsRight) { card in
                            let isDone = pairsDoneIDs.contains(card.id)
                            let isSelected = (pairsSelectedRight == card.id)
                            let isErr = (pairsErrorPair?.1 == card.id)
                            Button {
                                tapPairsRight(card.id)
                            } label: {
                                Text(card.translationUA)
                                    .font(.system(size: 14, weight: .medium))
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .padding(.horizontal, 10)
                                    .background(tileColor(isDone: isDone, isSelected: isSelected, isError: isErr), in: RoundedRectangle(cornerRadius: 11))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11)
                                            .strokeBorder(tileBorder(isDone: isDone, isSelected: isSelected, isError: isErr), lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(isDone)
                            .opacity(isDone ? 0.35 : 1.0)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2. Choice 1 of 4

    private var choiceView: some View {
        VStack(spacing: 14) {
            if filteredPool.count < 4 {
                messageCard(
                    icon: "checklist",
                    title: "Потрібно щонайменше 4 слова",
                    subtitle: "У режимі «Вибір 1 з 4» використовуються лише твої власні слова без штучних підстановок (зараз: \(filteredPool.count))."
                )
            } else {
                HStack {
                    PillSegmentedControl(
                        options: FlashcardDirection.allCases,
                        selection: $choiceDirection,
                        label: { $0.title }
                    )
                    .onChange(of: choiceDirection) { _, _ in
                        startChoiceRound(with: nil)
                    }

                    Spacer()

                    if !choiceRoundFinished {
                        roundProgressPill("Пройдено: \(choiceTotal - choiceQueueIDs.count) / \(choiceTotal)")
                        Text("З 1-ї спроби: \(choiceFirstTryCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if choiceRoundFinished {
                    roundSummaryCard(
                        total: choiceTotal,
                        firstTry: choiceFirstTryCount,
                        missed: choiceMissedCards,
                        restartAction: { startChoiceRound(with: nil) },
                        retryMissedAction: choiceMissedCards.isEmpty ? nil : { startChoiceRound(with: choiceMissedCards) }
                    )
                } else if let q = choiceQuestion {
                    VStack(spacing: 14) {
                        VStack(spacing: 6) {
                            Text(q.promptLanguageLabel)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(q.prompt)
                                .font(.system(size: q.isReverse ? 26 : 30, weight: .bold))
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))

                        optionsGrid(question: q, pickedIndex: choicePickedIndex) { idx in
                            pickChoiceOption(idx)
                        }

                        if let picked = choicePickedIndex, picked != q.correctIndex {
                            Button("Далі (Space / Enter) →") {
                                advanceChoice(wasCorrect: false)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    messageCard(
                        icon: "checklist",
                        title: "Замало різних варіантів",
                        subtitle: "Додай кілька слів із різними перекладами для гри «Вибір 1 з 4»."
                    )
                }
            }
        }
    }

    // MARK: - 3. Spelling (merged with Audio dictation)

    private var spellingView: some View {
        let subModeBinding = Binding<Bool>(
            get: { spellingByAudio },
            set: { newValue in
                spellingByAudio = newValue
                spellingPeekTranslation = false
                if newValue, let card = currentSpellingCard {
                    speech.speak(card.term, language: card.language)
                }
            }
        )

        return VStack(spacing: 14) {
            HStack {
                HStack(spacing: 2) {
                    subModeButton(title: "За перекладом", isSelected: !subModeBinding.wrappedValue) {
                        subModeBinding.wrappedValue = false
                    }
                    subModeButton(title: "На слух 🔊", isSelected: subModeBinding.wrappedValue) {
                        subModeBinding.wrappedValue = true
                    }
                }
                .padding(3)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))

                Spacer()

                if !spellingRoundFinished {
                    roundProgressPill("Пройдено: \(spellingTotal - spellingQueueIDs.count) / \(spellingTotal)")
                    Text("З 1-ї спроби: \(spellingFirstTryCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if spellingRoundFinished {
                roundSummaryCard(
                    total: spellingTotal,
                    firstTry: spellingFirstTryCount,
                    missed: spellingMissedCards,
                    restartAction: { startSpellingRound(with: nil) },
                    retryMissedAction: spellingMissedCards.isEmpty ? nil : { startSpellingRound(with: spellingMissedCards) }
                )
            } else if let card = currentSpellingCard {
                VStack(spacing: 12) {
                    VStack(spacing: 10) {
                        Text("\(card.language.flag) \(card.language.recallPrompt)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        if spellingByAudio && !spellingPeekTranslation && spellingResult == nil {
                            HStack(spacing: 10) {
                                Button {
                                    speech.speak(card.term, language: card.language, slow: false)
                                } label: {
                                    Label("Повторити (Space)", systemImage: "speaker.wave.2.fill")
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    speech.speak(card.term, language: card.language, slow: true)
                                } label: {
                                    Label("Повільно", systemImage: "tortoise.fill")
                                }
                                .buttonStyle(.bordered)
                            }

                            Button("Показати переклад") {
                                spellingPeekTranslation = true
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        } else {
                            Text(card.translationUA)
                                .font(.system(size: 24, weight: .bold))
                                .multilineTextAlignment(.center)

                            if card.language.supportsEnglishBridgeHint,
                               store.settings.showEnglishHintInTyping,
                               let enHint = card.englishHint,
                               !enHint.isEmpty {
                                Text("🇬🇧 \(enHint)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(Color.primary.opacity(0.05), in: Capsule())
                            }

                            if spellingByAudio {
                                HStack(spacing: 8) {
                                    Button {
                                        speech.speak(card.term, language: card.language, slow: false)
                                    } label: {
                                        Label("Озвучити", systemImage: "speaker.wave.2.fill")
                                    }
                                    .controlSize(.small)
                                    .buttonStyle(.bordered)
                                    Button {
                                        speech.speak(card.term, language: card.language, slow: true)
                                    } label: {
                                        Label("Повільно", systemImage: "tortoise.fill")
                                    }
                                    .controlSize(.small)
                                    .buttonStyle(.bordered)
                                }
                            }
                        }

                        if spellingRevealedLetters > 0 && spellingResult == nil {
                            Text(SpellingChecker.maskedHint(for: card.term, revealedCount: spellingRevealedLetters))
                                .font(.system(size: 15, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))

                    HStack(spacing: 8) {
                        TextField("\(card.language.recallPrompt)...", text: $spellingTyped)
                            .textFieldStyle(.plain)
                            .font(.system(size: 16, weight: .medium))
                            .focused($spellingFocused)
                            .disabled(spellingResult != nil)
                            .onSubmit {
                                if spellingResult == nil {
                                    checkSpelling(card: card)
                                } else {
                                    advanceSpelling()
                                }
                            }

                        if spellingResult == nil {
                            let totalLetters = SpellingChecker.maskableLetterCount(for: card.term)
                            Button {
                                let step = SpellingChecker.hintStep(for: totalLetters)
                                spellingRevealedLetters = min(totalLetters, spellingRevealedLetters + step)
                                spellingFocused = true
                            } label: {
                                Image(systemName: "lightbulb")
                                    .foregroundStyle(spellingRevealedLetters < totalLetters ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)
                            .disabled(spellingRevealedLetters >= totalLetters)
                            .help("Підказати наступні літери")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(spellingFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1), lineWidth: 1)
                    )

                    if !card.language.diacritics.isEmpty && spellingResult == nil {
                        DiacriticAccentBar(characters: card.language.diacritics) { ch in
                            spellingTyped.append(ch)
                            spellingFocused = true
                        }
                    }

                    if let result = spellingResult {
                        spellingFeedbackBanner(result: result, card: card)
                        HStack(spacing: 10) {
                            if case .incorrect = result {
                                Button("Спробувати ще") {
                                    retryCurrentSpellingCard()
                                }
                                .buttonStyle(.bordered)
                            }
                            Button("Далі (Enter) →") {
                                advanceSpelling()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    } else {
                        Button("Перевірити (Enter)") {
                            checkSpelling(card: card)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(spellingTyped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }

    // MARK: - Shared UI Helpers

    private func subModeButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func roundProgressPill(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(0.13), in: Capsule())
            .foregroundStyle(Color.accentColor)
    }

    private func messageCard(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
    }

    private func roundSummaryCard(
        total: Int,
        firstTry: Int,
        missed: [WordCard],
        restartAction: @escaping () -> Void,
        retryMissedAction: (() -> Void)?
    ) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 38))
                .foregroundStyle(.green)

            Text("Раунд завершено!")
                .font(.title2.bold())

            Text("Слів у раунді: \(total) · З першої спроби: \(firstTry) / \(total)")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if !missed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Варто звернути увагу:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(missed) { card in
                        HStack {
                            Text("\(card.language.flag) \(card.term)")
                                .font(.subheadline.weight(.semibold))
                            Text("— \(card.translationUA)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                speech.speak(card.term, language: card.language)
                            } label: {
                                Image(systemName: "speaker.wave.2")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(12)
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack(spacing: 10) {
                if let retryMissedAction {
                    Button("Повторити помилки (\(missed.count))") {
                        retryMissedAction()
                    }
                    .buttonStyle(.bordered)
                }
                Button("Новий раунд") {
                    restartAction()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16))
    }

    private func optionsGrid(question: QuizQuestion, pickedIndex: Int?, onPick: @escaping (Int) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { idx, text in
                let isPicked = (pickedIndex == idx)
                let isCorrect = (idx == question.correctIndex)
                let revealed = (pickedIndex != nil)

                let bg: Color = {
                    if !revealed { return Color.primary.opacity(0.05) }
                    if isCorrect { return .green.opacity(0.18) }
                    if isPicked { return .red.opacity(0.18) }
                    return Color.primary.opacity(0.03)
                }()

                let border: Color = {
                    if !revealed { return Color.primary.opacity(0.09) }
                    if isCorrect { return .green }
                    if isPicked { return .red }
                    return Color.primary.opacity(0.05)
                }()

                Button {
                    onPick(idx)
                } label: {
                    HStack(spacing: 8) {
                        Text("[\(idx + 1)]")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Text(text)
                            .font(.system(size: 15, weight: .semibold))
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                    .background(bg, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(border, lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
                .disabled(revealed)
            }
        }
    }

    @ViewBuilder
    private func spellingFeedbackBanner(result: SpellingResult, card: WordCard) -> some View {
        let (color, icon, headline): (Color, String, String) = {
            switch result {
            case .exact:
                return (.green, "checkmark.circle.fill", "Ідеально!")
            case .synonym(_, let expected):
                return (.green, "checkmark.circle.fill", "Зараховано синонім! На цій картці: \(expected)")
            case .nearMatch(let reason, _):
                return (.orange, "exclamationmark.circle.fill", reason)
            case .incorrect:
                return (.red, "xmark.circle.fill", "Правильна відповідь:")
            }
        }()

        let showDiff: Bool = {
            switch result {
            case .exact, .synonym: return false
            case .nearMatch, .incorrect: return true
            }
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(headline).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                Spacer()
                Button {
                    speech.speak(card.term, language: card.language)
                } label: {
                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(color)
                }
                .buttonStyle(.plain)
            }

            if showDiff {
                diffWordView(expected: card.term, actual: spellingTyped)
            }

            if let example = card.example, !example.isEmpty {
                Text("«\(example)»")
                    .font(.caption)
                    .italic()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
    }

    private func diffWordView(expected: String, actual: String) -> some View {
        let pairs = SpellingChecker.characterDiff(expected: expected, actual: actual)
        var attributed = AttributedString()
        for (ch, matched) in pairs {
            let display = (ch == " " && !matched) ? "␣" : String(ch)
            var part = AttributedString(display)
            part.font = .system(size: 17, weight: .bold)
            part.foregroundColor = matched ? .primary : .red
            if !matched { part.underlineStyle = .single }
            attributed.append(part)
        }
        return Text(attributed).textSelection(.enabled)
    }

    private func tileColor(isDone: Bool, isSelected: Bool, isError: Bool) -> Color {
        if isError { return .red.opacity(0.18) }
        if isDone { return .green.opacity(0.14) }
        if isSelected { return Color.accentColor.opacity(0.16) }
        return Color.primary.opacity(0.05)
    }

    private func tileBorder(isDone: Bool, isSelected: Bool, isError: Bool) -> Color {
        if isError { return .red }
        if isDone { return .green }
        if isSelected { return Color.accentColor }
        return Color.primary.opacity(0.09)
    }

    // MARK: - Logic

    private var currentSpellingCard: WordCard? {
        guard let id = spellingQueueIDs.first else { return nil }
        return store.cards.first { $0.id == id }
    }

    private func prepareSelectedGame() {
        switch selectedGame {
        case .pairs: startPairsRound()
        case .choice: startChoiceRound(with: nil)
        case .spelling: startSpellingRound(with: nil)
        }
    }

    // Pairs logic
    private func startPairsRound() {
        let picked = GameEngine.makeMatchCards(from: filteredPool, count: 5)
        pairsCards = picked
        let left = picked.shuffled()
        var right = picked.shuffled()
        if picked.count >= 2 && right.map(\.id) == left.map(\.id) {
            right.swapAt(0, 1)
        }
        pairsLeft = left
        pairsRight = right
        pairsSelectedLeft = nil
        pairsSelectedRight = nil
        pairsDoneIDs = []
        pairsTriedLeftIDs = []
        pairsFirstTryCount = 0
        pairsErrorPair = nil
    }

    private func tapPairsLeft(_ id: UUID) {
        pairsSelectedLeft = id
        evaluatePairsSelection()
    }

    private func tapPairsRight(_ id: UUID) {
        pairsSelectedRight = id
        evaluatePairsSelection()
    }

    private func evaluatePairsSelection() {
        guard let left = pairsSelectedLeft, let right = pairsSelectedRight else { return }
        if left == right {
            if !pairsTriedLeftIDs.contains(left) {
                pairsFirstTryCount += 1
            }
            pairsDoneIDs.insert(left)
            if let card = pairsCards.first(where: { $0.id == left }) {
                speech.speak(card.term, language: card.language)
            }
            pairsSelectedLeft = nil
            pairsSelectedRight = nil
        } else {
            pairsTriedLeftIDs.insert(left)
            pairsErrorPair = (left, right)
            pairsSelectedLeft = nil
            pairsSelectedRight = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                pairsErrorPair = nil
            }
        }
    }

    // Choice logic
    private func startChoiceRound(with customCards: [WordCard]?) {
        let source = (customCards ?? GameEngine.selectPracticeRound(from: filteredPool, count: 10))
        choiceQueueIDs = source.map(\.id)
        choiceTotal = choiceQueueIDs.count
        choiceFirstTryCount = 0
        choiceAttemptedIDs = []
        choiceMissedCards = []
        choicePickedIndex = nil
        choiceRoundFinished = false
        loadNextChoiceQuestion()
    }

    private func loadNextChoiceQuestion() {
        guard let id = choiceQueueIDs.first,
              let card = store.cards.first(where: { $0.id == id }) else {
            choiceQuestion = nil
            choiceRoundFinished = (choiceTotal > 0)
            return
        }
        choicePickedIndex = nil
        choiceQuestion = GameEngine.makeChoiceQuestion(for: card, pool: filteredPool, direction: choiceDirection)
    }

    private func pickChoiceOption(_ idx: Int) {
        guard choicePickedIndex == nil, let q = choiceQuestion else { return }
        choicePickedIndex = idx
        let isCorrect = (idx == q.correctIndex)
        if !choiceAttemptedIDs.contains(q.card.id) {
            choiceAttemptedIDs.insert(q.card.id)
            if isCorrect {
                choiceFirstTryCount += 1
            }
        }
        if !isCorrect && !choiceMissedCards.contains(where: { $0.id == q.card.id }) {
            choiceMissedCards.append(q.card)
        }
        speech.speak(q.card.term, language: q.card.language)

        if isCorrect {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                if selectedGame == .choice && choicePickedIndex == idx {
                    advanceChoice(wasCorrect: true)
                }
            }
        }
    }

    private func advanceChoice(wasCorrect: Bool) {
        guard !choiceQueueIDs.isEmpty else { return }
        let id = choiceQueueIDs.removeFirst()
        if !wasCorrect {
            choiceQueueIDs.append(id)
        }
        loadNextChoiceQuestion()
    }

    // Spelling logic
    private func startSpellingRound(with customCards: [WordCard]?) {
        let source = (customCards ?? GameEngine.selectPracticeRound(from: filteredPool, count: 8))
        spellingQueueIDs = source.map(\.id)
        spellingTotal = spellingQueueIDs.count
        spellingFirstTryCount = 0
        spellingAttemptedIDs = []
        spellingMissedCards = []
        spellingTyped = ""
        spellingResult = nil
        spellingRevealedLetters = 0
        spellingPeekTranslation = false
        spellingRoundFinished = source.isEmpty

        if spellingByAudio, let card = currentSpellingCard {
            speech.speak(card.term, language: card.language)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            spellingFocused = true
        }
    }

    private func checkSpelling(card: WordCard) {
        let trimmed = spellingTyped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let synonyms = spellingByAudio ? [] : store.acceptedSynonyms(for: card)
        let result = SpellingChecker.check(
            expected: card.term,
            actual: trimmed,
            language: card.language,
            acceptedSynonyms: synonyms
        )
        spellingResult = result

        let isPass = result.isPass
        let totalLetters = SpellingChecker.maskableLetterCount(for: card.term)
        let usedHeavyHint = totalLetters > 1 && spellingRevealedLetters * 2 >= totalLetters

        if !spellingAttemptedIDs.contains(card.id) {
            spellingAttemptedIDs.insert(card.id)
            if isPass && !usedHeavyHint {
                spellingFirstTryCount += 1
            } else if !spellingMissedCards.contains(where: { $0.id == card.id }) {
                spellingMissedCards.append(card)
            }
        }
        if !isPass && !spellingMissedCards.contains(where: { $0.id == card.id }) {
            spellingMissedCards.append(card)
        }

        speech.speak(card.term, language: card.language)
    }

    private func retryCurrentSpellingCard() {
        spellingTyped = ""
        spellingResult = nil
        spellingRevealedLetters = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            spellingFocused = true
        }
    }

    private func advanceSpelling() {
        guard !spellingQueueIDs.isEmpty else { return }
        let id = spellingQueueIDs.removeFirst()
        if case .incorrect = spellingResult {
            spellingQueueIDs.append(id)
        }
        spellingTyped = ""
        spellingResult = nil
        spellingRevealedLetters = 0
        spellingPeekTranslation = false

        if spellingQueueIDs.isEmpty {
            spellingRoundFinished = true
        } else {
            if spellingByAudio, let nextCard = currentSpellingCard {
                speech.speak(nextCard.term, language: nextCard.language)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                spellingFocused = true
            }
        }
    }

    // MARK: - Keyboard Shortcuts

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard isViewActive, let win = hostWindow, NSApp.keyWindow === win, win.attachedSheet == nil else {
                return event
            }
            if let responder = win.firstResponder, responder is NSTextView {
                return event
            }
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
                return event
            }

            if selectedGame == .choice, !choiceRoundFinished, let q = choiceQuestion {
                if choicePickedIndex == nil, let idx = choiceIndex(from: event) {
                    pickChoiceOption(idx)
                    return nil
                }
                if let picked = choicePickedIndex, picked != q.correctIndex,
                   (event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76) {
                    advanceChoice(wasCorrect: false)
                    return nil
                }
            }

            if selectedGame == .spelling, let card = currentSpellingCard {
                if event.keyCode == 49 && spellingByAudio && spellingResult == nil {
                    speech.speak(card.term, language: card.language)
                    return nil
                }
                if spellingResult != nil && (event.keyCode == 36 || event.keyCode == 76) {
                    advanceSpelling()
                    return nil
                }
            }

            return event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func choiceIndex(from event: NSEvent) -> Int? {
        switch event.keyCode {
        case 18, 83: return 0
        case 19, 84: return 1
        case 20, 85: return 2
        case 21, 86: return 3
        default: break
        }
        if let ch = event.charactersIgnoringModifiers, let num = Int(ch), (1...4).contains(num) {
            return num - 1
        }
        return nil
    }
}
