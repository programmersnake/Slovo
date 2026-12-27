import AppKit
import SlovoCore
import SwiftUI
import UniformTypeIdentifiers

struct StatsDashboardView: View {
    @ObservedObject var store: WordStore

    @State private var selectedHeatmapDay: HeatmapDay? = nil
    @State private var cachedBreakdown = StageBreakdown(total: 0, newCount: 0, learningCount: 0, familiarCount: 0, masteredCount: 0)
    @State private var cachedHeatmapColumns: [[HeatmapDay?]] = []
    @State private var cachedForecastDays: [ForecastDay] = []

    private static let shortDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "uk_UA")
        fmt.dateFormat = "d MMM"
        return fmt
    }()

    private func refreshAnalytics() {
        cachedBreakdown = StudyAnalytics.stageBreakdown(cards: store.cards)
        let days = StudyAnalytics.buildHeatmap(
            reviewLogs: store.reviewLogs,
            dailyReviewCounts: store.dailyReviewCounts,
            weeks: 16
        )
        var cols: [[HeatmapDay?]] = []
        var currentCol: [HeatmapDay?] = Array(repeating: nil, count: 7)
        var hasData = false
        for day in days {
            if day.weekdayIndex == 0 && hasData {
                cols.append(currentCol)
                currentCol = Array(repeating: nil, count: 7)
            }
            currentCol[day.weekdayIndex] = day
            hasData = true
        }
        if hasData {
            cols.append(currentCol)
        }
        cachedHeatmapColumns = cols
        cachedForecastDays = StudyAnalytics.forecast(
            cards: store.cards,
            days: 7,
            dailyNewLimit: store.settings.dailyNewCardsLimit,
            todayNewStudied: store.todayNewCardsStudiedCount()
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Статистика")
                        .font(.title2.bold())
                    Text("Твій ритм навчання, стадії словника та навантаження на тиждень")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // KPI Cards
                HStack(spacing: 12) {
                    kpiCard(title: "Усього слів", value: "\(store.cards.count)", tint: .blue)
                    kpiCard(title: "На сьогодні", value: "\(store.dueCount())", tint: .orange)
                    kpiCard(title: "Повторено сьогодні", value: "\(store.todayReviewedCount())", tint: .green)
                    kpiCard(title: "Серія днів", value: "\(store.currentStreakDays())", tint: .red)
                }

                // Stage breakdown progress bar
                stageProgressCard

                // Activity Heatmap (16 weeks)
                heatmapCard

                // 7-day Forecast bar chart
                forecastCard
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .onAppear {
            refreshAnalytics()
        }
        .onChange(of: store.cards) { _, _ in
            refreshAnalytics()
        }
        .onChange(of: store.reviewLogs) { _, _ in
            refreshAnalytics()
        }
        .onChange(of: store.dailyReviewCounts) { _, _ in
            refreshAnalytics()
        }
        .onChange(of: store.settings.dailyNewCardsLimit) { _, _ in
            refreshAnalytics()
        }
    }

    private func kpiCard(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 24, weight: .bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    private var stageProgressCard: some View {
        let breakdown = cachedBreakdown
        let total = max(1, breakdown.total)
        let stages: [(String, Int, Color)] = [
            ("Нове", breakdown.newCount, .gray),
            ("Вивчається", breakdown.learningCount, .orange),
            ("Знайоме", breakdown.familiarCount, .blue),
            ("Засвоєне", breakdown.masteredCount, .green)
        ]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Прогрес словника за стадіями")
                    .font(.headline)
                Spacer()
                Text("\(breakdown.total) сл.")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                HStack(spacing: 2) {
                    if breakdown.total == 0 {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color.primary.opacity(0.08))
                    } else {
                        ForEach(stages, id: \.0) { item in
                            if item.1 > 0 {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(item.2.opacity(0.85))
                                    .frame(width: max(4, geo.size.width * CGFloat(item.1) / CGFloat(total) - 2))
                            }
                        }
                    }
                }
            }
            .frame(height: 14)

            HStack(spacing: 16) {
                ForEach(stages, id: \.0) { item in
                    let pct = breakdown.total == 0 ? 0 : Int((Double(item.1) / Double(total) * 100.0).rounded())
                    HStack(spacing: 6) {
                        Circle().fill(item.2).frame(width: 8, height: 8)
                        Text("\(item.0): \(item.1) (\(pct)%)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
    }

    private var heatmapCard: some View {
        let dayLabels = ["Пн", "", "Ср", "", "Пт", "", "Нд"]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Календар активності (16 тижнів)")
                    .font(.headline)
                Spacer()
                if let selected = selectedHeatmapDay {
                    Text("\(formattedShortDate(selected.date)): \(selected.count) повторень")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text("Натисни на квадратик для деталей")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { row in
                        Text(dayLabels[row])
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .frame(width: 18, height: 14, alignment: .trailing)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(cachedHeatmapColumns.indices, id: \.self) { colIdx in
                            VStack(spacing: 4) {
                                ForEach(0..<7, id: \.self) { rowIdx in
                                    if let day = cachedHeatmapColumns[colIdx][rowIdx] {
                                        let isSelected = selectedHeatmapDay?.id == day.id
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(heatmapColor(for: day.intensity))
                                            .frame(width: 14, height: 14)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 3)
                                                    .strokeBorder(isSelected ? Color.primary : Color.clear, lineWidth: 1.5)
                                            )
                                            .help("\(formattedShortDate(day.date)): \(day.count)")
                                            .onTapGesture {
                                                selectedHeatmapDay = day
                                            }
                                    } else {
                                        Color.clear.frame(width: 14, height: 14)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            HStack(spacing: 5) {
                Spacer()
                Text("Менше")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                ForEach(0...4, id: \.self) { lvl in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(heatmapColor(for: lvl))
                        .frame(width: 11, height: 11)
                }
                Text("Більше")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
    }

    private var forecastCard: some View {
        let forecastDays = cachedForecastDays
        let maxVal = max(1, forecastDays.map(\.totalPlanned).max() ?? 1)
        let queuedNew = store.queuedNewCardsCount()
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Прогноз повторень на 7 днів")
                    .font(.headline)
                Spacer()
                if queuedNew > 0 {
                    Text("+\(queuedNew) нових у черзі")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .bottom, spacing: 12) {
                ForEach(forecastDays) { day in
                    VStack(spacing: 6) {
                        Text("\(day.totalPlanned)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(day.totalPlanned > 0 ? .primary : .tertiary)

                        VStack(spacing: 1) {
                            if day.newQueuedCount > 0 {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.blue.opacity(0.70))
                                    .frame(height: max(4, CGFloat(day.newQueuedCount) / CGFloat(maxVal) * 100.0))
                            }
                            if day.reviewCount > 0 {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.orange.opacity(day.dayOffset == 0 ? 0.90 : 0.72))
                                    .frame(height: max(4, CGFloat(day.reviewCount) / CGFloat(maxVal) * 100.0))
                            }
                            if day.totalPlanned == 0 {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 4)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 4)

                        Text(day.shortLabel)
                            .font(.caption2)
                            .foregroundStyle(day.dayOffset == 0 ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 145, alignment: .bottom)
            .padding(.top, 4)

            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.orange.opacity(0.85)).frame(width: 9, height: 9)
                    Text("Планові повторення")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.blue.opacity(0.70)).frame(width: 9, height: 9)
                    Text("Нові (за денним лімітом)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
    }

    private func heatmapColor(for intensity: Int) -> Color {
        switch intensity {
        case 1: return Color.green.opacity(0.28)
        case 2: return Color.green.opacity(0.50)
        case 3: return Color.green.opacity(0.74)
        case 4: return Color.green.opacity(0.95)
        default: return Color.primary.opacity(0.07)
        }
    }

    private func formattedShortDate(_ date: Date) -> String {
        Self.shortDateFormatter.string(from: date)
    }
}

private struct BackupPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: WordStore.BackupSnapshotInfo
    let payload: SyncPayload
    let currentCardCount: Int
    let onRestore: () -> Void

    private var activeCards: [WordCard] {
        let deleted = Set(payload.deletedCards.map(\.id))
        return payload.cards.filter { !deleted.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Перегляд бекапу: \(snapshot.dateLabel)")
                        .font(.title3.bold())
                    Text("Карток у бекапі: \(activeCards.count) (зараз у словнику: \(currentCardCount)) · Повторень: \(snapshot.totalReviews)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрити") { dismiss() }
            }

            Divider()

            List(activeCards.prefix(200)) { card in
                HStack(spacing: 8) {
                    Text(card.language.flag)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.term).font(.subheadline.weight(.semibold))
                        Text(card.translationUA).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(card.maturityStage.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 240)

            HStack {
                Text("Перед відновленням поточний `words.json` автоматично збережеться у `words_before_restore.json`.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Відновити цей знімок") {
                    dismiss()
                    onRestore()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }
}

struct SettingsView: View {
    @ObservedObject var store: WordStore

    @State private var folderStatus: String?
    @State private var folderError: String?
    @State private var scriptStatus: String?
    @State private var scriptError: String?
    @State private var backups: [WordStore.BackupSnapshotInfo] = []
    @State private var previewTarget: (info: WordStore.BackupSnapshotInfo, payload: SyncPayload)? = nil
    @State private var restoreCandidate: WordStore.BackupSnapshotInfo? = nil
    @State private var backupStatus: String?
    @State private var backupError: String?

    private static var scriptableDocumentsURL: URL? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Mobile Documents/iCloud~dk~simonbs~Scriptable/Documents", isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url
        }
        return nil
    }

    var body: some View {
        Form {
            Section("Швидке додавання") {
                Picker("Глобальний хоткей", selection: $store.settings.hotKeyPreset) {
                    ForEach(HotKeyPreset.allCases) { preset in
                        Text(preset.displayTitle).tag(preset)
                    }
                }

                Picker("Основна мова за замовчуванням", selection: $store.settings.defaultLanguage) {
                    ForEach(StudyLanguage.allCases) { lang in
                        Text("\(lang.flag) \(lang.title)").tag(lang)
                    }
                }
            }

            Section("Навчання") {
                Picker("Напрямок карток", selection: $store.settings.flashcardDirection) {
                    ForEach(FlashcardDirection.allCases) { dir in
                        Text(dir.title).tag(dir)
                    }
                }

                Picker("Нових слів на день", selection: $store.settings.dailyNewCardsLimit) {
                    ForEach(AppSettings.dailyNewCardsLimitOptions, id: \.self) { limit in
                        Text(limit == 0 ? "Без ліміту" : "\(limit) нових").tag(limit)
                    }
                }

                Toggle("Автоматично озвучувати слово при перевірці", isOn: $store.settings.autoSpeakOnReveal)
                Toggle("Показувати англійську підказку для французьких слів у правописі", isOn: $store.settings.showEnglishHintInTyping)
            }

            Section("Автобекапи (backups/)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Щоденні знімки перед змінами (зберігаються останні 5 активних днів).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            refreshBackups()
                        } label: {
                            Label("Оновити", systemImage: "arrow.clockwise")
                                .font(.caption)
                        }
                        .controlSize(.small)
                    }

                    if backups.isEmpty {
                        Text("Поки немає збережених резервних копій.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } else {
                        ForEach(backups) { snap in
                            HStack(spacing: 10) {
                                Image(systemName: snap.isPreRestoreSafetyCopy ? "arrow.uturn.backward.circle.fill" : "clock.arrow.circlepath")
                                    .foregroundStyle(snap.isPreRestoreSafetyCopy ? .orange : Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(snap.dateLabel)
                                        .font(.subheadline.weight(.medium))
                                    Text("\(snap.cardCount) слів · \(snap.totalReviews) повторень · \(formatBytes(snap.fileSizeBytes))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Переглянути") {
                                    if let payload = store.previewBackup(filename: snap.id) {
                                        previewTarget = (snap, payload)
                                    }
                                }
                                .controlSize(.small)
                                Button("Відновити") {
                                    restoreCandidate = snap
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(.vertical, 3)
                        }
                    }

                    if let status = backupStatus {
                        Text(status).font(.caption).foregroundStyle(.green)
                    }
                    if let error = backupError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }

            Section("Папка бази та iCloud Drive") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: store.isUsingICloudDirectory ? "icloud.fill" : "folder.fill")
                            .font(.title3)
                            .foregroundStyle(store.isUsingICloudDirectory ? .blue : .orange)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.isUsingICloudDirectory ? "Синхронізується через iCloud Drive" : "Локальна папка на Mac")
                                .font(.subheadline.weight(.medium))
                            Text(store.directoryURL.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }

                        Spacer()

                        Button("Відкрити у Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([store.directoryURL])
                        }
                    }

                    Text("У цій папці зберігається `words.json` та автобекапи за останні 5 активних днів (`backups/`).")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        if let iCloudURL = WordStore.iCloudDriveSlovoURL {
                            Button {
                                switchFolder(to: iCloudURL)
                            } label: {
                                Label("Папка в iCloud Drive", systemImage: "icloud.and.arrow.up")
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isUsingICloudDirectory)
                        }

                        Button("Обрати будь-яку папку...") {
                            pickFolder()
                        }

                        if store.isUsingCustomDirectory {
                            Button("Стандартна") {
                                resetFolder()
                            }
                        }
                    }

                    if let status = folderStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    if let error = folderError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            Section("iPhone (через iCloud Drive + Scriptable)") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .font(.title3)
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Повноцінний офлайн-клієнт без вебсервера")
                                .font(.subheadline.weight(.medium))
                            Text("Читає й записує той самий words.json в iCloud Drive. Працює в метро без Wi-Fi та Mac.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("1. Встанови безкоштовний Scriptable з App Store та перенеси папку вище в iCloud Drive.")
                        Text("2. Встанови скрипт Slovo.js за допомогою кнопок нижче.")
                        Text("3. У Scriptable: Settings → File Bookmarks → «+» → обери папку Slovo в iCloud Drive → назви точно Slovo.")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        if let scriptableDir = Self.scriptableDocumentsURL {
                            Button {
                                installDirectlyToScriptable(dir: scriptableDir)
                            } label: {
                                Label("Встановити прямо в Scriptable (iCloud)", systemImage: "arrow.down.doc.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        }

                        Button("Зберегти файл Slovo.js...") {
                            saveScriptableFile()
                        }

                        Button("Скопіювати код скрипта") {
                            copyScriptableCode()
                        }
                    }

                    if let status = scriptStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    if let error = scriptError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshBackups()
        }
        .sheet(isPresented: Binding(
            get: { previewTarget != nil },
            set: { if !$0 { previewTarget = nil } }
        )) {
            if let target = previewTarget {
                BackupPreviewSheet(
                    snapshot: target.info,
                    payload: target.payload,
                    currentCardCount: store.cards.count,
                    onRestore: { restoreCandidate = target.info }
                )
            }
        }
        .alert("Відновити з резервної копії?", isPresented: Binding(
            get: { restoreCandidate != nil },
            set: { if !$0 { restoreCandidate = nil } }
        )) {
            Button("Скасувати", role: .cancel) {
                restoreCandidate = nil
            }
            Button("Відновити", role: .destructive) {
                if let snap = restoreCandidate {
                    performRestore(snap)
                }
                restoreCandidate = nil
            }
        } message: {
            if let snap = restoreCandidate {
                Text("Буде відновлено стан «\(snap.dateLabel)» (\(snap.cardCount) слів). Поточний words.json автоматично збережеться у words_before_restore.json.")
            }
        }
    }

    private func refreshBackups() {
        backups = store.listDailyBackups()
    }

    private func performRestore(_ snap: WordStore.BackupSnapshotInfo) {
        backupError = nil
        do {
            let count = try store.restoreFromBackup(filename: snap.id)
            backupStatus = "Відновлено \(count) слів із «\(snap.dateLabel)» ✓"
            refreshBackups()
        } catch {
            backupError = "Помилка відновлення: \(error.localizedDescription)"
        }
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) Б" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.1f КБ", kb) }
        return String(format: "%.1f МБ", kb / 1024.0)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Обрати папку"
        panel.title = "Обери папку для зберігання словника Slovo"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        switchFolder(to: url)
    }

    private func switchFolder(to url: URL) {
        folderError = nil
        do {
            try store.changeStorageDirectory(to: url)
            folderStatus = "Словник перенесено та об'єднано в новій папці ✓"
        } catch {
            folderError = "Помилка зміни папки: \(error.localizedDescription)"
        }
    }

    private func resetFolder() {
        folderError = nil
        do {
            try store.resetToDefaultStorageDirectory()
            folderStatus = "Повернуто стандартну папку ✓"
        } catch {
            folderError = "Помилка: \(error.localizedDescription)"
        }
    }

    private func loadBundledScriptableJS() -> String? {
        if let bundleURL = Bundle.main.url(forResource: "Slovo", withExtension: "js"),
           let text = try? String(contentsOf: bundleURL, encoding: .utf8) {
            return text
        }
        #if DEBUG
        let devFallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("ios-scriptable/Slovo.js")
        if let text = try? String(contentsOf: devFallback, encoding: .utf8) {
            return text
        }
        #endif
        return nil
    }

    private func installDirectlyToScriptable(dir: URL) {
        scriptError = nil
        guard let js = loadBundledScriptableJS() else {
            scriptError = "Не знайдено файл Slovo.js у ресурсах додатку."
            return
        }
        let target = dir.appendingPathComponent("Slovo.js")
        do {
            try js.write(to: target, atomically: true, encoding: .utf8)
            scriptStatus = "Slovo.js збережено в iCloud Drive / Scriptable ✓"
        } catch {
            scriptError = "Не вдалося записати: \(error.localizedDescription)"
        }
    }

    private func saveScriptableFile() {
        scriptError = nil
        guard let js = loadBundledScriptableJS() else {
            scriptError = "Не знайдено файл Slovo.js у ресурсах додатку."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.javaScript, UTType.plainText]
        panel.nameFieldStringValue = "Slovo.js"
        panel.title = "Зберегти скрипт Slovo.js для iPhone (Scriptable)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try js.write(to: url, atomically: true, encoding: .utf8)
            scriptStatus = "Файл Slovo.js збережено ✓"
        } catch {
            scriptError = "Помилка запису: \(error.localizedDescription)"
        }
    }

    private func copyScriptableCode() {
        scriptError = nil
        guard let js = loadBundledScriptableJS() else {
            scriptError = "Не знайдено файл Slovo.js у ресурсах додатку."
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(js, forType: .string)
        scriptStatus = "Код Slovo.js скопійовано в буфер ✓"
    }
}
