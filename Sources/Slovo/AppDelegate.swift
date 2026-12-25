import AppKit
import Combine
import SlovoCore
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case study = "Тренування"
    case games = "Ігри"
    case dictionary = "Словник"
    case stats = "Статистика"
    case settings = "Налаштування"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .study: return "graduationcap.fill"
        case .games: return "gamecontroller.fill"
        case .dictionary: return "books.vertical.fill"
        case .stats: return "chart.bar.xaxis"
        case .settings: return "gearshape.fill"
        }
    }
}

enum PopoverTab: String, CaseIterable, Identifiable {
    case add = "Додати"
    case study = "Вчити"

    var id: String { rawValue }
}

@MainActor
final class AppCoordinator: ObservableObject {
    @Published var quickPanelOpenGeneration: Int = 0
    @Published var popoverOpenGeneration: Int = 0
    @Published var selectedPopoverTab: PopoverTab = .add
    @Published var selectedMainTab: MainTab = .study

    let store: WordStore
    let speech: SpeechService

    var onCloseQuickPanel: (() -> Void)?
    var onOpenMainWindow: ((MainTab) -> Void)?
    var onClosePopover: (() -> Void)?
    var onHotKeyPresetChanged: ((HotKeyPreset) -> Void)?

    init(store: WordStore, speech: SpeechService) {
        self.store = store
        self.speech = speech
    }

    func openMainWindow(tab: MainTab) {
        selectedMainTab = tab
        onClosePopover?()
        onOpenMainWindow?(tab)
    }

    func closeQuickPanel() {
        onCloseQuickPanel?()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = WordStore()
    private let speech = SpeechService.shared
    private lazy var coordinator = AppCoordinator(store: store, speech: speech)

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var quickPanel: FloatingQuickPanel?
    private var mainWindow: NSWindow?
    private var hotKeyManager: HotKeyManager?

    private var previousFrontmostApp: NSRunningApplication?
    private var cancellables = Set<AnyCancellable>()
    private var badgeTimer: Timer?
    private var currentHotKeyPreset: HotKeyPreset = .optionSpace

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupMainMenu()
        setupCoordinatorCallbacks()
        setupStatusItem()
        setupPopover()
        setupQuickPanel()
        setupHotKey()
        observeStore()
        startBadgeRefreshTimer()

        Task {
            await store.processInboxFileIfPresent()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.unregister()
        badgeTimer?.invalidate()
    }

    // MARK: - Main Menu (Enables Cmd+V / Cmd+C / Cmd+X / Cmd+A in LSUIElement app)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Відкрити Словник та студію", action: #selector(menuOpenMainWindow), keyEquivalent: "o"))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Вийти зі Slovo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "Файл")
        fileMenu.addItem(NSMenuItem(title: "Швидке додавання", action: #selector(menuOpenQuickAdd), keyEquivalent: "n"))
        fileMenu.addItem(NSMenuItem(title: "Закрити вікно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit menu (Crucial for Cmd+V paste in TextFields!)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Редагувати")
        editMenu.addItem(NSMenuItem(title: "Скасувати", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Повторити", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(NSMenuItem(title: "Вирізати", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Скопіювати", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Вставити", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Виділити все", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupCoordinatorCallbacks() {
        coordinator.onCloseQuickPanel = { [weak self] in
            self?.hideQuickPanel(restorePreviousApp: true)
        }
        coordinator.onOpenMainWindow = { [weak self] tab in
            self?.showMainWindow(tab: tab)
        }
        coordinator.onClosePopover = { [weak self] in
            self?.popover?.performClose(nil)
        }
        coordinator.onHotKeyPresetChanged = { [weak self] preset in
            self?.currentHotKeyPreset = preset
            self?.hotKeyManager?.register(preset: preset)
        }
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        self.statusItem = item
        updateStatusBadge()
    }

    private func updateStatusBadge() {
        guard let button = statusItem?.button else { return }
        let due = store.dueCount()
        let image = NSImage(systemSymbolName: "character.book.closed.fill", accessibilityDescription: "Slovo")
        image?.isTemplate = true
        button.image = image
        button.title = due > 0 ? " \(due)" : ""
        button.toolTip = due > 0
            ? "Slovo — \(due) слів до повторення (\(store.settings.hotKeyPreset.shortLabel))"
            : "Slovo — усе повторено (\(store.settings.hotKeyPreset.shortLabel))"
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showStatusContextMenu()
        } else {
            togglePopover()
        }
    }

    private func showStatusContextMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Швидке додавання (\(store.settings.hotKeyPreset.shortLabel))", action: #selector(menuOpenQuickAdd), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Вчити слова", action: #selector(menuOpenStudy), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Ігри та практика", action: #selector(menuOpenGames), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Словник", action: #selector(menuOpenMainWindow), keyEquivalent: "o"))
        menu.addItem(NSMenuItem(title: "Статистика", action: #selector(menuOpenStats), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Налаштування, iCloud та iPhone", action: #selector(menuOpenSettings), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Вийти зі Slovo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    // MARK: - Popover

    private func setupPopover() {
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 400, height: 530)
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(coordinator: coordinator, store: store, speech: speech)
        )
        self.popover = pop
    }

    private func togglePopover() {
        guard let pop = popover, let button = statusItem?.button else { return }
        if pop.isShown {
            pop.performClose(nil)
        } else {
            hideQuickPanel(restorePreviousApp: false)
            _ = store.reloadExternalChangesIfNeeded()
            Task { await store.processInboxFileIfPresent() }
            coordinator.selectedPopoverTab = .add
            coordinator.popoverOpenGeneration += 1
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            pop.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: - Floating Quick Panel (Global Hotkey)

    private func setupQuickPanel() {
        let view = QuickAddView(
            store: store,
            speech: speech,
            coordinator: coordinator,
            isFloatingPanel: true
        )
        let panel = FloatingQuickPanel(contentView: view)
        panel.onDismissRequested = { [weak self] in
            self?.hideQuickPanel(restorePreviousApp: true)
        }
        self.quickPanel = panel
    }

    private func setupHotKey() {
        currentHotKeyPreset = store.settings.hotKeyPreset
        let manager = HotKeyManager { [weak self] in
            self?.toggleQuickPanel()
        }
        manager.register(preset: currentHotKeyPreset)
        self.hotKeyManager = manager
    }

    private func toggleQuickPanel() {
        guard let panel = quickPanel else { return }
        if panel.isVisible {
            hideQuickPanel(restorePreviousApp: true)
        } else {
            showQuickPanel()
        }
    }

    private func showQuickPanel() {
        guard let panel = quickPanel else { return }
        popover?.performClose(nil)
        _ = store.reloadExternalChangesIfNeeded()

        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = frontmost
        }

        coordinator.quickPanelOpenGeneration += 1

        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let screenFrame = targetScreen?.visibleFrame {
            let panelSize = panel.frame.size
            let originX = screenFrame.midX - panelSize.width / 2
            let originY = screenFrame.minY + screenFrame.height * 0.60 - panelSize.height / 2
            panel.setFrameOrigin(NSPoint(x: originX, y: max(screenFrame.minY + 40, originY)))
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func hideQuickPanel(restorePreviousApp: Bool) {
        guard let panel = quickPanel, panel.isVisible else { return }
        panel.orderOut(nil)

        if restorePreviousApp,
           mainWindow?.isVisible != true,
           let prev = previousFrontmostApp,
           !prev.isTerminated {
            prev.activate()
        }
        previousFrontmostApp = nil
    }

    // MARK: - Main Workspace Window

    private func showMainWindow(tab: MainTab) {
        coordinator.selectedMainTab = tab
        hideQuickPanel(restorePreviousApp: false)
        _ = store.reloadExternalChangesIfNeeded()
        Task { await store.processInboxFileIfPresent() }

        if mainWindow == nil {
            let rootView = MainWorkspaceView(coordinator: coordinator, store: store, speech: speech)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 660),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Slovo — Словник, ігри та тренажер"
            window.minSize = NSSize(width: 800, height: 540)
            window.center()
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.delegate = self
            self.mainWindow = window
        }

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow, closed == mainWindow {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Store & Timers

    private func observeStore() {
        store.$cards
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusBadge()
            }
            .store(in: &cancellables)

        store.$settings
            .receive(on: RunLoop.main)
            .sink { [weak self] newSettings in
                guard let self else { return }
                if newSettings.hotKeyPreset != self.currentHotKeyPreset {
                    self.currentHotKeyPreset = newSettings.hotKeyPreset
                    self.hotKeyManager?.register(preset: newSettings.hotKeyPreset)
                }
                self.updateStatusBadge()
            }
            .store(in: &cancellables)

        store.$sessionExtraNewCards
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusBadge()
            }
            .store(in: &cancellables)
    }

    private func startBadgeRefreshTimer() {
        badgeTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                _ = self.store.reloadExternalChangesIfNeeded()
                await self.store.processInboxFileIfPresent()
                self.updateStatusBadge()
            }
        }
    }

    // MARK: - Menu Actions

    @objc private func menuOpenQuickAdd() {
        showQuickPanel()
    }

    @objc private func menuOpenStudy() {
        if let button = statusItem?.button, let pop = popover {
            coordinator.selectedPopoverTab = .study
            coordinator.popoverOpenGeneration += 1
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    @objc private func menuOpenGames() {
        showMainWindow(tab: .games)
    }

    @objc private func menuOpenMainWindow() {
        showMainWindow(tab: .dictionary)
    }

    @objc private func menuOpenStats() {
        showMainWindow(tab: .stats)
    }

    @objc private func menuOpenSettings() {
        showMainWindow(tab: .settings)
    }
}
