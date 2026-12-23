import AppKit
import SlovoCore
import SwiftUI

struct QuickAddView: View {
    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService
    @ObservedObject var coordinator: AppCoordinator
    let isFloatingPanel: Bool

    private enum FocusField: Hashable {
        case term
        case translationUA
        case englishHint
        case example
    }

    @State private var term: String = ""
    @State private var translationUA: String = ""
    @State private var englishHint: String = ""
    @State private var example: String = ""
    @State private var alternatives: [String] = []
    @State private var selectedLanguage: StudyLanguage = .french
    @State private var manualLanguageLocked: Bool = false
    @State private var userEditedUA: Bool = false
    @State private var userEditedEN: Bool = false
    @State private var isTranslating: Bool = false
    @State private var translationError: Bool = false
    @State private var lastTranslatedTerm: String? = nil
    @State private var showExampleField: Bool = false
    @State private var selectedTags: [String] = []
    @State private var customTagInput: String = ""
    @State private var showTagsField: Bool = false
    @State private var savedToast: String?
    @State private var duplicateToast: String?
    @State private var translateTask: Task<Void, Never>?

    @FocusState private var focusedField: FocusField?

    private var openTrigger: Int {
        isFloatingPanel ? coordinator.quickPanelOpenGeneration : coordinator.popoverOpenGeneration
    }

    private var duplicateCard: WordCard? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return store.findExisting(term: trimmed, language: selectedLanguage)
    }

    private var canSave: Bool {
        !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !translationUA.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        duplicateCard == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            termInputSection

            if !selectedLanguage.diacritics.isEmpty {
                diacriticAccentStrip
            }

            if let existing = duplicateCard {
                duplicateBanner(existing: existing)
            }

            translationSection

            if selectedLanguage.supportsEnglishBridgeHint {
                englishHintSection
            }

            exampleSection

            Spacer(minLength: 0)

            footerBar
        }
        .padding(isFloatingPanel ? 18 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            resetForFreshEntry()
        }
        .onChange(of: openTrigger) { _, _ in
            resetForFreshEntry()
        }
        .onChange(of: term) { _, newValue in
            handleTermChanged(newValue)
        }
    }

    // MARK: - Sections

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .foregroundStyle(.tint)
                .font(.system(size: 15, weight: .semibold))

            Text("Швидке додавання слова")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if let warn = duplicateToast {
                Text(warn)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.orange.opacity(0.15), in: Capsule())
                    .transition(.opacity)
            } else if let toast = savedToast {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.green.opacity(0.14), in: Capsule())
                    .transition(.opacity)
            }

            languagePicker
        }
    }

    private var languagePicker: some View {
        HStack(spacing: 2) {
            ForEach(StudyLanguage.allCases) { lang in
                Button {
                    manualLanguageLocked = true
                    if selectedLanguage != lang {
                        selectedLanguage = lang
                        if !lang.supportsEnglishBridgeHint && !userEditedEN {
                            englishHint = ""
                        }
                        if lastTranslatedTerm != nil && !userEditedUA {
                            translationUA = ""
                            alternatives = []
                            lastTranslatedTerm = nil
                        }
                    }
                } label: {
                    Text("\(lang.flag) \(lang.shortCode)")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            selectedLanguage == lang
                            ? Color.accentColor.opacity(0.20)
                            : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .foregroundStyle(selectedLanguage == lang ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var termInputSection: some View {
        HStack(spacing: 8) {
            TextField(
                selectedLanguage.termPlaceholder,
                text: $term
            )
            .textFieldStyle(.plain)
            .font(.system(size: 18, weight: .medium))
            .focused($focusedField, equals: .term)
            .onSubmit {
                if notifyDuplicateIfPresent() { return }
                let cleanTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanTerm.isEmpty else { return }
                if canSave {
                    saveWord(keepOpen: false)
                } else if !isTranslating {
                    userEditedUA = false
                    userEditedEN = false
                    triggerImmediateTranslation(force: true)
                }
            }

            if !term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    speech.speak(term, language: selectedLanguage)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Прослухати вимову")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(focusedField == .term ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var diacriticAccentStrip: some View {
        DiacriticAccentBar(characters: selectedLanguage.diacritics) { ch in
            term.append(ch)
            focusedField = .term
        }
    }

    private func duplicateBanner(existing: WordCard) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.caption)
            Text("Таке слово вже є у словнику (\(selectedLanguage.shortCode)): «\(existing.term)» — \(existing.translationUA)")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var translationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("🇺🇦")
                    .font(.system(size: 14))

                TextField("Український переклад...", text: Binding(
                    get: { translationUA },
                    set: { newValue in
                        translationUA = newValue
                        userEditedUA = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focusedField, equals: .translationUA)
                .onSubmit {
                    if notifyDuplicateIfPresent() { return }
                    if canSave {
                        saveWord(keepOpen: false)
                    }
                }

                if isTranslating {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        userEditedUA = false
                        userEditedEN = false
                        triggerImmediateTranslation(force: true)
                    } label: {
                        Text("Перекласти")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Перекласти слово (↩)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))

            if translationError && translationUA.isEmpty {
                Text("Не вдалося перекласти — введіть переклад вручну.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if !alternatives.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(alternatives, id: \.self) { alt in
                            Button {
                                applyAlternative(alt)
                            } label: {
                                Text(alt)
                                    .font(.caption)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.accentColor.opacity(0.11), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var englishHintSection: some View {
        HStack(spacing: 8) {
            Text("🇬🇧 EN:")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField("Англійська підказка (необов'язково)...", text: Binding(
                get: { englishHint },
                set: { newValue in
                    englishHint = newValue
                    userEditedEN = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .focused($focusedField, equals: .englishHint)
            .onSubmit {
                if notifyDuplicateIfPresent() { return }
                if canSave {
                    saveWord(keepOpen: false)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }

    private var exampleSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showExampleField || !example.isEmpty {
                TextField("Контекст або приклад речення (необов'язково)...", text: $example)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($focusedField, equals: .example)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    .onSubmit {
                        if notifyDuplicateIfPresent() { return }
                        if canSave {
                            saveWord(keepOpen: false)
                        }
                    }
            }

            HStack(spacing: 14) {
                if !showExampleField && example.isEmpty {
                    Button {
                        showExampleField = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                            focusedField = .example
                        }
                    } label: {
                        Label("Додати приклад / нотатку", systemImage: "text.quote")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showTagsField.toggle()
                } label: {
                    let previewTags = TagPickerBar.mergedTags(selected: selectedTags, pendingInput: customTagInput)
                    Label(
                        previewTags.isEmpty ? "Теги" : "Теги (\(previewTags.count))",
                        systemImage: previewTags.isEmpty ? "tag" : "tag.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(previewTags.isEmpty ? .secondary : Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            if showTagsField {
                TagPickerBar(
                    selectedTags: $selectedTags,
                    customInput: $customTagInput,
                    existingTags: store.allTagsByFrequency
                )
            }
        }
    }

    private var footerBar: some View {
        let enterAction = canSave ? "↩ Зберегти" : "↩ Перекласти"
        return HStack(spacing: 10) {
            Text(isFloatingPanel ? "\(enterAction) · ⌘↩ Ще одне · Esc Закрити" : "\(enterAction) · ⌘↩ Ще одне")
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Spacer()

            Button("Ще одне") {
                saveWord(keepOpen: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!canSave)
            .keyboardShortcut(.return, modifiers: .command)

            Button(isFloatingPanel ? "Зберегти" : "Додати") {
                saveWord(keepOpen: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!canSave)
        }
    }

    // MARK: - Logic

    private func resetForFreshEntry() {
        translateTask?.cancel()
        term = ""
        translationUA = ""
        englishHint = ""
        example = ""
        alternatives = []
        selectedLanguage = store.settings.defaultLanguage
        manualLanguageLocked = false
        userEditedUA = false
        userEditedEN = false
        isTranslating = false
        translationError = false
        lastTranslatedTerm = nil
        showExampleField = false
        selectedTags = []
        customTagInput = ""
        showTagsField = false
        savedToast = nil
        duplicateToast = nil

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            focusedField = .term
        }
    }

    private func handleTermChanged(_ newValue: String) {
        translateTask?.cancel()
        isTranslating = false
        translationError = false
        duplicateToast = nil

        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            alternatives = []
            translationUA = ""
            englishHint = ""
            userEditedUA = false
            userEditedEN = false
            manualLanguageLocked = false
            lastTranslatedTerm = nil
            return
        }

        if let last = lastTranslatedTerm, SpellingChecker.normalize(trimmed) != SpellingChecker.normalize(last) {
            if !userEditedUA {
                translationUA = ""
                alternatives = []
            }
            if !userEditedEN {
                englishHint = ""
            }
            lastTranslatedTerm = nil
        }

        if !manualLanguageLocked {
            let detected = LanguageDetector.detect(trimmed, fallback: store.settings.defaultLanguage)
            if detected != selectedLanguage {
                selectedLanguage = detected
                if !detected.supportsEnglishBridgeHint && !userEditedEN {
                    englishHint = ""
                }
            }
        }
    }

    private func triggerImmediateTranslation(force: Bool) {
        translateTask?.cancel()
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if force {
            translationError = false
        }
        let lang = selectedLanguage
        translateTask = Task {
            await runTranslation(text: trimmed, language: lang)
        }
    }

    @MainActor
    private func runTranslation(text: String, language: StudyLanguage) async {
        isTranslating = true
        defer { isTranslating = false }

        guard let result = await TranslationService.translate(text: text, source: language) else {
            if !Task.isCancelled {
                translationError = true
            }
            return
        }

        guard !Task.isCancelled else { return }
        guard text == term.trimmingCharacters(in: .whitespacesAndNewlines) else { return }

        if !userEditedUA {
            translationUA = result.translationUA
        }
        if language.supportsEnglishBridgeHint && !userEditedEN {
            englishHint = result.englishHint ?? ""
        } else if !language.supportsEnglishBridgeHint {
            englishHint = ""
        }
        alternatives = result.alternativesUA
        lastTranslatedTerm = text
        translationError = false
    }

    private func applyAlternative(_ alt: String) {
        let current = translationUA.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isEmpty {
            translationUA = alt
        } else if !current.localizedCaseInsensitiveContains(alt) {
            translationUA = "\(current), \(alt)"
        }
        userEditedUA = true
    }

    private func notifyDuplicateIfPresent() -> Bool {
        guard duplicateCard != nil else { return false }
        let message = "Слово вже є у словнику"
        withAnimation {
            duplicateToast = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation {
                if duplicateToast == message {
                    duplicateToast = nil
                }
            }
        }
        return true
    }

    private func saveWord(keepOpen: Bool) {
        if notifyDuplicateIfPresent() { return }
        guard canSave else { return }

        let finalTags = TagPickerBar.mergedTags(selected: selectedTags, pendingInput: customTagInput)
        store.addCard(
            term: term,
            translationUA: translationUA,
            englishHint: selectedLanguage.supportsEnglishBridgeHint ? englishHint : nil,
            example: example,
            alternatives: alternatives,
            tags: finalTags,
            language: selectedLanguage
        )

        if isFloatingPanel && !keepOpen {
            coordinator.closeQuickPanel()
        } else {
            showToastAndReset("Збережено ✓")
        }
    }

    private func showToastAndReset(_ message: String) {
        resetForFreshEntry()
        withAnimation {
            savedToast = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation {
                if savedToast == message {
                    savedToast = nil
                }
            }
        }
    }
}
