import SwiftUI

/// キーボードショートカットの一覧（⌘/）
@MainActor
final class ShortcutsWindowController {
    static let shared = ShortcutsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: ShortcutsView())
            host.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "shortcuts.title")
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct ShortcutsView: View {
    private struct Entry: Identifiable {
        let id: String
        let title: String
        init(_ keys: String, _ title: LocalizedStringResource) {
            id = keys
            self.title = String(localized: title)
        }
    }

    private let left: [(String, [Entry])] = [
        (String(localized: "settings.timer"), [
            Entry("⌘P", "menu.playPause"), Entry("⌘E", "menu.extend"), Entry("⌘S", "menu.skip"), Entry("⌘R", "menu.reset"),
            Entry("⌘⇧T", "menu.togglePreset"), Entry("⌘⇧K", "menu.toggleTimetable")
        ]),
        (String(localized: "menu.view"), [
            Entry("⌘⇧D", "menu.togglePlanner"), Entry("⌘⇧Y", "menu.review"), Entry("⌘⇧M", "menu.toggleMinimal"),
            Entry("⌘⇧V", "menu.toggleViewMode"), Entry("⌘⇧P", "menu.toggleTopmost"), Entry("⌘,", "menu.settings")
        ]),
        (String(localized: "settings.anywhere"), [
            Entry("⌃⌥P", "menu.playPause"), Entry("⌃⌥I", "menu.quickCapture")
        ])
    ]
    private let right: [(String, [Entry])] = [
        (String(localized: "shortcuts.adding"), [
            Entry("↩", "shortcuts.add.medium"), Entry("⌘↩", "shortcuts.add.high"), Entry("⇧↩", "shortcuts.add.low")
        ]),
        (String(localized: "settings.tasks"), [
            Entry("↑ ↓", "shortcuts.select"), Entry("⌘D", "menu.complete"), Entry("⌘L", "menu.postpone"),
            Entry("⌘J", "menu.switchToPlanned"), Entry("⌘Z", "menu.undo"), Entry("⌘⇧Z", "menu.redo"),
            Entry("⌘⇧I", "menu.quickCapture"), Entry("⌘⇧S", "menu.sort"), Entry("⌘⌥V", "menu.import"),
            Entry("⌘⌥C", "menu.export"), Entry("⌘⌫", "menu.clearCompleted"), Entry("⌘⇧⌫", "menu.clearAll")
        ])
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            column(left)
            column(right)
        }
        .padding(24)
        .fixedSize()
    }

    private func column(_ groups: [(String, [Entry])]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(groups, id: \.0) { title, entries in
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    ForEach(entries) { entry in
                        HStack(spacing: 16) {
                            Text(entry.title)
                            Spacer(minLength: 12)
                            Text(entry.id).monospaced().foregroundColor(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .frame(width: 270)
    }
}
