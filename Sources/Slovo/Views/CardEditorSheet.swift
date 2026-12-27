import SlovoCore
import SwiftUI

struct CardEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService
    let existingCard: WordCard?

    @State private var term: String = ""
    @State private var translationUA: String = ""
    @State private var englishHint: String = ""
    @State private var example: String = ""
    @State private var alternatives: [String] = []
    @State private var didRefreshAlternatives: Bool = false
    @State private var selectedTags: [String] = []
    @State private var customTagInput: String = ""
    @State private var language: StudyLanguage = .french
    @State private var isTranslating: Bool = false
    @State private var translateTask: Task<Void, Never>?
    @State private var translateError: String?

    private var duplicateCard: WordCard? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return store.findExisting(term: trimmed, language: language, excludingID: existingCard?.id)
    }

    private var canSave: Bool {
        !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !translationUA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        duplicateCard == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(existingCard == nil ? "Нове слово" : "Редагувати картку")
                    .font(.title3.bold())
                Spacer()
                PillSegmentedControl(
                    options: StudyLanguage.allCases,
                    selection: $language,
                    label: { "\($0.flag) \($0.title)" },
                    fontSize: 12,
                    horizontalPadding: 10,
                    verticalPadding: 5
                )
                .onChange(of: language) { _, _ in
                    translateTask?.cancel()
                    isTranslating = false
                    translateError = nil
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Слово або фраза")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("Слово...", text: $term)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: term) { _, _ in
                            translateTask?.cancel()
                            isTranslating = false
                            translateError = nil
                        }
                    Button {
                        speech.speak(term, language: language)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                    }
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        startTranslate()
                    } label: {
                        if isTranslating {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Перекласти")
                        }
                    }
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isTranslating)
                }
                if let translateError {
                    Text(translateError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if let existing = duplicateCard {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                        Text("Таке слово вже є у словнику (\(language.shortCode)): «\(existing.term)» — \(existing.translationUA)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Український переклад 🇺🇦")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Переклад...", text: $translationUA)
                    .textFieldStyle(.roundedBorder)
            }

            if language.supportsEnglishBridgeHint {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Англійська підказка 🇬🇧 (необов'язково)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("English hint...", text: $englishHint)
                        .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Приклад або нотатка (необов'язково)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Приклад у реченні...", text: $example)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Теги (необов'язково)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                TagPickerBar(
                    selectedTags: $selectedTags,
                    customInput: $customTagInput,
                    existingTags: store.allTagsByFrequency
                )
            }

            Spacer()

            HStack {
                if let existing = existingCard {
                    Button("Скинути прогрес") {
                        store.resetProgress(id: existing.id)
                        dismiss()
                    }
                    .foregroundStyle(.orange)
                }
                Spacer()
                Button("Скасувати") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(existingCard == nil ? "Додати" : "Зберегти") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 470, height: 465)
        .onAppear {
            if let card = existingCard {
                term = card.term
                translationUA = card.translationUA
                englishHint = card.englishHint ?? ""
                example = card.example ?? ""
                alternatives = card.alternatives
                didRefreshAlternatives = false
                selectedTags = card.tags
                language = card.language
            } else {
                language = store.settings.defaultLanguage
            }
        }
        .onDisappear {
            translateTask?.cancel()
            translateTask = nil
        }
    }

    private func startTranslate() {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        translateTask?.cancel()
        translateError = nil
        isTranslating = true
        let targetLang = language
        translateTask = Task { @MainActor in
            let res = await TranslationService.translate(text: clean, source: targetLang)
            guard !Task.isCancelled else { return }
            isTranslating = false
            guard term.trimmingCharacters(in: .whitespacesAndNewlines) == clean, language == targetLang else {
                return
            }
            if let res {
                translationUA = res.translationUA
                alternatives = res.alternativesUA
                didRefreshAlternatives = true
                if targetLang.supportsEnglishBridgeHint, let en = res.englishHint {
                    englishHint = en
                }
            } else {
                translateError = "Не вдалося перекласти"
            }
        }
    }

    private func save() {
        guard canSave, duplicateCard == nil else { return }
        let finalTags = TagPickerBar.mergedTags(selected: selectedTags, pendingInput: customTagInput)
        if var card = existingCard {
            let newTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
            let termChanged = SpellingChecker.normalize(card.term) != SpellingChecker.normalize(newTerm)
            card.term = newTerm
            card.translationUA = translationUA.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanHint = englishHint.trimmingCharacters(in: .whitespacesAndNewlines)
            card.englishHint = (language.supportsEnglishBridgeHint && !cleanHint.isEmpty) ? cleanHint : nil
            let cleanEx = example.trimmingCharacters(in: .whitespacesAndNewlines)
            card.example = cleanEx.isEmpty ? nil : cleanEx
            card.alternatives = (termChanged && !didRefreshAlternatives) ? [] : alternatives
            card.tags = finalTags
            card.language = language
            guard store.updateCard(card) else { return }
        } else {
            store.addCard(
                term: term,
                translationUA: translationUA,
                englishHint: language.supportsEnglishBridgeHint ? englishHint : nil,
                example: example,
                tags: finalTags,
                language: language
            )
        }
        dismiss()
    }
}
