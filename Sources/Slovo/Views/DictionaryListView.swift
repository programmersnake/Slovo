import AppKit
import SlovoCore
import SwiftUI
import UniformTypeIdentifiers

struct DictionaryListView: View {
    @ObservedObject var store: WordStore
    @ObservedObject var speech: SpeechService

    @State private var searchQuery: String = ""
    @State private var languageFilter: LanguageFilter = .all
    @State private var stageFilter: MaturityStage? = nil
    @State private var selectedTag: String? = nil
    @State private var onlyLeeches: Bool = false
    @State private var sortOrder: DictionarySortOrder = .newest
    @State private var editingCard: WordCard? = nil
    @State private var isCreatingNew: Bool = false
    @State private var isManagingTags: Bool = false
    @State private var statusMessage: String? = nil

    private var filteredCards: [WordCard] {
        let query = searchQuery
            .precomposedStringWithCanonicalMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let cleanTagQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
        let filtered = store.cards.filter { card in
            if !languageFilter.matches(card.language) { return false }
            if !card.matchesTagFilter(selectedTag) { return false }
            if onlyLeeches && !card.isLeech { return false }
            if let stageFilter, card.maturityStage != stageFilter { return false }
            if query.isEmpty { return true }

            if card.term.precomposedStringWithCanonicalMapping.lowercased().contains(query) { return true }
            if card.translationUA.precomposedStringWithCanonicalMapping.lowercased().contains(query) { return true }
            if let en = card.englishHint, en.precomposedStringWithCanonicalMapping.lowercased().contains(query) { return true }
            if let ex = card.example, ex.precomposedStringWithCanonicalMapping.lowercased().contains(query) { return true }
            if !cleanTagQuery.isEmpty && card.tags.contains(where: { $0.lowercased().contains(cleanTagQuery) }) { return true }
            return false
        }
        return DictionarySortOrder.sort(filtered, by: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            summaryStrip

            Divider()

            toolbarBar

            Divider()

            if filteredCards.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(filteredCards) { card in
                        cardRow(card)
                    }
                }
                .listStyle(.inset)
            }
        }
        .sheet(item: $editingCard) { card in
            CardEditorSheet(store: store, speech: speech, existingCard: card)
        }
        .sheet(isPresented: $isCreatingNew) {
            CardEditorSheet(store: store, speech: speech, existingCard: nil)
        }
        .sheet(isPresented: $isManagingTags) {
            TagManagerSheet(
                store: store,
                filteredCardIDs: Set(filteredCards.map(\.id)),
                filteredCount: filteredCards.count,
                selectedTag: $selectedTag
            )
        }
    }

    private var summaryStrip: some View {
        let countsText = StudyLanguage.allCases.map { lang in
            "\(lang.flag) \(store.cards.filter { $0.language == lang }.count)"
        }.joined(separator: " · ")
        return HStack(spacing: 14) {
            summaryBadge(label: "Усього", value: "\(store.cards.count)", tint: .blue)
            summaryBadge(label: "На сьогодні", value: "\(store.dueCount())", tint: .orange)
            summaryBadge(label: "Сьогодні", value: "\(store.todayReviewedCount())", tint: .green)
            summaryBadge(label: "Серія", value: "\(store.currentStreakDays()) дн", tint: .red)
            Spacer()
            Text(countsText)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.025))
    }

    private func summaryBadge(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Text(value)
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var toolbarBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Пошук слова, перекладу або прикладу...", text: $searchQuery)
                        .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                PillSegmentedControl(
                    options: LanguageFilter.allCases,
                    selection: $languageFilter,
                    label: { $0.title }
                )

                Menu {
                    Button("Усі рівні") {
                        stageFilter = nil
                        onlyLeeches = false
                    }
                    Divider()
                    ForEach(MaturityStage.allCases) { stage in
                        Button(stage.rawValue) {
                            stageFilter = stage
                            onlyLeeches = false
                        }
                    }
                    Divider()
                    Button("Складні (5+ помилок)") {
                        stageFilter = nil
                        onlyLeeches.toggle()
                    }
                } label: {
                    Label(
                        onlyLeeches ? "Складні" : (stageFilter?.rawValue ?? "Рівень"),
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                TagFilterMenu(
                    tagCounts: store.tagCounts(filter: languageFilter),
                    untaggedCount: store.untaggedCount(filter: languageFilter),
                    selectedTag: $selectedTag,
                    onManageTags: { isManagingTags = true }
                )

                Menu {
                    ForEach(DictionarySortOrder.allCases) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            HStack {
                                Text(order.rawValue)
                                if sortOrder == order {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label(sortOrder.rawValue, systemImage: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    isCreatingNew = true
                } label: {
                    Label("Додати", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }

            HStack(spacing: 12) {
                Text("Показано: \(filteredCards.count) з \(store.cards.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let msg = statusMessage {
                    Text(msg)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }

                Spacer()

                Menu {
                    Button {
                        importFromJSON()
                    } label: {
                        Label("JSON (Slovo / Android, з прогресом)", systemImage: "curlybraces")
                    }
                    Button {
                        importFromFile()
                    } label: {
                        Label("TSV / CSV (Anki)", systemImage: "tablecells")
                    }
                } label: {
                    Label("Імпорт", systemImage: "square.and.arrow.down")
                        .font(.caption)
                }
                .controlSize(.small)

                Menu {
                    Button {
                        exportToJSON()
                    } label: {
                        Label("JSON (Slovo / Android, з прогресом)", systemImage: "curlybraces")
                    }
                    Button {
                        exportToAnkiTSV()
                    } label: {
                        Label("TSV (для Anki)", systemImage: "tablecells")
                    }
                } label: {
                    Label("Експорт", systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
                .controlSize(.small)
                .disabled(store.cards.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func cardRow(_ card: WordCard) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(card.language.flag)
                .font(.title3)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(card.term)
                        .font(.system(size: 15, weight: .semibold))
                        .textSelection(.enabled)

                    if let gender = card.frenchGender {
                        Text(gender.shortBadge)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((gender == .masculine ? Color.blue : Color.pink).opacity(0.14), in: Capsule())
                            .foregroundStyle(gender == .masculine ? Color.blue : Color.pink)
                            .help(gender == .masculine ? "Чоловічий рід (le / un)" : "Жіночий рід (la / une)")
                    }

                    if card.isDue() {
                        Text("До повторення")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }

                    if card.isLeech {
                        Text("Складне · \(card.lapseCount)")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(Color.orange)
                            .help("5+ помилок — додай приклад або асоціацію")
                    }
                }

                HStack(spacing: 6) {
                    Text(card.translationUA)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    if card.language.supportsEnglishBridgeHint, let hint = card.englishHint, !hint.isEmpty {
                        Text("· 🇬🇧 \(hint)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if !card.tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(card.tags, id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let ex = card.example, !ex.isEmpty {
                    Text("«\(ex)»")
                        .font(.caption2)
                        .italic()
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(card.maturityStage.rawValue)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(stageColor(card.maturityStage).opacity(0.14), in: Capsule())
                    .foregroundStyle(stageColor(card.maturityStage))

                if card.reviewCount > 0 {
                    Text("Повторів: \(card.reviewCount)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 6) {
                Button {
                    speech.speak(card.term, language: card.language)
                } label: {
                    Image(systemName: "speaker.wave.2")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("Озвучити")

                Button {
                    editingCard = card
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("Редагувати")

                Button(role: .destructive) {
                    store.deleteCard(id: card.id)
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 24, height: 24)
                        .foregroundStyle(.red.opacity(0.8))
                }
                .buttonStyle(.borderless)
                .help("Видалити")
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Озвучити") { speech.speak(card.term, language: card.language) }
            Button("Редагувати") { editingCard = card }
            Button("Скинути прогрес") { store.resetProgress(id: card.id) }
            Divider()
            Button("Видалити", role: .destructive) { store.deleteCard(id: card.id) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "books.vertical")
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text(store.cards.isEmpty ? "У словнику ще немає слів" : "За цим фільтром слів не знайдено")
                .font(.headline)
            if store.cards.isEmpty {
                Button("Додати 5 демо-слів") {
                    store.addSampleCards()
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stageColor(_ stage: MaturityStage) -> Color {
        switch stage {
        case .new: return .gray
        case .learning: return .orange
        case .familiar: return .blue
        case .mastered: return .green
        }
    }

    private func exportToJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.json]
        panel.nameFieldStringValue = "words.json"
        panel.title = "Експорт словника Slovo (JSON з прогресом)"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try store.exportPortableJSON()
            try data.write(to: url, options: .atomic)
            showStatus("Експортовано \(store.cards.count) слів у JSON ✓")
        } catch {
            showStatus("Помилка запису JSON")
        }
    }

    private func importFromJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.json]
        panel.allowsMultipleSelection = false
        panel.title = "Імпорт словника Slovo (words.json)"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url) else {
            showStatus("Не вдалося прочитати файл")
            return
        }
        do {
            let changed = try store.importPortableJSON(data)
            showStatus("Імпортовано / оновлено \(changed) слів ✓")
        } catch {
            showStatus("Некоректний формат JSON")
        }
    }

    private func exportToAnkiTSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.tabSeparatedText, UTType.plainText]
        panel.nameFieldStringValue = "slovo-anki-export.tsv"
        panel.title = "Експорт словника для Anki"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let tsv = TSVCodec.exportAnkiTSV(cards: store.cards)
        do {
            try tsv.write(to: url, atomically: true, encoding: .utf8)
            showStatus("Експортовано \(store.cards.count) слів ✓")
        } catch {
            showStatus("Помилка запису файлу")
        }
    }

    private func importFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.tabSeparatedText, UTType.plainText, UTType.commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.title = "Імпорт слів (TSV або CSV з «;»)"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            showStatus("Не вдалося прочитати файл")
            return
        }
        let parsed = TSVCodec.importSeparatedText(content, defaultLanguage: store.settings.defaultLanguage)
        let added = store.importCards(parsed)
        showStatus("Імпортовано \(added) нових слів ✓")
    }

    private func showStatus(_ text: String) {
        statusMessage = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if statusMessage == text {
                statusMessage = nil
            }
        }
    }
}

private struct TagManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: WordStore
    let filteredCardIDs: Set<UUID>
    let filteredCount: Int
    @Binding var selectedTag: String?

    @State private var renamingTag: String? = nil
    @State private var renameInput: String = ""
    @State private var bulkTagInput: String = ""
    @State private var feedback: String? = nil

    var body: some View {
        let counts = store.tagCounts(filter: .all)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Керування тегами")
                    .font(.title3.bold())
                Spacer()
                Button("Готово") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }

            if filteredCount > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "tag.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Додати тег до показаних (\(filteredCount))...", text: $bulkTagInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .onSubmit {
                            applyBulkTag()
                        }
                    Button("Додати") {
                        applyBulkTag()
                    }
                    .controlSize(.small)
                    .disabled(WordCard.normalizeTag(bulkTagInput) == nil)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            if let msg = feedback {
                Text(msg)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }

            if counts.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "tag")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                    Text("Ще немає створених тегів")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(counts, id: \.tag) { item in
                            tagRow(tag: item.tag, count: item.count)
                        }
                    }
                }
            }

            Text("Якщо перейменувати тег у назву існуючого — вони автоматично об'єднаються.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(20)
        .frame(width: 440, height: 420)
    }

    private func tagRow(tag: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("#\(tag)")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    if renamingTag == tag {
                        renamingTag = nil
                    } else {
                        renamingTag = tag
                        renameInput = tag
                    }
                } label: {
                    Text(renamingTag == tag ? "Скасувати" : "Перейменувати")
                        .font(.caption)
                }
                .buttonStyle(.borderless)

                Button(role: .destructive) {
                    let removed = store.removeTag(tag)
                    if selectedTag == tag {
                        selectedTag = nil
                    }
                    if removed > 0 {
                        showFeedback("Видалено #\(tag) з \(removed) слів")
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.8))
                }
                .buttonStyle(.borderless)
                .help("Видалити тег з усіх карток")
            }

            if renamingTag == tag {
                HStack(spacing: 8) {
                    TextField("Нова назва тегу...", text: $renameInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            commitRename(from: tag)
                        }
                    Button("Зберегти") {
                        commitRename(from: tag)
                    }
                    .controlSize(.small)
                    .disabled(WordCard.normalizeTag(renameInput) == nil || WordCard.normalizeTag(renameInput) == tag)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }

    private func commitRename(from oldTag: String) {
        guard let target = WordCard.normalizeTag(renameInput), target != oldTag else { return }
        let updated = store.renameTag(from: oldTag, to: target)
        if selectedTag == oldTag {
            selectedTag = target
        }
        renamingTag = nil
        renameInput = ""
        if updated > 0 {
            showFeedback("#\(oldTag) → #\(target) (\(updated) слів)")
        }
    }

    private func applyBulkTag() {
        guard let target = WordCard.normalizeTag(bulkTagInput) else { return }
        let added = store.addTag(target, toCardIDs: filteredCardIDs)
        bulkTagInput = ""
        if added > 0 {
            showFeedback("Додано #\(target) до \(added) слів")
        } else {
            showFeedback("Усі показані слова вже мають #\(target)")
        }
    }

    private func showFeedback(_ text: String) {
        feedback = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if feedback == text {
                feedback = nil
            }
        }
    }
}
