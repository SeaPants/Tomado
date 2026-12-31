import SwiftUI

/// 初めて開いたときの案内。決めることは時間の型と自動記録だけにし、残りは使いながら見つけられるようにする
@MainActor
final class WelcomeWindowController {
    static let shared = WelcomeWindowController()
    private static let seenKey = "hasSeenWelcome"
    private var window: NSWindow?

    /// タスクがある人（以前から使っている人）には出さない
    func showOnFirstLaunch(hasTasks: Bool) {
        guard !UserDefaults.standard.bool(forKey: Self.seenKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        if !hasTasks { show() }
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: WelcomeView { [weak self] in self?.window?.close() })
            host.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable]
            window.title = String(localized: "welcome.window")
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct WelcomeView: View {
    let onClose: () -> Void
    @AppStorage("timerPreset") private var preset: FocusedMainView.TimerPreset = .shortFocus
    @AppStorage("shortFocusWork") private var shortWork = 12
    @AppStorage("shortFocusBreak") private var shortBreak = 3
    @AppStorage("deepFocusWork") private var deepWork = 35
    @AppStorage("deepFocusBreak") private var deepBreak = 10
    @AppStorage(AppTracker.enabledKey) private var isTracking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "welcome.title")).font(.title2.bold())
                    Text(String(localized: "welcome.subtitle")).foregroundColor(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "welcome.preset")).font(.headline)
                HStack(spacing: 10) {
                    card(.shortFocus, "🐇", String(localized: "settings.shortFocus"), shortWork, shortBreak,
                         String(localized: "welcome.short"))
                    card(.deepFocus, "🐢", String(localized: "settings.deepFocus"), deepWork, deepBreak,
                         String(localized: "welcome.deep"))
                }
            }

            Toggle(isOn: $isTracking) {
                Text(String(localized: "welcome.track")).font(.headline)
                Text(String(localized: "welcome.track.help"))
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "welcome.tips")).font(.headline)
                tip("calendar", String(localized: "welcome.tip.due"))
                tip("calendar.day.timeline.left", String(localized: "welcome.tip.plan"))
                tip("square.and.pencil", String(localized: "welcome.tip.capture"))
                tip("keyboard", String(localized: "welcome.tip.shortcuts"))
            }

            HStack {
                Text(String(localized: "welcome.later")).font(.caption).foregroundColor(.secondary)
                Spacer()
                Button(String(localized: "welcome.start"), action: onClose)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundColor(.accentColor).frame(width: 18).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card(
        _ value: FocusedMainView.TimerPreset, _ emoji: String, _ name: String, _ work: Int, _ rest: Int, _ detail: String
    ) -> some View {
        let isSelected = preset == value
        return Button {
            preset = value
            TomadoAppDelegate.shared?.applyPresetDurations()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(emoji + " " + name).font(.callout.weight(.semibold))
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(isSelected ? .accentColor : .secondary)
                }
                Text(String(localized: "welcome.minutes \(work) \(rest)")).monospacedDigit()
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(isSelected ? 0.08 : 0.03)))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isSelected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
