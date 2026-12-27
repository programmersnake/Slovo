import AppKit
import SlovoCore
import SwiftUI

struct StudySessionView: View {
    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService
    @ObservedObject var coordinator: AppCoordinator
    let isCompact: Bool

    @State private var languageFilter: LanguageFilter = .all
    @State private var selectedTag: String? = nil
    @State private var isRevealed: Bool = false
    @State private var cramQueueIDs: [UUID] = []
    @State private var isCramMode: Bool = false
    @State private var keyMonitor: Any?
    @State private var hostWindow: NSWindow?

    private var isReverse: Bool {
        store.settings.flashcardDirection == .reverse
    }

    private var dueQueue: [WordCard] {
        if isCramMode {
            return cramQueueIDs.compactMap { id in store.cards.first { $0.id == id } }
        }
        return store.dueCards(filter: languageFilter, tag: selectedTag)
    }

    private var currentCard: WordCard? {
        dueQueue.first
    }

    var body: some View {
        VStack(spacing: isCompact ? 12 : 20) {
            topControls

            if let card = currentCard {
                cardWorkspace(for: card)
            } else {
                emptyOrCaughtUpView
            }
        }
        .padding(isCompact ? 14 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(HostingWindowFinder { hostWindow = $0 })
        .onAppear {
            installKeyboardMonitor()
        }
        .onDisappear {
            removeKeyboardMonitor()
        }
        .onChange(of: store.settings.flashcardDirection) { _, _ in
            isRevealed = false
        }
        .onChange(of: languageFilter) { _, _ in
            isCramMode = false
            cramQueueIDs = []
            isRevealed = false
        }
        .onChange(of: selectedTag) { _, _ in
            isCramMode = false
            cramQueueIDs = []
            isRevealed = false
        }
    }

    // MARK: - Single Clean Top Bar

    private var topControls: some View {
        HStack(spacing: 8) {
            PillSegmentedControl(
                options: FlashcardDirection.allCases,
                selection: $store.settings.flashcardDirection,
                label: { isCompact ? $0.shortTitle : $0.title },
                fontSize: isCompact ? 11 : 12,
                horizontalPadding: isCompact ? 8 : 11,
                verticalPadding: 5
            )

            Spacer(minLength: 4)

            PillSegmentedControl(
                options: LanguageFilter.allCases,
                selection: $languageFilter,
                label: { $0.title },
                fontSize: isCompact ? 11 : 12,
                horizontalPadding: isCompact ? 7 : 9,
                verticalPadding: 5
            )

            TagFilterMenu(
                tagCounts: store.tagCounts(filter: languageFilter),
                untaggedCount: store.untaggedCount(filter: languageFilter),
                selectedTag: $selectedTag
            )

            Button {
                store.settings.autoSpeakOnReveal.toggle()
            } label: {
                Image(systemName: store.settings.autoSpeakOnReveal ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(store.settings.autoSpeakOnReveal ? Color.accentColor : .secondary)
                    .padding(7)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(store.settings.autoSpeakOnReveal ? "Автоозвучка увімкнена" : "Автоозвучка вимкнена")
        }
    }

    // MARK: - Card Workspace

    private func cardWorkspace(for card: WordCard) -> some View {
        VStack(spacing: isCompact ? 12 : 16) {
            HStack(spacing: 8) {
                Text("\(card.language.flag) \(card.language.title)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)

                Text(card.maturityStage.rawValue)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .foregroundStyle(.secondary)

                if card.isLeech {
                    Text("Складне · \(card.lapseCount)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                        .foregroundStyle(.orange)
                        .help("5+ помилок — додай приклад або асоціацію")
                }

                if isCramMode {
                    Text("Позачергове повторення")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }

                Spacer()

                Text("Залишилось: \(dueQueue.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                if isReverse {
                    Text("🇺🇦 \(card.language.recallPrompt)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Text(card.translationUA)
                        .font(.system(size: isCompact ? 22 : 28, weight: .bold))
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)

                    if isRevealed {
                        Divider()
                            .padding(.horizontal, 24)

                        HStack(spacing: 10) {
                            Text(card.term)
                                .font(.system(size: isCompact ? 24 : 32, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                                .multilineTextAlignment(.center)
                                .textSelection(.enabled)
                            if let gender = card.frenchGender {
                                Text(gender.shortBadge)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background((gender == .masculine ? Color.blue : Color.pink).opacity(0.16), in: Capsule())
                                    .foregroundStyle(gender == .masculine ? Color.blue : Color.pink)
                            }
                            speakButton(for: card)
                        }

                        cardExtraDetails(for: card)
                    }
                } else {
                    HStack(spacing: 10) {
                        Text(card.term)
                            .font(.system(size: isCompact ? 26 : 34, weight: .bold))
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                        if let gender = card.frenchGender {
                            Text(gender.shortBadge)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((gender == .masculine ? Color.blue : Color.pink).opacity(0.16), in: Capsule())
                                .foregroundStyle(gender == .masculine ? Color.blue : Color.pink)
                        }
                        speakButton(for: card)
                    }

                    if isRevealed {
                        Divider()
                            .padding(.horizontal, 24)

                        Text(card.translationUA)
                            .font(.system(size: isCompact ? 19 : 23, weight: .semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)

                        cardExtraDetails(for: card)
                    }
                }
            }
            .padding(isCompact ? 18 : 30)
            .frame(maxWidth: .infinity, minHeight: isCompact ? 190 : 250)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if !isRevealed {
                    revealFlashcard(card: card)
                }
            }

            if isRevealed {
                gradeButtonsRow(card: card)
            } else {
                Button {
                    revealFlashcard(card: card)
                } label: {
                    HStack {
                        Text("Показати відповідь")
                        Text("Space")
                            .font(.caption2.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: isCompact ? .infinity : 640)
    }

    @ViewBuilder
    private func cardExtraDetails(for card: WordCard) -> some View {
        if card.language.supportsEnglishBridgeHint, let enHint = card.englishHint, !enHint.isEmpty {
            Text("🇬🇧 \(enHint)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
        }

        if let example = card.example, !example.isEmpty {
            Text("«\(example)»")
                .font(.system(size: 13))
                .italic()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 2)
        }

        if !card.tags.isEmpty {
            HStack(spacing: 5) {
                ForEach(card.tags, id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
        }
    }

    private func speakButton(for card: WordCard) -> some View {
        Button {
            speech.speak(card.term, language: card.language)
        } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color.accentColor)
                .padding(8)
                .background(Color.accentColor.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .help("Озвучити (R)")
    }

    private func gradeButtonsRow(card: WordCard) -> some View {
        HStack(spacing: 8) {
            ForEach(ReviewGrade.allCases) { grade in
                let interval = SpacedRepetition.previewIntervalText(card: card, grade: grade)
                Button {
                    submitGrade(card: card, grade: grade)
                } label: {
                    VStack(spacing: 2) {
                        Text(interval)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text("\(grade.title) [\(grade.keyHint)]")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(gradeColor(grade).opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                    .foregroundStyle(gradeColor(grade))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(gradeColor(grade).opacity(0.3), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func gradeColor(_ grade: ReviewGrade) -> Color {
        switch grade {
        case .again: return .red
        case .hard: return .orange
        case .good: return .blue
        case .easy: return .green
        }
    }

    // MARK: - Empty / Caught Up

    private var emptyOrCaughtUpView: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 12)

            if store.cards.isEmpty {
                Image(systemName: "character.book.closed.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)

                Text("Словник поки порожній")
                    .font(.title3.weight(.semibold))

                Text("Натисни \(store.settings.hotKeyPreset.shortLabel) будь-де на Макбуці, щоб миттєво додати перше слово з перекладом.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)

                Button("Спробувати на 5 демо-словах") {
                    store.addSampleCards()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.green)

                Text("На сьогодні усе повторено!")
                    .font(.title3.weight(.semibold))

                HStack(spacing: 16) {
                    Label("Сьогодні: \(store.todayReviewedCount())", systemImage: "checkmark.circle")
                    Label("Серія: \(store.currentStreakDays()) дн", systemImage: "flame.fill")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                let queuedNew = store.queuedNewCardsCount(filter: languageFilter, tag: selectedTag)
                if queuedNew > 0 {
                    VStack(spacing: 8) {
                        Text("Ліміт нових слів на сьогодні виконано (\(store.settings.dailyNewCardsLimit)/день). У черзі ще \(queuedNew) нових.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("+10 нових на сьогодні") {
                            store.addExtraNewCardsForToday(10)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }

                HStack(spacing: 10) {
                    Button("Повторити ще 10 слів поза чергою") {
                        let cram = store.cramCards(filter: languageFilter, tag: selectedTag, limit: 10)
                        cramQueueIDs = cram.map(\.id)
                        isCramMode = !cramQueueIDs.isEmpty
                        isRevealed = false
                    }
                    .buttonStyle(.bordered)

                    if !isCompact {
                        Button("Попрактикуватися в іграх") {
                            coordinator.selectedMainTab = .games
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Spacer(minLength: 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions & Keyboard

    private func revealFlashcard(card: WordCard) {
        withAnimation(.easeInOut(duration: 0.15)) {
            isRevealed = true
        }
        if store.settings.autoSpeakOnReveal {
            speech.speak(card.term, language: card.language)
        }
    }

    private func submitGrade(card: WordCard, grade: ReviewGrade) {
        if isCramMode {
            cramQueueIDs.removeAll { $0 == card.id }
            if grade == .again {
                cramQueueIDs.append(card.id)
            }
            if cramQueueIDs.isEmpty {
                isCramMode = false
            }
        } else {
            store.gradeCard(id: card.id, grade: grade, mode: .flashcard)
        }
        isRevealed = false
    }

    private func installKeyboardMonitor() {
        removeKeyboardMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let win = hostWindow, NSApp.keyWindow === win, win.attachedSheet == nil else {
                return event
            }
            if let responder = win.firstResponder, responder is NSTextView {
                return event
            }
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
                return event
            }
            guard let card = currentCard else { return event }

            if event.keyCode == 49 && !isRevealed { // Space
                revealFlashcard(card: card)
                return nil
            }
            if isRevealed {
                if let grade = gradeFromKeyEvent(event) {
                    submitGrade(card: card, grade: grade)
                    return nil
                }
                if event.keyCode == 15 || event.charactersIgnoringModifiers?.lowercased() == "r" {
                    speech.speak(card.term, language: card.language)
                    return nil
                }
            }

            return event
        }
    }

    private func removeKeyboardMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func gradeFromKeyEvent(_ event: NSEvent) -> ReviewGrade? {
        switch event.keyCode {
        case 18, 83: return .again
        case 19, 84: return .hard
        case 20, 85: return .good
        case 21, 86: return .easy
        default: break
        }
        switch event.charactersIgnoringModifiers {
        case "1": return .again
        case "2": return .hard
        case "3": return .good
        case "4": return .easy
        default: return nil
        }
    }
}
