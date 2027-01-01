import AppKit
import Combine
import SwiftUI

@main
public struct TomadoApp: App {
    @NSApplicationDelegateAdaptor(TomadoAppDelegate.self) var appDelegate

    public init() {}

    public var body: some Scene {
        // 実際のメインウィンドウは AppDelegate で AppKit 直接生成して
        // SwiftUI WindowGroup の不確実な lifecycle 管理から逃れる。
        // 設定も自前の窓なので（SettingsWindowController）、この Scene はメニューを載せるためだけにある
        Settings { EmptyView() }
            .commands { TomadoCommands() }
    }
}

/// メインウィンドウとミニマル状態を AppKit で直接管理する AppDelegate (single source of truth)
@MainActor
final class TomadoAppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    static private(set) weak var shared: TomadoAppDelegate?

    /// ほかのどれよりも先に、以前の識別子で保存したデータを写しておく
    private let legacyData: Void = LegacyData.migrateIfNeeded()
    let pomodoroTimer = PomodoroTimer()
    let taskListViewModel = TaskListViewModel()
    let dayPlanner = DayPlanner()

    private(set) var mainWindow: NSWindow?
    private let minimalController = MinimalWindowController()
    private lazy var statusBar = StatusBarController(timer: pomodoroTimer, taskList: taskListViewModel)
    private var startSubscription: AnyCancellable?
    private let arrowKeys = ArrowKeyMonitor()

    /// ミニマルモードの真の状態。view は読み取り、変更は toggleMinimalMode() を通す
    @Published private(set) var isMinimalMode: Bool = false

    override init() {
        super.init()
        TomadoAppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = MenuTracking.shared  // 開閉の見張りを始める
        applyPresetDurationsOnFirstLaunch()
        // 計画がタスクを見始める前に、古いタスクへ作業時間を入れておく
        taskListViewModel.adoptWorkedSeconds(dayPlanner.workedSecondsByTask)
        dayPlanner.attach(timer: pomodoroTimer)
        dayPlanner.attach(taskList: taskListViewModel)
        pomodoroTimer.onPhaseChange = { [weak self] phase in
            guard let self else { return }
            PhaseNotifier.notify(
                entering: phase, taskTitle: self.taskListViewModel.currentTask?.title,
                isAwaitingReturn: self.pomodoroTimer.isAwaitingReturn)
        }

        // 通知の許可は、起動した途端ではなく、初めてタイマーを使うときに聞く
        startSubscription = pomodoroTimer.$isRunning.filter { $0 }.first().sink { _ in
            PhaseNotifier.preparePermissionForCalls()
        }
        dayPlanner.onCredit = { [weak self] taskId, seconds in
            self?.taskListViewModel.adjustWork(seconds: seconds, taskId: taskId)
        }
        AppTracker.shared.attach(planner: dayPlanner, taskList: taskListViewModel)

        // 初回タスク選択（前回選んでいたタスク、無ければ先頭）
        if let currentTask = taskListViewModel.currentTask {
            pomodoroTimer.setCurrentTask(currentTask)
        }
        // 起動時は必ず標準モード開始（前回ミニマルだったら復元はせず、安全側に倒す）
        isMinimalMode = false
        showMainWindow()
        applyStatusBar()
        GlobalShortcuts.shared.apply()
        arrowKeys.start()
        applyAutomation()
        UpdateChecker.shared.start()
        if LegacyData.outcome == .unreadable {
            askAboutUnreadableData()
        } else {
            WelcomeWindowController.shared.showOnFirstLaunch(hasTasks: !taskListViewModel.taskList.tasks.isEmpty)
        }
    }

    /// 以前のデータがあるのに読めなかったとき。黙って空の画面で始めると、消えたように見える
    private func askAboutUnreadableData() {
        let alert = NSAlert()
        alert.messageText = String(localized: "legacy.title")
        alert.informativeText = String(localized: "legacy.message")
        alert.addButton(withTitle: String(localized: "legacy.retry"))
        alert.addButton(withTitle: String(localized: "legacy.fresh"))
        guard alert.runModal() == .alertFirstButtonReturn else { return LegacyData.finish() }
        LegacyData.retryOnNextLaunch()
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func applyStatusBar() { statusBar.apply() }

    /// `tomado` コマンドと MCP の受け口を、設定に合わせて開け閉めする
    func applyAutomation() {
        let commands = AutomationCommands(timer: pomodoroTimer, taskList: taskListViewModel, planner: dayPlanner) {
            CommandHub.shared.toasts.send(String(localized: "toast.automation"))
        }
        AutomationServer.shared.apply { commands.handle($0) }
    }

    func toggleTimer() { pomodoroTimer.toggle() }

    func applicationWillTerminate(_ notification: Notification) {
        AppTracker.shared.finish()
        AutomationServer.shared.stop()
    }

    func isMinimalWindow(_ window: NSWindow) -> Bool { minimalController.owns(window) }

    /// いまの表示（標準かミニマル）のまま前に出す
    func bringToFront() {
        if isMinimalMode {
            applyMinimalMode()
        } else {
            showMainWindow()
        }
    }

    /// 初回起動時、タイマーの時間をフッターに出ているプリセット（既定は 🐇 Short Focus）に合わせる。
    /// 揃えないと 🐇 表示なのに 25:00 という食い違いが出る
    private func applyPresetDurationsOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "pomodoro_work_duration") == nil else { return }
        applyPresetDurations()
    }

    /// いま選んでいるプリセットの時間をタイマーに入れる
    func applyPresetDurations() {
        let defaults = UserDefaults.standard
        let preset = defaults.string(forKey: "timerPreset") ?? "shortFocus"
        func minutes(_ key: String, _ fallback: Int) -> Int {
            defaults.object(forKey: key) as? Int ?? fallback
        }
        let (work, breakMin, longBreak) = preset == "deepFocus"
            ? (minutes("deepFocusWork", 35), minutes("deepFocusBreak", 10), minutes("deepFocusLongBreak", 30))
            : (minutes("shortFocusWork", 12), minutes("shortFocusBreak", 3), minutes("shortFocusLongBreak", 15))

        pomodoroTimer.applyDurations(
            workMinutes: work,
            breakMinutes: breakMin,
            longBreakMinutes: longBreak,
            pomodorosUntilLongBreak: pomodoroTimer.pomodorosUntilLongBreak
        )
    }

    /// ミニマルモードを切替
    func toggleMinimalMode() {
        setMinimalMode(!isMinimalMode)
    }

    /// ミニマルモードを明示設定
    func setMinimalMode(_ minimal: Bool) {
        guard isMinimalMode != minimal else { return }
        isMinimalMode = minimal
        applyMinimalMode()
    }

    private func applyMinimalMode() {
        if isMinimalMode {
            minimalController.show(
                timer: pomodoroTimer,
                taskListVM: taskListViewModel,
                onExit: { [weak self] in
                    self?.setMinimalMode(false)
                }
            )
            hideMainWindow()
        } else {
            minimalController.hide()
            showMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool {
        // ミニマル時は親を隠すため最後のウィンドウが消えるが終了しない
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    /// メインウィンドウを表示（無ければ生成）
    func showMainWindow() {
        if let win = mainWindow {
            win.alphaValue = 1
            win.ignoresMouseEvents = false
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // 規定サイズ
        let defaultSize = NSSize(
            width: 360 + (isPlannerVisible ? DayPlannerPanel.width + 1 : 0), height: 600)
        let minSize = Self.mainContentMinSize(plannerVisible: isPlannerVisible)
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let initialFrame = NSRect(
            x: screen.midX - defaultSize.width / 2,
            y: screen.midY - defaultSize.height / 2,
            width: defaultSize.width,
            height: defaultSize.height
        )

        // .fullSizeContentView は外す（minSize 計算が複雑化するのを避ける）
        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Tomado"
        win.isReleasedWhenClosed = false

        let view = MainContentView(
            pomodoroTimer: pomodoroTimer,
            taskListViewModel: taskListViewModel,
            dayPlanner: dayPlanner
        )
        let host = NSHostingView(rootView: view)
        win.contentView = host

        // contentView をセットした後で minSize を設定（順序が重要）
        win.contentMinSize = minSize
        // frame minSize はタイトルバー込み
        let titleBarHeight = win.frame.height - (win.contentLayoutRect.height)
        win.minSize = NSSize(width: minSize.width, height: minSize.height + titleBarHeight)

        // close ボタンで終了させない
        MainWindowManager.shared.setupWindowDelegate(for: win)

        // autosave で復元
        win.setFrameAutosaveName("TomadoMain.v2")
        // 最小サイズを下回る復元結果（旧版の遺物など）だけ初期 frame に戻す。
        // 上限は設けない — ユーザーが広げたウィンドウを毎回畳んでしまうため
        if win.frame.width < minSize.width || win.frame.height < minSize.height {
            win.setFrame(initialFrame, display: false)
        }

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.mainWindow = win
        // 復元したフレームは前回の状態（パネル込みかどうか）のまま
        windowIncludesPlanner = isPlannerVisible
    }

    // MARK: - Day Planner Panel

    private var isPlannerVisible: Bool {
        UserDefaults.standard.bool(forKey: "plannerVisible")
    }

    /// 計画パネルを出している間は、その幅のぶん最小幅も広げる（一覧側が潰れないように）
    private static func mainContentMinSize(plannerVisible: Bool) -> NSSize {
        NSSize(width: 320 + (plannerVisible ? DayPlannerPanel.width + 1 : 0), height: 480)
    }

    /// ウィンドウの幅に、いま計画パネルのぶんが含まれているか。
    /// 伸び縮みを「今の幅 ± パネル幅」で決めると、同じ指示が重なったときに幅がずれていくので、これで二重適用を防ぐ
    private var windowIncludesPlanner = false
    /// 開いたときに実際に広げた幅。画面幅やフルスクリーンで広げきれなかったときに、閉じて縮めすぎないため
    private var plannerAddedWidth = DayPlannerPanel.width + 1

    /// 計画パネルの開閉に合わせてウィンドウを右へ広げる／縮める（一覧側の幅は変えない）
    func applyPlannerWidth(visible: Bool) {
        guard let win = mainWindow, visible != windowIncludesPlanner else { return }
        windowIncludesPlanner = visible
        // フルスクリーンでは幅を変えず、画面の中でパネルに場所を譲る
        guard !win.styleMask.contains(.fullScreen) else {
            plannerAddedWidth = 0
            return
        }
        let minSize = Self.mainContentMinSize(plannerVisible: visible)
        var frame = win.frame
        if visible {
            let limit = max(frame.width, win.screen?.visibleFrame.width ?? .infinity)
            frame.size.width = max(min(frame.width + DayPlannerPanel.width + 1, limit), minSize.width)
            plannerAddedWidth = frame.width - win.frame.width
        } else {
            frame.size.width = max(frame.width - plannerAddedWidth, minSize.width)
        }
        // 画面の右端からはみ出すなら左へずらす
        if let screen = win.screen?.visibleFrame, frame.maxX > screen.maxX {
            frame.origin.x = max(screen.minX, screen.maxX - frame.width)
        }
        win.contentMinSize = minSize
        let titleBarHeight = win.frame.height - win.contentLayoutRect.height
        win.minSize = NSSize(width: minSize.width, height: minSize.height + titleBarHeight)
        win.setFrame(frame, display: true, animate: true)
    }

    /// メインウィンドウを完全に隠す（手動 NSWindow なので orderOut で確実に消える）
    func hideMainWindow() {
        guard let win = mainWindow else { return }
        win.orderOut(nil)
    }
}
