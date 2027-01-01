import AppKit
import SwiftUI

/// 設定の窓。Mac の標準どおり上のタブで分け、変えた瞬間に反映する（保存ボタンは無い）
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        guard let timer = TomadoAppDelegate.shared?.pomodoroTimer,
              let planner = TomadoAppDelegate.shared?.dayPlanner else { return }
        if window == nil { window = makeWindow(timer: timer, planner: planner) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(timer: PomodoroTimer, planner: DayPlanner) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func add<V: View>(_ title: String, _ icon: String, _ view: V) {
            let host = NSHostingController(rootView: view)
            host.sizingOptions = .preferredContentSize
            host.title = title
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        add(String(localized: "settings.timer"), "timer", TimerSettingsTab(timer: timer))
        add(String(localized: "settings.timetable"), "calendar.badge.clock", TimetableSettingsTab(timer: timer))
        add(String(localized: "settings.planner.tab"), "calendar.day.timeline.left", PlannerSettingsTab())
        add(String(localized: "settings.track.tab"), "clock.arrow.circlepath", TrackingSettingsTab(planner: planner))
        add(String(localized: "settings.general"), "gearshape", GeneralSettingsTab())

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

private let settingsWidth: CGFloat = 480

private struct HelpText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Timer

struct TimerSettingsTab: View {
    @ObservedObject var timer: PomodoroTimer

    @AppStorage("timerPreset") private var timerPreset: FocusedMainView.TimerPreset = .shortFocus
    @AppStorage("shortFocusWork") private var shortWork = 12
    @AppStorage("shortFocusBreak") private var shortBreak = 3
    @AppStorage("shortFocusLongBreak") private var shortLong = 15
    @AppStorage("deepFocusWork") private var deepWork = 35
    @AppStorage("deepFocusBreak") private var deepBreak = 10
    @AppStorage("deepFocusLongBreak") private var deepLong = 30
    @AppStorage(PomodoroTimer.waitForReturnKey) private var waitForReturn = true
    @AppStorage("strictBreakMode") private var strictBreak = false
    @AppStorage(PhaseNotifier.enabledKey) private var notifyPhaseEnd = false
    @AppStorage(MicrophoneMonitor.quietKey) private var quietDuringCalls = true
    @State private var notificationDenied = false

    var body: some View {
        Form {
            Section {
                Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 10) {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        Text("🐇 " + String(localized: "settings.shortFocus"))
                        Text("🐢 " + String(localized: "settings.deepFocus"))
                    }
                    .font(.callout.weight(.medium))
                    durationRow(String(localized: "settings.row.work"), $shortWork, $deepWork, 1...120)
                    durationRow(String(localized: "settings.row.break"), $shortBreak, $deepBreak, 1...60)
                    durationRow(String(localized: "settings.row.longBreak"), $shortLong, $deepLong, 1...120)
                }
                .frame(maxWidth: .infinity)
                Stepper(
                    String(localized: "settings.cycle \(timer.pomodorosUntilLongBreak)"),
                    value: Binding(
                        get: { timer.pomodorosUntilLongBreak },
                        set: { apply(cycle: $0) }), in: 1...12)
            } footer: {
                HelpText(String(localized: "settings.timer.help"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section(String(localized: "settings.breaks")) {
                Toggle(isOn: $waitForReturn) {
                    Text(String(localized: "settings.waitForReturn"))
                    Text(String(localized: "settings.waitForReturn.help"))
                }
                Toggle(isOn: $strictBreak) {
                    Text(String(localized: "settings.breakLock.enabled"))
                    Text(String(localized: "settings.breakLock.help"))
                }
            }

            Section(String(localized: "settings.alerts")) {
                Toggle(String(localized: "settings.notify"), isOn: $notifyPhaseEnd)
                    .onChange(of: notifyPhaseEnd) { _, on in
                        guard on else { return }
                        Task {
                            let granted = await PhaseNotifier.requestPermission()
                            notificationDenied = !granted
                            if !granted { notifyPhaseEnd = false }
                        }
                    }
                if notificationDenied {
                    Text(String(localized: "settings.notify.denied")).font(.caption).foregroundColor(.red)
                }
                Toggle(isOn: $quietDuringCalls) {
                    Text(String(localized: "settings.quietCalls"))
                    Text(String(localized: "settings.quietCalls.help"))
                }
                .onChange(of: quietDuringCalls) { _, on in
                    if on { PhaseNotifier.preparePermissionForCalls() }
                }
                Toggle(String(localized: "settings.sound.enabled"), isOn: $timer.soundEnabled)
                if timer.soundEnabled {
                    soundPicker(String(localized: "settings.sound.completion"), $timer.completionSound)
                    Toggle(String(localized: "settings.sound.separateStart"), isOn: $timer.separateStartEndSounds)
                    if timer.separateStartEndSounds {
                        soundPicker(String(localized: "settings.sound.start"), $timer.startSound)
                    }
                    Slider(value: $timer.soundVolume, in: 0...1) {
                        Text(String(localized: "settings.sound.volume"))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 650)
    }

    private func durationRow(
        _ label: String, _ short: Binding<Int>, _ deep: Binding<Int>, _ range: ClosedRange<Int>
    ) -> some View {
        GridRow {
            Text(label).gridColumnAlignment(.leading)
            minutesField(label, short, range)
            minutesField(label, deep, range)
        }
    }

    private func minutesField(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        let clamped = Binding(
            get: { value.wrappedValue },
            set: { new in
                value.wrappedValue = min(max(new, range.lowerBound), range.upperBound)
                apply()
            })
        return HStack(spacing: 4) {
            TextField("", value: clamped, format: .number)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 48)
            Text(String(localized: "settings.minutes")).foregroundColor(.secondary)
            Stepper("", value: clamped, in: range).labelsHidden()
        }
        .accessibilityLabel(label)
    }

    private func soundPicker(_ title: String, _ selection: Binding<String>) -> some View {
        HStack {
            Picker(title, selection: selection) {
                ForEach(timer.availableSounds, id: \.self) { Text($0).tag($0) }
            }
            Button {
                guard let sound = NSSound(named: selection.wrappedValue) else { return }
                sound.volume = Float(timer.soundVolume)
                sound.play()
            } label: {
                Image(systemName: "play.fill")
            }
            .accessibilityLabel(String(localized: "settings.sound.preview"))
        }
    }

    private func apply(cycle: Int? = nil) {
        let isShort = timerPreset == .shortFocus
        timer.applyDurations(
            workMinutes: isShort ? shortWork : deepWork,
            breakMinutes: isShort ? shortBreak : deepBreak,
            longBreakMinutes: isShort ? shortLong : deepLong,
            pomodorosUntilLongBreak: cycle ?? timer.pomodorosUntilLongBreak)
    }
}

// MARK: - Timetable

struct TimetableSettingsTab: View {
    @ObservedObject var timer: PomodoroTimer
    @State private var text = ""
    @State private var commitTask: Task<Void, Never>?

    private var parsed: (timetable: Timetable, errors: [Int]) { Timetable.parse(text) }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $timer.timetableEnabled) {
                    Text(String(localized: "settings.timetable.enabled"))
                    Text(String(localized: "settings.timetable.help"))
                }
                Stepper(
                    String(localized: "settings.timetable.sessions \(timer.timetableSessions)"),
                    value: $timer.timetableSessions, in: 1...8)
                Stepper(
                    String(localized: "settings.timetable.ratio \(Int(timer.timetableRatio.rounded()))"),
                    value: $timer.timetableRatio, in: 2...9, step: 1)
            }

            Section(String(localized: "settings.timetable.periods")) {
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(height: 130)
                    .onChange(of: text) { _, _ in scheduleCommit() }
                if parsed.timetable.isEmpty {
                    Text(String(localized: "settings.timetable.needsPeriods"))
                        .font(.caption).foregroundColor(.red)
                } else if !parsed.errors.isEmpty {
                    Text(String(localized: "settings.timetable.invalidLines \(parsed.errors.count)"))
                        .font(.caption).foregroundColor(.red)
                }
            }

            if !previewLines.isEmpty {
                Section(String(localized: "settings.timetable.result")) {
                    ForEach(previewLines, id: \.self) { line in
                        Text(line).font(.callout).monospacedDigit()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 520)
        .onAppear { text = timer.timetable.text }
        .onDisappear { commit(allowingErrors: true) }
    }

    /// 打っている途中の行で時限表が一瞬欠けないよう、手が止まって全行読めたときだけ反映する
    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { commit(allowingErrors: false) }
        }
    }

    private func commit(allowingErrors: Bool) {
        commitTask?.cancel()
        let result = parsed
        guard !result.timetable.isEmpty, allowingErrors || result.errors.isEmpty else { return }
        timer.timetable = result.timetable
    }

    /// 時限の長さごとに、作業と休憩がどう割れるか
    private var previewLines: [String] {
        var seen: Set<Int> = []
        return parsed.timetable.periods.compactMap { period in
            let minutes = period.lengthMinutes
            guard minutes > 0, seen.insert(minutes).inserted else { return nil }
            let coarse = TimetableSchedule.durations(
                periodMinutes: minutes, sessions: timer.timetableSessions, ratio: timer.timetableRatio)
            let fine = TimetableSchedule.durations(
                periodMinutes: minutes, sessions: timer.timetableSessions * 2, ratio: timer.timetableRatio)
            return String(
                localized:
                    "settings.timetable.preview \(minutes) \(TomadoFormat.timer(coarse.work)) \(TomadoFormat.timer(coarse.breakTime)) \(TomadoFormat.timer(fine.work)) \(TomadoFormat.timer(fine.breakTime))"
            )
        }
    }
}

// MARK: - Planner

struct PlannerSettingsTab: View {
    @AppStorage(DayPlanner.startHourKey) private var startHour = DayPlanner.defaultStartHour
    @AppStorage(DayPlanner.endHourKey) private var endHour = DayPlanner.defaultEndHour
    @AppStorage(DayPlanner.calendarEnabledKey) private var calendarEnabled = false
    @State private var calendarIds = UserDefaults.standard.stringArray(forKey: DayPlanner.calendarIdsKey).map(Set.init)
    @State private var icsURLs = UserDefaults.standard.stringArray(forKey: DayPlanner.icsURLsKey) ?? []

    var body: some View {
        Form {
            Section(String(localized: "settings.planner.hours")) {
                // 終わりは始まりより後だけ選べる
                Picker(String(localized: "settings.planner.start"), selection: $startHour) {
                    ForEach(0..<24, id: \.self) { Text("\($0):00").tag($0) }
                }
                .onChange(of: startHour) { _, start in
                    if endHour <= start { endHour = start + 1 }
                }
                Picker(String(localized: "settings.planner.end"), selection: $endHour) {
                    ForEach((startHour + 1)...24, id: \.self) { Text("\($0):00").tag($0) }
                }
            }
            PlannerCalendarSettings(macEnabled: $calendarEnabled, selectedIds: $calendarIds, icsURLs: $icsURLs)
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 440)
        .onChange(of: calendarIds) { _, ids in
            if let ids {
                UserDefaults.standard.set(ids.sorted(), forKey: DayPlanner.calendarIdsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: DayPlanner.calendarIdsKey)
            }
        }
        .onChange(of: icsURLs) { _, urls in
            UserDefaults.standard.set(urls, forKey: DayPlanner.icsURLsKey)
        }
    }
}

// MARK: - Tracking

struct TrackingSettingsTab: View {
    let planner: DayPlanner

    var body: some View {
        Form { AppTrackingSettings(planner: planner) }
            .formStyle(.grouped)
            .frame(width: settingsWidth, height: 660)
    }
}

// MARK: - General

struct GeneralSettingsTab: View {
    @AppStorage("compactIdleTimer") private var compactIdleTimer = true
    @AppStorage("newTaskPlacement") private var placement = "top"
    @AppStorage(StatusBarController.enabledKey) private var showInMenuBar = true
    @AppStorage(GlobalShortcuts.enabledKey) private var globalShortcuts = true
    @AppStorage("importAllowListFormat") private var allowList = false
    @AppStorage("indentStyle") private var indentStyle = "spaces"
    @AppStorage("indentSpaces") private var indentSpaces = 2
    @AppStorage(UpdateChecker.enabledKey) private var checkForUpdates = true
    @AppStorage("appLanguage") private var language = "system"
    @State private var languageChanged = false
    @AppStorage(AutomationServer.enabledKey) private var automation = false
    @AppStorage(AutomationServer.shareTitlesKey) private var sharesTitles = false
    @State private var hasCopied = false

    var body: some View {
        Form {
            Section(String(localized: "settings.anywhere")) {
                Toggle(String(localized: "settings.menuBar"), isOn: $showInMenuBar)
                    .onChange(of: showInMenuBar) { _, _ in TomadoAppDelegate.shared?.applyStatusBar() }
                Toggle(isOn: $globalShortcuts) {
                    Text(String(localized: "settings.globalShortcuts"))
                    Text(String(localized: "settings.globalShortcuts.help"))
                }
                .onChange(of: globalShortcuts) { _, _ in GlobalShortcuts.shared.apply() }
            }

            Section(String(localized: "settings.tasks")) {
                Toggle(isOn: $compactIdleTimer) {
                    Text(String(localized: "settings.compactTimer"))
                    Text(String(localized: "settings.compactTimer.help"))
                }
                Picker(selection: $placement) {
                    Text(String(localized: "settings.tasks.placement.top")).tag("top")
                    Text(String(localized: "settings.tasks.placement.bottom")).tag("bottom")
                } label: {
                    Text(String(localized: "settings.tasks.placement"))
                }
            }

            Section(String(localized: "settings.importExport")) {
                Toggle(isOn: $allowList) {
                    Text(String(localized: "settings.import.allowList"))
                    Text(String(localized: "settings.import.allowList.tradeoff"))
                }
                Picker(String(localized: "settings.export.indent"), selection: $indentStyle) {
                    Text(String(localized: "settings.export.spaces")).tag("spaces")
                    Text(String(localized: "settings.export.tab")).tag("tab")
                }
                if indentStyle == "spaces" {
                    Stepper(
                        String(localized: "settings.export.spaceCount \(indentSpaces)"),
                        value: $indentSpaces, in: 1...8)
                }
            }

            Section(String(localized: "settings.automation")) {
                Toggle(isOn: $automation) {
                    Text(String(localized: "settings.automation.enabled"))
                    Text(String(localized: "settings.automation.help"))
                }
                .onChange(of: automation) { _, _ in TomadoAppDelegate.shared?.applyAutomation() }
                if automation {
                    Toggle(isOn: $sharesTitles) {
                        Text(String(localized: "settings.automation.titles"))
                        Text(String(localized: "settings.automation.titles.help"))
                    }
                    LabeledContent {
                        Menu(hasCopied ? String(localized: "settings.automation.copied") : String(localized: "settings.automation.copy")) {
                            Button(String(localized: "settings.automation.copy.json")) { copy(Self.mcpConfiguration) }
                            Button(String(localized: "settings.automation.copy.claudeCode")) { copy(Self.claudeCodeCommand) }
                        }
                        .fixedSize()
                    } label: {
                        Text(String(localized: "settings.automation.connect"))
                        Text(String(localized: "settings.automation.connect.help"))
                    }
                }
            }

            Section {
                Picker(String(localized: "settings.language"), selection: $language) {
                    Text(String(localized: "settings.language.system")).tag("system")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "日本語").tag("ja")
                }
                .onChange(of: language) { _, value in
                    if value == "system" {
                        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
                    } else {
                        UserDefaults.standard.set([value], forKey: "AppleLanguages")
                    }
                    languageChanged = true
                }
                if languageChanged { HelpText(String(localized: "settings.language.restart")) }
                Toggle(isOn: $checkForUpdates) {
                    Text(String(localized: "settings.updates"))
                    Text(String(localized: "settings.updates.help"))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth, height: 650)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        hasCopied = true
    }

    private static var toolPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/tomado").path }

    /// 多くの MCP 対応アプリが読む形の設定
    private static var mcpConfiguration: String {
        let value = ["mcpServers": ["tomado": ["command": toolPath, "args": ["mcp"]] as [String: Any]]]
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private static var claudeCodeCommand: String {
        "claude mcp add --scope user tomado -- '\(toolPath.replacingOccurrences(of: "'", with: "'\\''"))' mcp"
    }
}
