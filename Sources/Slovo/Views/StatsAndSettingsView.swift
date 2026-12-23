import AppKit
import SlovoCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: WordStore

    @State private var folderStatus: String?
    @State private var folderError: String?
    @State private var scriptStatus: String?
    @State private var scriptError: String?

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

                Toggle("Автоматично озвучувати слово при перевірці", isOn: $store.settings.autoSpeakOnReveal)
                Toggle("Показувати англійську підказку для французьких слів у правописі", isOn: $store.settings.showEnglishHintInTyping)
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
