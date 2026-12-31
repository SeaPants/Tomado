import AppKit
import Combine

/// メニューバーの残り時間と操作。止まっている間はアイコンだけにして場所を取らない
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    static let enabledKey = "showInMenuBar"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private let timer: PomodoroTimer
    private let taskList: TaskListViewModel
    private var item: NSStatusItem?
    private var subscription: AnyCancellable?
    private var shownSymbol: String?

    init(timer: PomodoroTimer, taskList: TaskListViewModel) {
        self.timer = timer
        self.taskList = taskList
    }

    func apply() {
        guard Self.isEnabled else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            subscription = nil
            shownSymbol = nil
            return
        }
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        subscription = timer.objectWillChange.merge(with: timer.countdown.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    private func refresh() {
        guard let button = item?.button else { return }
        let symbol: String
        switch timer.currentPhase {
        case .work: symbol = "timer"
        case .break_: symbol = "cup.and.saucer"
        case .longBreak: symbol = "moon.stars"
        }
        let title = timer.isRunning ? " " + TomadoFormat.timer(timer.remainingSeconds) : ""
        if button.title != title { button.title = title }
        if shownSymbol != symbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Tomado")
            image?.isTemplate = true
            button.image = image
            shownSymbol = symbol
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: TomadoFormat.phase(timer), action: nil, keyEquivalent: "")
        menu.addItem(status)
        if let task = taskList.currentTask {
            menu.addItem(NSMenuItem(title: task.title, action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())

        let global = GlobalShortcuts.isEnabled
        add(to: menu, timer.isRunning ? String(localized: "menu.pause") : String(localized: "menu.play"),
            #selector(toggleTimer), key: global ? "p" : "")
        if timer.canExtend { add(to: menu, String(localized: "menu.extend"), #selector(extend)) }
        if taskList.currentTask != nil {
            add(to: menu, String(localized: "menu.complete"), #selector(complete))
        }
        add(to: menu, String(localized: "menu.quickCapture"), #selector(capture), key: global ? "i" : "")
        menu.addItem(.separator())
        add(to: menu, String(localized: "menu.open"), #selector(open))
        add(to: menu, String(localized: "menu.settings"), #selector(settings))
        add(to: menu, String(localized: "menu.quit"), #selector(quit))
    }

    private func add(to menu: NSMenu, _ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = [.control, .option]
        item.target = self
        menu.addItem(item)
    }

    @objc private func toggleTimer() { TomadoAppDelegate.shared?.toggleTimer() }
    @objc private func extend() { timer.extend() }
    @objc private func capture() { QuickCaptureController.shared.show() }
    @objc private func open() { TomadoAppDelegate.shared?.bringToFront() }
    @objc private func settings() { SettingsWindowController.shared.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func complete() {
        guard let delegate = TomadoAppDelegate.shared, let task = taskList.currentTask else { return }
        // 未完了のサブタスクがあると確認を出すので、その画面を前に出しておく
        if !delegate.isMinimalMode, taskList.incompleteSubtaskCount(for: task.id) > 0 { delegate.bringToFront() }
        CommandHub.shared.commands.send(.complete)
    }
}
