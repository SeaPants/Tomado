import AppKit
import Combine
import SwiftUI

/// メニュー・ショートカット・メニューバーから出せる操作
enum AppCommand {
    case toggleTimer, extend, skip, reset, togglePreset, toggleTimetable
    case complete, postpone, addToPlan, switchToPlanned, cycleSort, importTasks, exportTasks, clearCompleted, clearAll
    case toggleViewMode, togglePlanner, toggleTopmost
    case selectPrevious, selectNext
}

/// 操作の中継。受け取るのは、いま使っている画面（標準かミニマル）だけ
/// ショートカットを画面内の隠しボタンではなくメニューに持たせることで、
/// ミニマル表示でも、入力欄にカーソルがあっても同じように効く
@MainActor
final class CommandHub {
    static let shared = CommandHub()
    let commands = PassthroughSubject<AppCommand, Never>()
    let toasts = PassthroughSubject<String, Never>()

    /// 設定やキャプチャの窓、確認ダイアログ、休憩の全画面表示が前に出ている間は、後ろのタスクを動かさない
    var acceptsCommands: Bool {
        guard let delegate = TomadoAppDelegate.shared else { return false }
        if delegate.mainWindow?.attachedSheet != nil || NSApp.modalWindow != nil { return false }
        guard let key = NSApp.keyWindow else { return true }
        return key === delegate.mainWindow || delegate.isMinimalWindow(key)
    }

    func send(_ command: AppCommand) {
        guard acceptsCommands else { NSSound.beep(); return }
        commands.send(command)
    }

    /// 文字を打っている途中の入力欄（空なら nil）
    var activeTextView: NSTextView? {
        guard let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.isEditable else { return nil }
        return view.string.isEmpty && !view.hasMarkedText() ? nil : view
    }

    func undo() {
        // 打っている途中なら文字を、そうでなければタスクの操作を戻す
        if let text = activeTextView {
            text.undoManager?.undo()
        } else if acceptsCommands {
            let done = TomadoAppDelegate.shared?.taskListViewModel.undo() ?? false
            toasts.send(done ? String(localized: "toast.undone") : String(localized: "toast.nothingToUndo"))
        }
    }

    func redo() {
        if let text = activeTextView {
            text.undoManager?.redo()
        } else if acceptsCommands, TomadoAppDelegate.shared?.taskListViewModel.redo() == true {
            toasts.send(String(localized: "toast.redone"))
        }
    }

    func clearCompleted() {
        // 入力中の ⌘⌫ は、ほかのアプリと同じ「行頭まで消す」
        if let text = activeTextView {
            text.deleteToBeginningOfLine(nil)
        } else {
            send(.clearCompleted)
        }
    }
}

struct TomadoCommands: Commands {
    private func item(_ title: LocalizedStringResource, _ command: AppCommand) -> some View {
        Button(String(localized: title)) { CommandHub.shared.send(command) }
    }

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(String(localized: "menu.settings")) { SettingsWindowController.shared.show() }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(after: .appInfo) {
            Button(String(localized: "menu.checkUpdates")) { Task { await UpdateChecker.shared.checkNow() } }
        }
        CommandGroup(replacing: .help) {
            Button(String(localized: "shortcuts.title")) { ShortcutsWindowController.shared.show() }
                .keyboardShortcut("/", modifiers: .command)
            Button(String(localized: "menu.welcome")) { WelcomeWindowController.shared.show() }
            Divider()
            Link(String(localized: "menu.website"), destination: URL(string: "https://github.com/SeaPants/Tomado")!)
            Link(
                String(localized: "menu.reportIssue"),
                destination: URL(string: "https://github.com/SeaPants/Tomado/issues/new")!)
        }
        CommandGroup(replacing: .undoRedo) {
            Button(String(localized: "menu.undo")) { CommandHub.shared.undo() }
                .keyboardShortcut("z", modifiers: .command)
            Button(String(localized: "menu.redo")) { CommandHub.shared.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .saveItem) {}
        CommandGroup(replacing: .printItem) {}

        CommandMenu(String(localized: "settings.timer")) {
            item("menu.playPause", .toggleTimer).keyboardShortcut("p", modifiers: .command)
            item("menu.extend", .extend).keyboardShortcut("e", modifiers: .command)
            item("menu.skip", .skip).keyboardShortcut("s", modifiers: .command)
            item("menu.reset", .reset).keyboardShortcut("r", modifiers: .command)
            Divider()
            item("menu.togglePreset", .togglePreset).keyboardShortcut("t", modifiers: [.command, .shift])
            item("menu.toggleTimetable", .toggleTimetable).keyboardShortcut("k", modifiers: [.command, .shift])
        }
        CommandMenu(String(localized: "settings.tasks")) {
            item("menu.complete", .complete).keyboardShortcut("d", modifiers: .command)
            item("menu.postpone", .postpone).keyboardShortcut("l", modifiers: .command)
            item("menu.addToPlan", .addToPlan)
            item("menu.switchToPlanned", .switchToPlanned).keyboardShortcut("j", modifiers: .command)
            Button(String(localized: "menu.quickCapture")) { QuickCaptureController.shared.show() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            Divider()
            item("menu.sort", .cycleSort).keyboardShortcut("s", modifiers: [.command, .shift])
            item("menu.import", .importTasks).keyboardShortcut("v", modifiers: [.command, .option])
            item("menu.export", .exportTasks).keyboardShortcut("c", modifiers: [.command, .option])
            Divider()
            Button(String(localized: "menu.clearCompleted")) { CommandHub.shared.clearCompleted() }
                .keyboardShortcut(.delete, modifiers: .command)
            item("menu.clearAll", .clearAll).keyboardShortcut(.delete, modifiers: [.command, .shift])
        }
        CommandGroup(before: .toolbar) {
            item("menu.togglePlanner", .togglePlanner).keyboardShortcut("d", modifiers: [.command, .shift])
            item("menu.toggleViewMode", .toggleViewMode).keyboardShortcut("v", modifiers: [.command, .shift])
            Button(String(localized: "menu.toggleMinimal")) {
                guard CommandHub.shared.acceptsCommands else { return }
                TomadoAppDelegate.shared?.toggleMinimalMode()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            Button(String(localized: "menu.review")) { ReviewWindowController.shared.show() }
                .keyboardShortcut("y", modifiers: [.command, .shift])
            item("menu.toggleTopmost", .toggleTopmost).keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
        }
    }
}

/// ↑↓ でタスクを選ぶ。追加欄にカーソルがあっても、空なら一覧の移動に使う
@MainActor
final class ArrowKeyMonitor {
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 126 || event.keyCode == 125 else { return event }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            let handled = MainActor.assumeIsolated { () -> Bool in
                let hub = CommandHub.shared
                guard let main = TomadoAppDelegate.shared?.mainWindow, event.window === main,
                      hub.acceptsCommands, hub.activeTextView == nil,
                      !hub.isEditingRow else { return false }
                hub.commands.send(event.keyCode == 126 ? .selectPrevious : .selectNext)
                return true
            }
            return handled ? nil : event
        }
    }
}

extension CommandHub {
    /// 名前変更・サブタスク追加の入力欄を開いているか（空でも ↑↓ を横取りしない）
    var isEditingRow: Bool {
        get { Self.editingRow }
        set { Self.editingRow = newValue }
    }
    private static var editingRow = false
}
