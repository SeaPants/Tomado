import AppKit
import SwiftUI

/// クイックキャプチャの窓。Tomado を前に出さずに開くので、作業中のアプリから離れない
@MainActor
final class QuickCaptureController {
    static let shared = QuickCaptureController()
    private var panel: NSPanel?

    private final class KeyablePanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    func show() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 180),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        // 普段は浮かせるだけ。高くしすぎると日本語入力の変換候補が窓の裏に隠れる。
        // 休憩の全画面表示の上で開くときだけ、それより前に出す
        let isLocked = NSApp.windows.contains { $0.isVisible && $0.level == .screenSaver }
        panel.level = isLocked
            ? NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1) : .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: QuickCaptureView(
            onSave: { [weak self] text in
                TomadoAppDelegate.shared?.taskListViewModel.quickCapture(text)
                CommandHub.shared.toasts.send(String(localized: "toast.captured"))
                self?.close()
            },
            onCancel: { [weak self] in self?.close() }))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        let mouse = NSEvent.mouseLocation
        if let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(
                x: screen.midX - panel.frame.width / 2, y: screen.minY + screen.height * 0.65))
        }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// 集中を切らずに思いつきを書き留める
struct QuickCaptureView: View {
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "quickCapture.title"), systemImage: "square.and.pencil")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.secondary)

            TextField(String(localized: "quickCapture.placeholder"), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($focused)
                .lineLimit(2...5)
                .onSubmit { if !isEmpty { onSave(text) } }

            HStack {
                Text(String(localized: "quickCapture.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button(String(localized: "button.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "button.add")) { onSave(text) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { focused = true }
    }
}

/// タスクのメモを書く
struct NotesEditorView: View {
    let title: String
    @State var text: String
    let onSave: (String) -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .lineLimit(2)
            TextEditor(text: $text)
                .font(.body)
                .focused($focused)
                .overlay(alignment: .topLeading) {
                    // 空だと書ける場所が分からないので、書き出しの位置に薄く出す
                    if text.isEmpty {
                        Text(String(localized: "notes.placeholder"))
                            .foregroundColor(.secondary.opacity(0.7))
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                .frame(height: 140)
                .accessibilityLabel(String(localized: "button.editNotes"))
            HStack {
                Text(String(localized: "notes.hint"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button(String(localized: "button.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "button.save")) { onSave(text) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 320)
        .onAppear {
            focused = true
            // シートが開ききる前だとカーソルが入らないことがあるので、もう一度当てる
            DispatchQueue.main.async { focused = true }
        }
    }
}
