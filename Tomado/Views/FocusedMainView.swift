import SwiftUI

// MARK: - Shared Formatting

/// タイマー表示まわりの共通整形（標準 / ミニマル / 休憩ロックの 3 画面で共有）
enum TomadoFormat {
    /// 残り時間。1 時間を超える休み（昼休みなど）も分で押し通す。
    /// H:MM:SS に伸ばすと巨大フォントの表示枠（ミニマル 220pt / 休憩ロックのリング）を割る
    static func timer(_ seconds: Int) -> String {
        let total = max(0, seconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// 24 時間表記の時刻。1 秒ごとに呼ばれる経路なので DateFormatter は作らない
    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// 時間割モードのフェーズ表示（「2限 3/6」「休み時間 → 3限 13:30」）
    static func timetablePhase(_ segment: TimetableSegment) -> String {
        switch segment.kind {
        case .work:
            return String(
                localized:
                    "timetable.work \(segment.periodIndex) \(segment.sessionIndex) \(segment.sessionsPerPeriod)"
            )
        case .shortBreak:
            return String(
                localized:
                    "timetable.break \(segment.periodIndex) \(segment.sessionIndex) \(segment.sessionsPerPeriod)"
            )
        case .longBreak:
            if let next = segment.nextPeriodIndex, let start = segment.nextPeriodStart {
                return String(localized: "timetable.recess \(next) \(clock(start))")
            }
            return String(localized: "timetable.dayEnd")
        }
    }

    /// 今の状態。止まっているときに「作業中」と出さない
    @MainActor
    static func phase(_ timer: PomodoroTimer) -> String {
        if timer.isAwaitingReturn { return String(localized: "phase.awaiting") }
        if let segment = timer.currentSegment {
            let label = timetablePhase(segment)
            return segment.kind == .work && !timer.isRunning
                ? String(localized: "phase.timetablePaused \(label)") : label
        }
        let cycle = min(timer.sessionPomodoros + 1, timer.pomodorosUntilLongBreak)
        let total = timer.pomodorosUntilLongBreak
        if !timer.isRunning && timer.isPhaseStarted { return String(localized: "phase.paused \(cycle) \(total)") }
        switch timer.currentPhase {
        case .work:
            return timer.isRunning
                ? String(localized: "phase.work \(cycle) \(total)")
                : String(localized: "phase.ready \(cycle) \(total)")
        // 休憩は、直前に終えた回の番号で数える
        case .break_: return String(localized: "phase.break \(timer.sessionPomodoros) \(total)")
        case .longBreak: return String(localized: "phase.longBreak")
        }
    }

    /// 現フェーズの進捗 (0...1)
    @MainActor
    static func phaseProgress(_ timer: PomodoroTimer) -> Double {
        let total = timer.phaseTotalSeconds
        guard total > 0 else { return 0 }
        return min(1, max(0, 1.0 - (Double(timer.remainingSeconds) / Double(total))))
    }
}

struct FocusedMainView: View {
    @ObservedObject var timer: PomodoroTimer
    @ObservedObject var taskListVM: TaskListViewModel
    // ここでは見張らない。実績は 10 秒ごとに増えるので、見張ると一覧やメニューまで描き直してしまう
    let planner: DayPlanner
    @State private var newTaskText = ""
    @State private var showClearCompletedConfirm = false
    @State private var showClearAllConfirm = false
    @State private var dropTargetId: String?  // サブタスク化用
    @State private var insertBeforeId: String?  // 割り込み挿入用
    @State private var activePriority: Priority = .medium  // 現在ハイライト中の優先度
    @State private var pressedButton: String?  // 押下中のボタンID
    @State private var toastMessage: String?  // トースト通知
    @State private var editingNotesTask: TodoTask?  // メモを編集中のタスク
    @State private var editingDueTask: TodoTask?  // 締切を選んでいるタスク
    @AppStorage("compactIdleTimer") private var compactIdleTimer = true  // 止まっている間はタイマーを小さくする
    @State private var pendingCompleteTaskId: String?  // サブタスク確認待ちの親タスクID
    @State private var pendingCompleteSubtaskCount: Int = 0
    @State private var showCompleteWithSubtasksConfirm: Bool = false
    @State private var celebrationTrigger: Int = 0  // 完了演出の再生カウンタ
    @State private var celebrationIsMilestone: Bool = false
    @State private var completingTaskIds: Set<String> = []  // 横線を引いて消える直前のタスク
    @State private var inlineEdit: InlineEdit?  // 行内編集（名前変更 / サブタスク追加）
    @State private var inlineText: String = ""
    @State private var pendingDeleteTaskId: String?  // サブタスクごと削除する確認待ちのタスクID
    @State private var pendingDeleteSubtaskCount: Int = 0
    @State private var showDeleteWithSubtasksConfirm: Bool = false
    @State private var pendingUncompleteTaskId: String?  // サブタスクも戻すか確認待ちのタスクID
    @State private var pendingUncompleteSubtaskCount: Int = 0
    @State private var showUncompleteWithSubtasksConfirm: Bool = false
    @AppStorage("sortState") private var sortState: SortState = .unsorted  // ソート状態
    @AppStorage("isTopmost") private var isTopmost: Bool = false  // 最前面固定
    @AppStorage("viewMode") private var viewMode: ViewMode = .separated  // 表示モード
    @AppStorage("timerPreset") private var timerPreset: TimerPreset = .shortFocus  // タイマープリセット
    @AppStorage("strictBreakMode") private var strictBreakMode: Bool = false  // 厳格な休憩モード
    @AppStorage("plannerVisible") private var plannerVisible: Bool = false  // 今日の計画パネル
    /// ウィンドウの最小幅にパネルのぶんを含めるか。開閉のアニメーション中は外しておく（togglePlanner 参照）
    @State private var reservesPlannerWidth: Bool = false
    /// 開閉の途中（予約した伸び縮みが済むまで）。この間の ⌘⇧D は受け付けない。
    /// 受け付けると、開く側と閉じる側の後処理が入れ違い、閉じているのにパネル込みの最小幅が残る
    @State private var isPlannerTransitioning: Bool = false
    /// 開閉の間だけ本体の幅を固定する。固定しないと、差し込んだ直後のパネルに幅を先に配るため、
    /// ウィンドウが伸びる前に本体が一瞬最小幅まで押し縮められる
    @State private var frozenMainWidth: CGFloat?
    @State private var breakLockSuppressedUntil: Date?  // 長押しスキップでロックを見送る区間の終わり
    @StateObject private var breakLockController = BreakLockWindowController()
    // タイマープリセット設定（カスタマイズ可能）
    @AppStorage("shortFocusWork") private var shortFocusWork: Int = 12
    @AppStorage("shortFocusBreak") private var shortFocusBreak: Int = 3
    @AppStorage("shortFocusLongBreak") private var shortFocusLongBreak: Int = 15
    @AppStorage("deepFocusWork") private var deepFocusWork: Int = 35
    @AppStorage("deepFocusBreak") private var deepFocusBreak: Int = 10
    @AppStorage("deepFocusLongBreak") private var deepFocusLongBreak: Int = 30
    @FocusState private var isInputFocused: Bool
    @FocusState private var isInlineFieldFocused: Bool

    /// 行の中で完結する編集。名前変更とサブタスク追加で同じ入力欄を使う
    enum InlineEdit: Equatable {
        case rename(taskId: String)
        case newSubtask(parentId: String)
    }

    enum SortState: String {
        case unsorted  // 灰色
        case descending  // 赤（高→低）
        case ascending  // 青（低→高）
        case due  // 締切の近い順
    }

    enum ViewMode: String {
        case separated   // 分離ビュー（未完了/完了で分ける）
        case hierarchy   // 階層ビュー（階層を維持）
    }

    enum TimerPreset: String {
        case shortFocus  // 12-3-15 (Short Focus Mode)
        case deepFocus   // 35-10-30 (Deep Focus Mode)

        var settings: (work: Int, shortBreak: Int, longBreak: Int) {
            switch self {
            case .shortFocus: return (12, 3, 15)
            case .deepFocus: return (35, 10, 30)
            }
        }
    }

    var body: some View {
        withTaskAlerts
            .overlay(alignment: .top) { toastOverlay }
            .animation(.easeInOut(duration: 0.2), value: toastMessage)
    }

    // 修飾子を 1 つの式に並べると、環境によっては型の判定が時間切れになる。役割ごとに分ける
    private var framedLayout: some View {
        HStack(spacing: 0) {
            standardLayout
                .frame(minWidth: frozenMainWidth ?? 320, maxWidth: frozenMainWidth ?? .infinity)
            if plannerVisible {
                DayPlannerPanel(planner: planner, taskListVM: taskListVM, onClose: togglePlanner)
            }
        }
        // ウィンドウの最小サイズはこの制約で決まる（Auto Layout の中身を持つウィンドウでは contentMinSize は効かない）。
        // パネル自身は最小幅 0 なので、開いている間はここでパネルのぶんを足す
        .frame(minWidth: 320 + (reservesPlannerWidth ? DayPlannerPanel.width + 1 : 0))
        .frame(minHeight: 480, maxHeight: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
        .animation(.easeInOut(duration: 0.25), value: timer.currentPhase)
    }

    private var withTimerEvents: some View {
        framedLayout
        .onAppear {
            reservesPlannerWidth = plannerVisible
            isInputFocused = true
            updateTimerTask()
            applyWindowLevel()
            updateBreakLock()
        }
        .onChange(of: taskListVM.currentTask?.id) { _, _ in
            updateTimerTask()
        }
        .onChange(of: taskListVM.taskList.tasks) { _, _ in
            updateTimerTask()
        }
        .onChange(of: timer.currentPhase) { _, _ in
            applyWindowLevel()
            updateBreakLock()
        }
        .onChange(of: strictBreakMode) { _, _ in
            applyWindowLevel()
            updateBreakLock()
        }
        .onChange(of: timer.currentSegment) { _, _ in
            // 見送りは「あの区間の残り」に対する約束。区間が変われば（時刻が進んでも
            // 粒度を変えても）失効させないと、別の休憩のロックまで抑えてしまう
            breakLockSuppressedUntil = nil
            applyWindowLevel()
            updateBreakLock()
        }
    }

    private var withCommandsAndSheets: some View {
        withTimerEvents
        .onReceive(CommandHub.shared.commands) { handle($0) }
        .onReceive(CommandHub.shared.toasts) { showToast($0) }
        .onChange(of: taskListVM.taskList.tasks.count) { _, _ in
            // 名前を変えている途中のタスクが取り消しで消えたら、入力欄も閉じる
            if case .rename(let id)? = inlineEdit, !taskListVM.taskList.tasks.contains(where: { $0.id == id }) {
                cancelInlineEdit()
            }
        }
        .onChange(of: inlineEdit) { _, edit in CommandHub.shared.isEditingRow = edit != nil }
        .sheet(item: $editingNotesTask) { task in
            NotesEditorView(
                title: task.title, text: task.notes ?? "",
                onSave: { notes in
                    taskListVM.setNotes(notes, forTaskId: task.id)
                    editingNotesTask = nil
                },
                onCancel: { editingNotesTask = nil })
        }
        .onChange(of: editingNotesTask == nil && editingDueTask == nil) { _, _ in updateBreakLock() }
        .background {
            // 1 つの画面に sheet を 2 つ重ねて付けないよう、別の土台に持たせる
            Color.clear.sheet(item: $editingDueTask) { task in
                DueDateSheet(
                    task: task,
                    onSave: { date in
                        setDue(date, for: task)
                        editingDueTask = nil
                    },
                    onCancel: { editingDueTask = nil })
            }
        }
    }

    private var withClearAlerts: some View {
        withCommandsAndSheets
        .alert(String(localized: "alert.clearCompleted.title"), isPresented: $showClearCompletedConfirm) {
            Button(String(localized: "button.cancel"), role: .cancel) {}
            Button(String(localized: "button.delete"), role: .destructive) {
                taskListVM.clearCompleted()
                showToast(String(localized: "toast.clearedCompleted"))
            }
        } message: {
            Text(String(localized: "alert.clearCompleted.message"))
        }
        .alert(String(localized: "alert.clearAll.title"), isPresented: $showClearAllConfirm) {
            Button(String(localized: "button.cancel"), role: .cancel) {}
            Button(String(localized: "button.delete"), role: .destructive) {
                taskListVM.clearAll()
                showToast(String(localized: "toast.clearedAll"))
            }
        } message: {
            Text(String(localized: "alert.clearAll.message"))
        }
    }

    private var withTaskAlerts: some View {
        withClearAlerts
        .alert(
            String(localized: "alert.completeWithSubtasks.title"),
            isPresented: $showCompleteWithSubtasksConfirm
        ) {
            Button(String(localized: "button.cancel"), role: .cancel) {
                pendingCompleteTaskId = nil
                pendingCompleteSubtaskCount = 0
            }
            Button(String(localized: "button.completeAll")) {
                if let id = pendingCompleteTaskId {
                    performComplete(taskId: id)
                }
                pendingCompleteTaskId = nil
                pendingCompleteSubtaskCount = 0
            }
            .keyboardShortcut(.defaultAction)
        } message: {
            Text(String(localized: "alert.completeWithSubtasks.message \(pendingCompleteSubtaskCount)"))
        }
        .alert(
            String(localized: "alert.deleteWithSubtasks.title"),
            isPresented: $showDeleteWithSubtasksConfirm
        ) {
            Button(String(localized: "button.cancel"), role: .cancel) {
                pendingDeleteTaskId = nil
                pendingDeleteSubtaskCount = 0
            }
            Button(String(localized: "button.delete"), role: .destructive) {
                if let id = pendingDeleteTaskId {
                    taskListVM.deleteTask(id: id)
                }
                pendingDeleteTaskId = nil
                pendingDeleteSubtaskCount = 0
            }
        } message: {
            Text(String(localized: "alert.deleteWithSubtasks.message \(pendingDeleteSubtaskCount)"))
        }
        .alert(
            String(localized: "alert.uncompleteWithSubtasks.title"),
            isPresented: $showUncompleteWithSubtasksConfirm
        ) {
            Button(String(localized: "button.uncompleteAll")) {
                if let id = pendingUncompleteTaskId {
                    taskListVM.uncompleteTask(id: id, includingSubtasks: true)
                }
                pendingUncompleteTaskId = nil
            }
            .keyboardShortcut(.defaultAction)
            Button(String(localized: "button.uncompleteOnlyThis")) {
                if let id = pendingUncompleteTaskId {
                    taskListVM.uncompleteTask(id: id, includingSubtasks: false)
                }
                pendingUncompleteTaskId = nil
            }
            Button(String(localized: "button.cancel"), role: .cancel) {
                pendingUncompleteTaskId = nil
            }
        } message: {
            Text(String(localized: "alert.uncompleteWithSubtasks.message \(pendingUncompleteSubtaskCount)"))
        }
    }

    @ViewBuilder private var toastOverlay: some View {
        if let message = toastMessage {
            Text(message)
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .cornerRadius(8)
                .shadow(radius: 4)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - Layouts

    /// タイマー帯の高さ。タスクの有無・タイトルの行数で動かさないため定数で固定する。
    /// タスクがあるときの内容（題名 2 行ぶんと「次にすること」の 1 行を含む）が収まる値。
    /// 中身はこの枠の中で上下中央に置かれる
    private static let timerBandHeight: CGFloat = 268
    /// 止まっている間の高さ。こちらも固定（変わるのは始める・止めるときだけ）
    private static let compactBandHeight: CGFloat = 116

    private var isTimerCompact: Bool {
        compactIdleTimer && !timer.isRunning && !timer.isAwaitingReturn && taskListVM.currentTask != nil
    }

    private var standardLayout: some View {
        VStack(spacing: 0) {
            inputSection
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            Divider()

            // タイマー帯は常に同じ高さ。伸縮させると最小高のときここが余白を食い尽くし、
            // 追加欄が titlebar に潜りフッターが枠外へ落ちる。
            // 伸びるのはタスク一覧だけにする
            Group {
                if let currentTask = taskListVM.currentTask {
                    if isTimerCompact {
                        compactTaskSection(currentTask)
                    } else {
                        currentTaskSection(currentTask)
                    }
                } else {
                    emptyStateView
                }
            }
            .frame(height: isTimerCompact ? Self.compactBandHeight : Self.timerBandHeight)
            .clipped()
            .animation(.easeInOut(duration: 0.2), value: isTimerCompact)
            .overlay {
                // 帯が低いときも、演出は同じ大きさで見せる
                CompletionBurstView(trigger: celebrationTrigger, isMilestone: celebrationIsMilestone)
                    .frame(height: 220)
            }
            .zIndex(1)

            // 今日の 15 分マス。高さは固定（提案の有無で一覧との境目を動かさない）
            DayStripView(planner: planner, taskListVM: taskListVM, onTogglePanel: togglePlanner)

            Divider()

            AppSessionsBar(planner: planner, taskListVM: taskListVM)

            taskListSection

            Divider()

            UpdateNotice()

            footerSection
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
    }

    /// 現フェーズの進捗 (0...1) - 標準モードのリングが使う
    private var phaseProgress: Double { TomadoFormat.phaseProgress(timer) }

    // MARK: - Commands

    /// メニューとショートカットからの操作。ミニマル表示の間はミニマル側が受け取る
    private func handle(_ command: AppCommand) {
        guard TomadoAppDelegate.shared?.isMinimalMode != true else { return }
        switch command {
        case .toggleTimer: toggleTimer()
        case .extend: extendWork()
        case .skip: skipPhase()
        case .reset: resetCycle()
        case .togglePreset: toggleTimerPreset()
        case .toggleTimetable: toggleTimetableMode()
        case .complete: completeCurrentTask()
        case .postpone: postponeCurrentTask()
        case .addToPlan: if let task = taskListVM.currentTask { addToPlan(task) }
        case .switchToPlanned: acceptPlanSuggestion()
        case .cycleSort: toggleSort()
        case .importTasks: performImport()
        case .exportTasks: performExport()
        case .clearCompleted:
            if taskListVM.taskList.tasks.contains(where: \.isCompleted) { showClearCompletedConfirm = true }
        case .clearAll:
            if !taskListVM.taskList.tasks.isEmpty { showClearAllConfirm = true }
        case .toggleViewMode: toggleViewMode()
        case .togglePlanner: togglePlanner()
        case .toggleTopmost: toggleTopmost()
        case .selectPrevious: taskListVM.selectNeighbor(offset: -1)
        case .selectNext: taskListVM.selectNeighbor(offset: 1)
        }
    }

    private func skipPhase() {
        // 時間割モードでは区切りは壁時計が決めるので飛ばせない
        guard !timer.isTimetableActive else { return }
        timer.skip()
        showToast(String(localized: "toast.skipped"))
    }

    private func extendWork() {
        guard timer.canExtend else { return NSSound.beep() }
        timer.extend()
        showToast(String(localized: "toast.extended"))
    }

    private func resetCycle() {
        let before = timer.snapshot()
        let canRestore = !timer.isTimetableActive && (before.isStarted || before.sessionPomodoros > 0)
        timer.resetCycle()
        if canRestore { taskListVM.registerUndo { [timer] in timer.restore(before) } }
        showToast(canRestore ? String(localized: "toast.resetUndoable") : String(localized: "toast.reset"))
    }

    private func addToPlan(_ task: TodoTask) {
        planner.showToday()
        guard let slot = planner.placeNext(taskId: task.id, title: task.title) else {
            return showToast(String(localized: "toast.planFull"))
        }
        showToast(String(localized: "toast.planned \(DayPlanFormat.time(slot: slot))"))
    }

    private func performExport() {
        guard !taskListVM.taskList.tasks.isEmpty else { return }
        taskListVM.exportToClipboard()
        showToast(String(localized: "toast.exported"))
    }

    // MARK: - Mode Toggles & Break Lock

    private func toggleMinimal() {
        // AppDelegate (single source of truth) に委譲
        TomadoAppDelegate.shared?.toggleMinimalMode()
    }

    /// 厳格な休憩で拘束してよい休憩か。
    /// 時間割モードの長い休み（昼休みなど）は「休憩」ではなく「休み時間」なので対象外
    private var isLockableBreak: Bool {
        guard timer.currentPhase != .work else { return false }
        if timer.isTimetableActive && timer.phaseTotalSeconds > Self.breakLockMaxSeconds {
            return false
        }
        return true
    }

    /// 厳格な休憩モード中は強制 topmost、それ以外はユーザー設定に従う
    private func applyWindowLevel() {
        guard let window = TomadoAppDelegate.shared?.mainWindow else { return }
        if strictBreakMode && isLockableBreak {
            window.level = .floating
        } else {
            window.level = isTopmost ? .floating : .normal
        }
    }

    /// 休憩フェーズに合わせてフルスクリーンロックウィンドウを表示/非表示
    private func updateBreakLock() {
        guard strictBreakMode && isLockableBreak else {
            breakLockController.hide()
            return
        }
        // 通話の最中に画面を覆うと、相手や資料が見えなくなる
        if MicrophoneMonitor.isQuietEnabled, MicrophoneMonitor.isInUse {
            breakLockController.hide()
            return
        }
        // 長押しスキップで見送ると決めた区間の間は出さない
        if let until = breakLockSuppressedUntil, until > Date() {
            breakLockController.hide()
            return
        }
        // シート表示中にロックを被せるとシートごと閉じ込めてしまうので、閉じるまで待つ
        guard editingNotesTask == nil, editingDueTask == nil else { return }
        breakLockController.show(timer: timer, taskListVM: taskListVM, onSkip: {
            // 時間割モードでは休憩を飛ばせない（壁時計が正）ので、ロックだけ下ろす
            if timer.isTimetableActive {
                breakLockSuppressedUntil = timer.currentSegment?.end
                breakLockController.hide()
            }
            showToast(String(localized: "toast.skipped"))
        })
    }

    /// これより長い休憩は「休み時間」とみなし、厳格な休憩の全画面ロックを掛けない
    private static let breakLockMaxSeconds = 20 * 60

    // MARK: - Input Section

    private var inputSection: some View {
        HStack(spacing: 8) {
            TextField(String(localized: "input.placeholder"), text: $newTaskText)
                .textFieldStyle(.plain)
                .font(.body)
                .focused($isInputFocused)
                .onSubmit {
                    // デフォルトはEnterで中優先度
                    addTask(priority: .medium)
                }
                .onKeyPress(.return, phases: .down) { event in
                    guard !newTaskText.isEmpty else { return .ignored }
                    // Shift+Enter = 低, Cmd+Enter = 高
                    if event.modifiers.contains(.shift) {
                        addTask(priority: .low)
                        return .handled
                    } else if event.modifiers.contains(.command) {
                        addTask(priority: .high)
                        return .handled
                    }
                    return .ignored  // 通常のEnterはonSubmitで処理
                }

            // 優先度ボタン
            ModifierKeyAwarePriorityButtons(
                activePriority: $activePriority,
                onAdd: { priority in addTask(priority: priority) },
                isDisabled: newTaskText.isEmpty,
                colorFor: colorFor
            )
        }
    }

    private func addTask(priority: Priority) {
        guard !newTaskText.isEmpty else { return }
        taskListVM.addTask(title: newTaskText, priority: priority)
        newTaskText = ""
        keepSorted()
    }

    // MARK: - Current Task Section

    private func currentTaskSection(_ task: TodoTask) -> some View {
        VStack(spacing: 10) {
            // タスク名 + 優先度
            HStack(spacing: 6) {
                Text(task.priority.symbol)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(colorFor(task.priority))
                Text(task.title)
                    .font(.system(size: 16, weight: .medium))
                    .strikethrough(completingTaskIds.contains(task.id))
            }
            .opacity(completingTaskIds.contains(task.id) ? 0.5 : 1)
            .multilineTextAlignment(.center)
            // 常に 2 行ぶん確保する。1 行タイトルと 2 行タイトルで帯の高さが変わると、
            // タスクを切り替えるたびにタイマーと一覧の境目が跳ねる
            .lineLimit(2)
            .frame(height: 42, alignment: .bottom)
            .padding(.horizontal, 20)

            resumeNote(task).frame(maxWidth: 260)

            // タイマー
            timerDisplay

            // コントロール
            controlButtons(task)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    /// 止まっている間の小さい帯。題名・残り時間・操作だけを並べ、一覧を広く見せる
    private func compactTaskSection(_ task: TodoTask) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(task.priority.symbol)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(colorFor(task.priority))
                Text(task.title)
                    .font(.system(size: 14, weight: .medium))
                    .strikethrough(completingTaskIds.contains(task.id))
                    .lineLimit(1)
                    .help(task.title)
                Spacer(minLength: 0)
            }
            .opacity(completingTaskIds.contains(task.id) ? 0.5 : 1)
            resumeNote(task)
            HStack(spacing: 10) {
                Ticking(clock: timer.countdown) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(formatTime(timer.remainingSeconds))
                            .font(.system(size: 24, weight: .light, design: .monospaced))
                            .foregroundColor(.primary.opacity(0.6))
                            .contentShape(Rectangle())
                            .onTapGesture { toggleTimer() }
                            .accessibilityLabel(timerAccessibilityLabel)
                            .accessibilityAddTraits(.isButton)
                        Text(TomadoFormat.phase(timer))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                controlButtons(task, size: 18, playSize: 34, spacing: 10)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
    }

    private func resumeNote(_ task: TodoTask) -> some View {
        ResumeNoteField(
            task: task, isWorking: timer.isRunning && timer.currentPhase == .work,
            onSave: { taskListVM.setNextStep($0, forTaskId: task.id) }
        )
        .id(task.id)
    }

    /// 区切りの前後だけ出す「あと 5 分」。いつでも使いたいときは ⌘E
    private var showsExtend: Bool {
        timer.canExtend && timer.isRunning && (timer.currentPhase != .work || timer.remainingSeconds <= 60)
    }

    /// 「12:00」だけだと時刻に聞こえるので、残り時間だと分かるように読み上げる
    private var timerAccessibilityLabel: String {
        String(localized: "timer.remaining \(timer.remainingSeconds / 60) \(timer.remainingSeconds % 60)")
    }

    private var timerDisplay: some View {
        Ticking(clock: timer.countdown) { timerDisplayContent }
    }

    private var timerDisplayContent: some View {
        VStack(spacing: 6) {
            Text(formatTime(timer.remainingSeconds))
                .font(.system(size: 52, weight: .ultraLight, design: .monospaced))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundColor(timer.isRunning ? .primary : .primary.opacity(0.55))
                // 長い休み時間 (66:40 など) でも桁を落とさない
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentShape(Rectangle())
                .onTapGesture { toggleTimer() }
                .accessibilityLabel(timerAccessibilityLabel)
                .accessibilityAddTraits(.isButton)

            HStack(spacing: 8) {
                Text(TomadoFormat.phase(timer))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(timer.isRunning || timer.isAwaitingReturn ? phaseColor : .secondary)
                    .textCase(.uppercase)
                    .tracking(1.2)
                if showsExtend {
                    Button(String(localized: "button.extend"), action: extendWork)
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .help(String(localized: "menu.extend"))
                }
            }
            // ボタンの有無で高さが動かないようにする
            .frame(height: 17)

            // 横棒プログレスバー
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 2)
                    Capsule()
                        .fill(phaseColor.opacity(0.7))
                        .frame(width: geo.size.width * phaseProgress, height: 2)
                        .animation(.linear(duration: 0.5), value: phaseProgress)
                }
            }
            .frame(height: 2)
            .frame(maxWidth: 180)
            .padding(.top, 2)
        }
    }

    private func controlButtons(
        _ task: TodoTask, size: CGFloat = 22, playSize: CGFloat = 44, spacing: CGFloat = 16
    ) -> some View {
        HStack(spacing: spacing) {
            // 後回しボタン
            controlButton(
                id: "postpone",
                icon: "arrow.uturn.down.circle",
                label: String(localized: "tooltip.postpone"),
                color: .orange,
                size: size,
                action: postponeCurrentTask
            )

            // 完了ボタン
            controlButton(
                id: "complete",
                icon: "checkmark.circle",
                label: String(localized: "tooltip.complete"),
                color: .green,
                size: size,
                action: completeCurrentTask
            )

            // 再生/停止ボタン
            controlButton(
                id: "play",
                icon: timer.isRunning ? "pause.circle.fill" : "play.circle.fill",
                label: String(localized: "tooltip.playPause"),
                color: phaseColor,
                size: playSize,
                action: toggleTimer
            )

            // スキップボタン
            controlButton(
                id: "skip",
                icon: "forward.circle",
                label: String(localized: "tooltip.skip"),
                color: .secondary,
                size: size,
                action: skipPhase
            )
            // 時間割モードでは区切りは壁時計が決めるので飛ばせない
            .disabled(timer.isTimetableActive)

            // リセットボタン
            controlButton(
                id: "reset",
                icon: "arrow.counterclockwise.circle",
                label: String(localized: "tooltip.reset"),
                color: .secondary,
                size: size,
                action: resetCycle
            )
        }
        .frame(maxWidth: .infinity)
    }

    private func controlButton(
        id: String,
        icon: String,
        label: String,
        color: Color,
        size: CGFloat = 22,
        action: @escaping () -> Void
    ) -> some View {
        let isPressed = pressedButton == id
        return Button(action: {
            flashButton(id)
            action()
        }) {
            Image(systemName: icon)
                .font(.system(size: size))
        }
        .buttonStyle(.plain)
        .foregroundColor(color)
        .scaleEffect(isPressed ? 1.2 : 1.0)
        .animation(.easeOut(duration: 0.1), value: isPressed)
        .help(label)
        .accessibilityLabel(label)
    }

    private func flashButton(_ id: String) {
        pressedButton = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            pressedButton = nil
        }
    }

    private func showToast(_ message: String) {
        toastMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    /// ソート中にタスクが増えたり階層が変わったりしても、選んだ並びを保つ
    private func keepSorted() {
        switch sortState {
        case .unsorted: break
        case .descending, .ascending: taskListVM.sort(ascending: sortState == .ascending)
        case .due: taskListVM.sortByDue()
        }
    }

    private func toggleSort() {
        switch sortState {
        case .unsorted: applySort(.descending)
        case .descending: applySort(.ascending)
        case .ascending: applySort(.due)
        case .due: applySort(.unsorted)
        }
    }

    private func applySort(_ state: SortState) {
        switch state {
        case .descending:
            taskListVM.sort(ascending: false)
            showToast(String(localized: "toast.sortDescending"))
        case .ascending:
            taskListVM.sort(ascending: true)
            showToast(String(localized: "toast.sortAscending"))
        case .due:
            taskListVM.sortByDue()
            showToast(String(localized: "toast.sortDue"))
        case .unsorted:
            // ソート前に控えた手動の並びに戻す
            taskListVM.restoreManualOrder()
            showToast(String(localized: "toast.sortUnsorted"))
        }
        sortState = state
    }

    private func toggleViewMode() {
        switch viewMode {
        case .separated:
            viewMode = .hierarchy
            showToast(String(localized: "toast.viewHierarchy"))
        case .hierarchy:
            viewMode = .separated
            showToast(String(localized: "toast.viewSeparated"))
        }
    }

    private func timerPresetButton() -> some View {
        let isPressed = pressedButton == "timerPreset"
        let (icon, color): (String, Color) = switch timerPreset {
        case .shortFocus: ("hare", .orange)
        case .deepFocus: ("tortoise", .purple)
        }

        return Button(action: {
            flashButton("timerPreset")
            toggleTimerPreset()
        }) {
            HStack(spacing: 4) {
                Image(systemName: icon).foregroundColor(color)
                Text(String(localized: "footer.minutes \(timerPreset == .shortFocus ? shortFocusWork : deepFocusWork)"))
                    .foregroundColor(.secondary)
            }
            .font(.caption)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isPressed ? 1.3 : 1.0)
        .animation(.easeOut(duration: 0.1), value: isPressed)
        .help(String(localized: "tooltip.timerPreset"))
        .accessibilityLabel(
            timerPreset == .shortFocus
                ? String(localized: "settings.shortFocus") : String(localized: "settings.deepFocus"))
    }

    private func toggleTimerPreset() {
        let isShort = timerPreset != .shortFocus
        timerPreset = isShort ? .shortFocus : .deepFocus
        let work = isShort ? shortFocusWork : deepFocusWork
        let applied = timer.applyDurations(
            workMinutes: work,
            breakMinutes: isShort ? shortFocusBreak : deepFocusBreak,
            longBreakMinutes: isShort ? shortFocusLongBreak : deepFocusLongBreak,
            pomodorosUntilLongBreak: timer.pomodorosUntilLongBreak
        )
        let name = isShort ? String(localized: "settings.shortFocus") : String(localized: "settings.deepFocus")
        // 走りかけの回は最後まで元の長さで走る（途中の集中を消さない）
        showToast(
            timer.isTimetableActive ? name
                : applied
                    ? String(localized: "toast.preset \(name) \(work)")
                    : String(localized: "toast.presetNext \(name) \(work)"))
    }

    private func toggleTimetableMode() {
        timer.timetableEnabled.toggle()
        breakLockSuppressedUntil = nil
        applyWindowLevel()
        updateBreakLock()
        showToast(
            timer.timetableEnabled
                ? String(localized: "toast.timetableOn")
                : String(localized: "toast.timetableOff")
        )
    }

    private func toggleTopmost() {
        isTopmost.toggle()
        applyWindowLevel()
        showToast(isTopmost ? String(localized: "toast.topmostOn") : String(localized: "toast.topmostOff"))
    }

    private func minimalToggleButton() -> some View {
        // このボタンは standard layout のフッターにしか存在しない（minimal 時はメインが隠れる）
        // ので、アイコンは常に「縮小 (compress)」固定で正しい
        let isPressed = pressedButton == "minimal"
        return Button(action: {
            flashButton("minimal")
            toggleMinimal()
        }) {
            Image(systemName: "rectangle.compress.vertical")
                .font(.caption)
        }
        .buttonStyle(.plain)
        .help(String(localized: "tooltip.minimal"))
        .accessibilityLabel(String(localized: "tooltip.minimal"))
        .foregroundColor(.secondary)
        .scaleEffect(isPressed ? 1.3 : 1.0)
        .animation(.easeOut(duration: 0.1), value: isPressed)
    }

    private func plannerToggleButton() -> some View {
        Button(action: togglePlanner) {
            HStack(spacing: 4) {
                Image(systemName: "calendar.day.timeline.left")
                Text(String(localized: "settings.planner.tab"))
            }
            .font(.caption)
            .foregroundColor(plannerVisible ? .accentColor : .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "planner.toggle"))
        .accessibilityLabel(String(localized: "planner.toggle"))
    }

    /// パネルは「右に引き出す」ように見せたいので、開くときと閉じるときで順番を変える。
    /// 最小幅（reservesPlannerWidth）も、伸び縮みの邪魔をしない側で切り替える
    private func togglePlanner() {
        guard !isPlannerTransitioning else { return }
        isPlannerTransitioning = true
        let contentWidth = TomadoAppDelegate.shared?.mainWindow?.contentLayoutRect.width
        if plannerVisible {
            // 閉じる: 先に最小幅からパネルのぶんを外し、それが反映されてから縮めてパネルを取り除く。
            // 外す前に縮めると、パネル込みの最小幅に引っかかって縮みきらない
            reservesPlannerWidth = false
            frozenMainWidth = contentWidth.map { max(320, $0 - DayPlannerPanel.width - 1) }
            DispatchQueue.main.async {
                TomadoAppDelegate.shared?.applyPlannerWidth(visible: false)
                plannerVisible = false
                frozenMainWidth = nil
                isPlannerTransitioning = false
            }
        } else {
            // 開く: 幅 0 のパネルを先に差し込み、ウィンドウが伸びたぶんだけ右から現れるようにする。
            // 先に伸ばすと、パネルが入るまでの間は本体が横に引き伸ばされてしまう。
            // 伸びきってから最小幅にパネルのぶんを足す（開いたまま畳めないように）
            frozenMainWidth = contentWidth
            plannerVisible = true
            DispatchQueue.main.async {
                TomadoAppDelegate.shared?.applyPlannerWidth(visible: true)
                reservesPlannerWidth = true
                frozenMainWidth = nil
                isPlannerTransitioning = false
            }
        }
    }

    /// 計画どおりのタスクへ切り替える（⌘J）
    private func acceptPlanSuggestion() {
        guard let suggestion = planner.suggestion(
            currentTaskId: taskListVM.currentTask?.id, tasks: taskListVM.taskList.tasks) else { return }
        taskListVM.selectTask(id: suggestion.task.id)
    }

    private func footerButton(
        id: String,
        icon: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        let isPressed = pressedButton == id
        return Button(action: {
            flashButton(id)
            action()
        }) {
            Image(systemName: icon)
                .font(.caption)
        }
        .buttonStyle(.plain)
        .foregroundColor(.secondary)
        .scaleEffect(isPressed ? 1.3 : 1.0)
        .animation(.easeOut(duration: 0.1), value: isPressed)
        .help(label)
        .accessibilityLabel(label)
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Text(String(localized: "empty.title"))
                .font(.headline)
                .foregroundColor(.secondary)
            Text(String(localized: "empty.message"))
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            // タスクが無くてもタイマーは操作できる（休憩を最後まで走らせられる）
            timerDisplay
            taskFreeControlButtons
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    /// タスクが無いときのタイマー操作（再生・スキップ・リセットのみ）
    private var taskFreeControlButtons: some View {
        HStack(spacing: 16) {
            controlButton(
                id: "play",
                icon: timer.isRunning ? "pause.circle.fill" : "play.circle.fill",
                label: String(localized: "tooltip.playPause"),
                color: phaseColor,
                size: 36,
                action: toggleTimer
            )

            controlButton(
                id: "skip",
                icon: "forward.circle",
                label: String(localized: "tooltip.skip"),
                color: .secondary,
                action: skipPhase
            )
            // 時間割モードでは区切りは壁時計が決めるので飛ばせない
            .disabled(timer.isTimetableActive)

            controlButton(
                id: "reset",
                icon: "arrow.counterclockwise.circle",
                label: String(localized: "tooltip.reset"),
                color: .secondary,
                action: resetCycle
            )
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Task List Section

    private var taskListSection: some View {
        Group {
            switch viewMode {
            case .separated:
                separatedTaskListView
            case .hierarchy:
                hierarchyTaskListView
            }
        }
    }

    /// ↑↓ や自動遷移で選んだタスクが見えるところまでスクロールする一覧
    private func followingScrollView<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let rows = content()
        return ScrollViewReader { proxy in
            ScrollView { rows }
                .onChange(of: taskListVM.currentTask?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
        }
    }

    /// 分離ビュー：未完了タスク → 完了タスク
    private var separatedTaskListView: some View {
        Group {
            let hierarchyTasks = taskListVM.tasksInHierarchyOrder()
            let completedTasks = taskListVM.taskList.tasks.filter { $0.isCompleted }
            let currentTaskId = taskListVM.currentTask?.id
            let ancestorIds = currentTaskId.map { taskListVM.getAncestorIds(for: $0) } ?? []
            let subtaskAnchorId = newSubtaskAnchorId(in: hierarchyTasks)
            let guides = treeGuides(for: hierarchyTasks, anchorId: subtaskAnchorId)

            if !hierarchyTasks.isEmpty || !completedTasks.isEmpty {
                followingScrollView {
                    // LazyVStack は行の高さ推定と実測がぶつかると再レイアウトが収束せず、
                    // 100% CPU で固まる。数十件のリストで遅延生成の利点はないので VStack にする
                    VStack(spacing: 0) {
                        // 階層順でタスクを表示（親→子）
                        ForEach(Array(hierarchyTasks.enumerated()), id: \.element.id) { _, task in
                            let isCurrent = task.id == currentTaskId
                            let ancestorIndex = ancestorIds.firstIndex(of: task.id)

                            StableRow(key: rowKey(
                                task, isCurrent: isCurrent, ancestorIndex: ancestorIndex, guide: guides[task.id],
                                newSubtaskGuide: task.id == subtaskAnchorId ? guides[Self.newSubtaskGuideId] : nil)
                            ) {
                            VStack(spacing: 0) {
                              VStack(spacing: 0) {
                                // 挿入ライン（ドロップターゲット）
                                insertLine(before: task)

                                // タスク行
                                taskRow(task, isCurrent: isCurrent)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(taskRowBackground(task, isCurrent: isCurrent))
                                    .overlay(alignment: .leading) { ancestorMark(ancestorIndex) }
                              }
                              .overlay { treeGuide(guides[task.id], isCompleted: false) }

                                // サブタスク追加の入力欄（対象サブツリーの末尾に出す）
                                newSubtaskRow(after: task.id, anchorId: subtaskAnchorId, guide: guides[Self.newSubtaskGuideId])
                            }
                            }
                            .equatable()
                        }

                        // 末尾ドロップゾーン（下端に落とすとルート化して最後尾へ）
                        if !hierarchyTasks.isEmpty {
                            trailingDropZone()
                        }

                        // 完了タスク
                        if !completedTasks.isEmpty {
                            Divider().padding(.vertical, 8)
                            ForEach(completedTasks, id: \.id) { task in
                                completedTaskRow(task)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .id("completed-\(task.id)")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else {
                // 固定高にすると最小高のときフッターを枠外へ押し出す。余白は伸縮させる
                Color.clear
            }
        }
    }

    /// 階層ビュー：完了/未完了を混合して階層を維持
    private var hierarchyTaskListView: some View {
        Group {
            let allTasksInHierarchy = taskListVM.allTasksInHierarchyOrder()
            let currentTaskId = taskListVM.currentTask?.id
            let ancestorIds = currentTaskId.map { taskListVM.getAncestorIds(for: $0) } ?? []
            let subtaskAnchorId = newSubtaskAnchorId(in: allTasksInHierarchy)
            let guides = treeGuides(for: allTasksInHierarchy, anchorId: subtaskAnchorId)

            if !allTasksInHierarchy.isEmpty {
                followingScrollView {
                    // LazyVStack は行の高さ推定と実測がぶつかると再レイアウトが収束せず、
                    // 100% CPU で固まる。数十件のリストで遅延生成の利点はないので VStack にする
                    VStack(spacing: 0) {
                        ForEach(Array(allTasksInHierarchy.enumerated()), id: \.element.id) { _, task in
                            let isCurrent = task.id == currentTaskId
                            let ancestorIndex = ancestorIds.firstIndex(of: task.id)

                            StableRow(key: rowKey(
                                task, isCurrent: isCurrent, ancestorIndex: ancestorIndex, guide: guides[task.id],
                                newSubtaskGuide: task.id == subtaskAnchorId ? guides[Self.newSubtaskGuideId] : nil)
                            ) {
                            VStack(spacing: 0) {
                              VStack(spacing: 0) {
                                if !task.isCompleted {
                                    insertLine(before: task)
                                }

                                if task.isCompleted {
                                    // 完了タスク（階層ビュー用：インデント維持）
                                    hierarchyCompletedTaskRow(task)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 4)
                                        .id("hierarchy-\(task.id)")
                                } else {
                                    // 未完了タスク
                                    taskRow(task, isCurrent: isCurrent)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(taskRowBackground(task, isCurrent: isCurrent))
                                        .overlay(alignment: .leading) { ancestorMark(ancestorIndex) }
                                }
                              }
                              .overlay { treeGuide(guides[task.id], isCompleted: task.isCompleted) }

                                // サブタスク追加の入力欄（対象サブツリーの末尾に出す）
                                newSubtaskRow(after: task.id, anchorId: subtaskAnchorId, guide: guides[Self.newSubtaskGuideId])
                            }
                            }
                            .equatable()
                        }

                        // 末尾ドロップゾーン（下端に落とすとルート化して最後尾へ）
                        if allTasksInHierarchy.contains(where: { !$0.isCompleted }) {
                            trailingDropZone()
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else {
                // 固定高にすると最小高のときフッターを枠外へ押し出す。余白は伸縮させる
                Color.clear
            }
        }
    }

    /// 行の見た目を決めるもの全部
    private struct RowKey: Equatable {
        let task: TodoTask
        let isCurrent: Bool
        let ancestorIndex: Int?
        let guide: [Bool]?
        let newSubtaskGuide: [Bool]?
        let edit: InlineEdit?
        let editText: String?
        let isCompleting: Bool
        let isDropTarget: Bool
        let isInsertTarget: Bool
        let phase: PomodoroTimer.Phase
        let day: Int  // 締切までの日数は、日付が変わると変わる
    }

    private func rowKey(
        _ task: TodoTask, isCurrent: Bool, ancestorIndex: Int?, guide: [Bool]?, newSubtaskGuide: [Bool]?
    ) -> RowKey {
        let isEditing = isRenaming(task.id) || newSubtaskGuide != nil
        return RowKey(
            task: task, isCurrent: isCurrent, ancestorIndex: ancestorIndex, guide: guide, newSubtaskGuide: newSubtaskGuide,
            edit: isEditing ? inlineEdit : nil, editText: isEditing ? inlineText : nil,
            isCompleting: completingTaskIds.contains(task.id), isDropTarget: dropTargetId == task.id,
            isInsertTarget: insertBeforeId == task.id, phase: timer.currentPhase,
            day: Calendar.current.component(.day, from: Date()))
    }

    /// 階層ビュー用の完了タスク行（インデント維持、打ち消し線）
    private func hierarchyCompletedTaskRow(_ task: TodoTask) -> some View {
        Group {
            if isRenaming(task.id) {
                inlineEditRow(indentLevel: task.indentLevel)
            } else {
                hierarchyCompletedTaskRowContent(task)
            }
        }
    }

    private func hierarchyCompletedTaskRowContent(_ task: TodoTask) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.caption)
                .frame(width: Self.markerWidth)
                .foregroundColor(.green.opacity(0.6))

            // ✓ は ▶ と同じ左端に置き、字下げは題名だけに掛ける（階層の線と重ねない）
            if task.indentLevel > 0 {
                Color.clear.frame(width: CGFloat(task.indentLevel) * Self.indentStep, height: 1)
            }

            Text(task.title)
                .font(.body)
                .strikethrough()
                .foregroundColor(.secondary.opacity(0.7))
                .lineLimit(1)

            Spacer()

            effortText(task)
        }
        .contextMenu {
            Button(String(localized: "button.rename")) { beginRename(task) }
            notesMenuItem(for: task)
            Divider()
            Button(String(localized: "button.uncomplete")) { requestUncomplete(task) }
            duplicateMenuItem(for: task)
            Button(String(localized: "button.delete"), role: .destructive) {
                requestDelete(taskId: task.id)
            }
        }
    }

    /// 挿入ライン（D&Dで割り込み挿入用）
    /// ドロップしたタスクは対象と同じ階層に揃うので、ルートの前に落とせばサブタスクは
    /// そのままルートへ引き上がる（＝D&Dだけで階層を上げ下げできる）
    private func insertLine(before task: TodoTask) -> some View {
        let isTargeted = insertBeforeId == task.id
        return Color.clear
            .frame(height: Self.insertLineHeight)  // 高さは常に一定
            .overlay {
                // 見た目だけ差し替える。overlay は親のレイアウトを動かさないので、
                // ドラッグ中に行が上下にずれて判定が発振することがない
                Rectangle()
                    .fill(isTargeted ? Color.accentColor : Color.clear)
                    .frame(height: 3)
            }
            .contentShape(Rectangle().size(width: Self.dropHitWidth, height: 12))  // タッチ領域は広めに
            .dropDestination(for: String.self) { droppedIds, _ in
                guard let droppedId = droppedIds.first, droppedId != task.id else { return false }
                taskListVM.moveTask(droppedId, before: task.id, newParentId: task.parentId)
                // サブタスクの並べ替えは優先度の並びに関わらない。ルートを自分で動かしたときだけ手動に戻す
                if task.isRoot { sortState = .unsorted }
                return true
            } isTargeted: { targeted in
                insertBeforeId = targeted ? task.id : nil
            }
    }

    /// リスト末尾のドロップゾーン（下端に落とす = ルート化して末尾へ）
    private func trailingDropZone() -> some View {
        let isTargeted = insertBeforeId == Self.trailingDropId
        return Color.clear
            .frame(height: Self.insertLineHeight)
            .overlay {
                Rectangle()
                    .fill(isTargeted ? Color.accentColor : Color.clear)
                    .frame(height: 3)
            }
            .contentShape(Rectangle().size(width: Self.dropHitWidth, height: 28))
            .dropDestination(for: String.self) { droppedIds, _ in
                guard let droppedId = droppedIds.first else { return false }
                taskListVM.moveTaskToEndAsRoot(droppedId)
                sortState = .unsorted
                return true
            } isTargeted: { targeted in
                insertBeforeId = targeted ? Self.trailingDropId : nil
            }
    }

    /// 末尾ドロップゾーンのハイライト用センチネル（実タスクIDと衝突しない）
    private static let trailingDropId = "__tomado.trailingDropZone__"

    /// 挿入ラインが占める高さ。ドロップ対象になっても変えない（変えるとレイアウトが発振する）
    private static let insertLineHeight: CGFloat = 2

    /// ドロップ判定を横いっぱいに広げるための幅。
    /// .infinity を入れるとヒットテストの矩形が無限大になり、レイアウト計算を壊すので有限値にする
    private static let dropHitWidth: CGFloat = 10_000

    /// タスク行の背景色を決定
    private func taskRowBackground(_ task: TodoTask, isCurrent: Bool) -> Color {
        if dropTargetId == task.id {
            return Color.accentColor.opacity(0.2)
        }
        if isCurrent {
            return phaseColor.opacity(0.15)
        }
        return Color.clear
    }

    /// 選択中のタスクの親をたどる細い線。面で塗ると、選択中の行と見分けがつかない
    @ViewBuilder
    private func ancestorMark(_ index: Int?) -> some View {
        if index != nil {
            Rectangle().fill(phaseColor.opacity(0.6)).frame(width: 2)
        }
    }

    /// 行の左端の幅。▶ や ✓ が入る。空でも確保しておき、選択でタスク名が横に動かないようにする
    private static let markerWidth: CGFloat = 12
    private static let indentStep: CGFloat = 14

    /// 左端の余白から題名までの距離（メモや入力欄を題名に揃える）
    private static func titleInset(level: Int) -> CGFloat {
        markerWidth + 6 + (level > 0 ? CGFloat(level) * indentStep + 6 : 0)
    }

    /// 完了した行の字下げ。題名の位置を未完了の行に揃える
    private static func completedInset(level: Int) -> CGFloat {
        titleInset(level: level) - titleInset(level: 0)
    }

    private func taskRow(_ task: TodoTask, isCurrent: Bool = false) -> some View {
        Group {
            if isRenaming(task.id) {
                inlineEditRow(indentLevel: task.indentLevel)
            } else {
                taskRowContent(task, isCurrent: isCurrent)
            }
        }
    }

    private func taskRowContent(_ task: TodoTask, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                // プレイマーク（現在のタスク）
                Image(systemName: "play.fill")
                    .font(.system(size: 10))
                    .foregroundColor(phaseColor)
                    .opacity(isCurrent ? 1 : 0)
                    .frame(width: Self.markerWidth)
                    .accessibilityHidden(!isCurrent)

                // インデント（線は行の外側で treeGuide が引く）
                if task.indentLevel > 0 {
                    Color.clear.frame(width: CGFloat(task.indentLevel) * Self.indentStep, height: 16)
                }

                // タスク名 + ノートマーカー
                Text(task.titleWithoutDue)
                    .font(task.isRoot ? .body : .callout)
                    .foregroundColor(task.isRoot || isCurrent ? .primary : .secondary)
                    .fontWeight(isCurrent ? .medium : .regular)
                    .strikethrough(completingTaskIds.contains(task.id))
                    .opacity(completingTaskIds.contains(task.id) ? 0.45 : 1)
                    .lineLimit(1)

                if task.notes != nil {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 8))
                        .foregroundColor(.secondary.opacity(0.5))
                }

                Spacer()

                effortText(task)
                if let due = task.due { DueLabel(due: due) }

                // ルートタスク：優先度セレクタ（右端）
                if task.isRoot {
                    prioritySelector(for: task)
                }
            }

            // ノート: タスク名の下に薄く 1 行表示（ホバーで全文ツールチップ）
            if let notes = task.notes, !notes.isEmpty {
                let firstLine = notes.components(separatedBy: "\n").first ?? notes
                Text(firstLine)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .help(notes)
                    .padding(.leading, Self.titleInset(level: task.indentLevel))
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .onTapGesture {
            // タップでそのタスクを選択（再生開始）
            taskListVM.selectTask(id: task.id)
        }
        .draggable(task.id) {
            Text(task.title)
                .padding(8)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(6)
        }
        .dropDestination(for: String.self) { droppedIds, _ in
            guard let droppedId = droppedIds.first,
                  droppedId != task.id else { return false }
            // タスク上にドロップ → サブタスク化
            taskListVM.makeSubtask(taskId: droppedId, parentId: task.id)
            keepSorted()
            return true
        } isTargeted: { isTargeted in
            dropTargetId = isTargeted ? task.id : nil
        }
        .contextMenu {
            Button(String(localized: "button.rename")) { beginRename(task) }
            dueMenu(for: task)
            notesMenuItem(for: task)
            Button(String(localized: "button.addSubtask")) { beginNewSubtask(under: task) }
            Button(String(localized: "menu.addToPlan")) { addToPlan(task) }
            duplicateMenuItem(for: task)
            Divider()
            if !task.isRoot {
                Button(String(localized: "button.makeIndependent")) {
                    taskListVM.makeRootTask(taskId: task.id)
                    keepSorted()
                }
                Divider()
            }
            Button(String(localized: "button.delete"), role: .destructive) { requestDelete(taskId: task.id) }
        }
    }

    /// 名前変更・サブタスク追加で共用する行内の入力欄。
    /// 行そのものを差し替えるので、元の行が持つタップ選択・ドラッグは編集中だけ外れる
    /// （クリックが文字選択に使える）
    private func inlineEditRow(indentLevel: Int, placeholder: String = "") -> some View {
        HStack(spacing: 6) {
            // 階層の位置を見失わないよう、インデントだけ元の行に揃える
            Color.clear.frame(width: Self.titleInset(level: indentLevel) - 12, height: 1)

            TextField(placeholder, text: $inlineText)
                .textFieldStyle(.plain)
                .font(indentLevel == 0 ? .body : .callout)
                .focused($isInlineFieldFocused)
                .onSubmit { commitInlineEdit() }
                .onExitCommand { cancelInlineEdit() }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(NSColor.textBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.accentColor, lineWidth: 1)
                )
        }
        .onAppear {
            // 挿入直後の行にフォーカスは乗らないことがあるので、1 サイクル待ってから当てる
            DispatchQueue.main.async { isInlineFieldFocused = true }
        }
        .onChange(of: isInlineFieldFocused) { _, focused in
            // 他所をクリックしたら Finder と同じく確定して閉じる（打った文字を捨てない）
            if !focused { commitInlineEdit() }
        }
    }

    /// サブタスク追加中の入力欄を、対象タスクのサブツリー末尾（＝新しい子が並ぶ位置）に置く
    @ViewBuilder
    private func newSubtaskRow(after rowId: String, anchorId: String?, guide: [Bool]?) -> some View {
        if case .newSubtask(let parentId)? = inlineEdit,
           rowId == anchorId,
           let parent = taskListVM.taskList.tasks.first(where: { $0.id == parentId }) {
            inlineEditRow(
                indentLevel: parent.indentLevel + 1,
                placeholder: String(localized: "input.newSubtask")
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .overlay { treeGuide(guide, isCompleted: false) }
        }
    }

    /// 各行の階層の線。追加中の入力欄も 1 行として数え、線が途中で切れないようにする
    private func treeGuides(for rows: [TodoTask], anchorId: String?) -> [String: [Bool]] {
        var ids = rows.map(\.id)
        var levels = rows.map(\.indentLevel)
        if case .newSubtask(let parentId)? = inlineEdit, let anchorId,
           let parent = rows.first(where: { $0.id == parentId }), let anchor = ids.firstIndex(of: anchorId) {
            ids.insert(Self.newSubtaskGuideId, at: anchor + 1)
            levels.insert(parent.indentLevel + 1, at: anchor + 1)
        }
        return Dictionary(zip(ids, TreeGuides.continuations(levels: levels)), uniquingKeysWith: { first, _ in first })
    }

    private static let newSubtaskGuideId = "__tomado.newSubtask__"

    /// 線は行の上端から下端まで引くので、隣の行とすき間なくつながる
    @ViewBuilder
    private func treeGuide(_ continues: [Bool]?, isCompleted: Bool) -> some View {
        if let continues {
            TreeGuides(
                continues: continues,
                titleY: isCompleted ? 12 : Self.insertLineHeight + 6 + 8,
                // 親の題名の書き出しのすぐ下
                leading: 12 + Self.markerWidth + 6 + 4, step: Self.indentStep)
        }
    }

    /// 入力欄を置く行 ID。表示順の配列で、対象タスクより深いインデントが続く間がサブツリー
    private func newSubtaskAnchorId(in rows: [TodoTask]) -> String? {
        guard case .newSubtask(let parentId)? = inlineEdit,
              let start = rows.firstIndex(where: { $0.id == parentId }) else { return nil }
        let baseLevel = rows[start].indentLevel
        var last = start
        var index = start + 1
        while index < rows.count, rows[index].indentLevel > baseLevel {
            last = index
            index += 1
        }
        return rows[last].id
    }

    /// 実績（作業した時間）
    @ViewBuilder
    private func effortText(_ task: TodoTask) -> some View {
        if let label = task.effortLabel {
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.secondary)
                .help(String(localized: "tooltip.effort"))
        }
    }

    /// 優先度セレクタ（3つの独立ボタン）
    private func prioritySelector(for task: TodoTask) -> some View {
        HStack(spacing: 2) {
            ForEach([Priority.low, .medium, .high], id: \.self) { priority in
                Button(action: { setPriority(task, priority) }) {
                    Text(priority.symbol)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(task.priority == priority ? colorFor(priority) : .secondary.opacity(0.3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "tooltip.priority \(priority.symbol)"))
                .accessibilityAddTraits(task.priority == priority ? .isSelected : [])
            }
        }
    }

    /// 優先度を設定（表示順は変えない）
    private func setPriority(_ task: TodoTask, _ priority: Priority) {
        taskListVM.setPriority(priority, forTaskId: task.id)
    }

    private func completedTaskRow(_ task: TodoTask) -> some View {
        Group {
            if isRenaming(task.id) {
                inlineEditRow(indentLevel: task.indentLevel)
            } else {
                completedTaskRowContent(task)
            }
        }
    }

    private func completedTaskRowContent(_ task: TodoTask) -> some View {
        // 祖先のタイトルと完了状態を取得（ルートから順に）
        let ancestorInfo: [(title: String, isCompleted: Bool)] = {
            let ancestorIds = taskListVM.getAncestorIds(for: task.id) // 近い順
            var info: [(String, Bool)] = []
            for ancestorId in ancestorIds.reversed() { // ルートから順に
                if let ancestor = taskListVM.taskList.tasks.first(where: { $0.id == ancestorId }) {
                    info.append((ancestor.title, ancestor.isCompleted))
                }
            }
            return info
        }()

        // 未完了の祖先が1つでもいれば、祖先チェーンを表示
        let hasIncompleteAncestor = ancestorInfo.contains { !$0.isCompleted }

        // 全ての祖先が完了している場合はインデント表示
        let showIndent = task.indentLevel > 0 && !hasIncompleteAncestor

        return HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.caption)
                .frame(width: Self.markerWidth)
                .foregroundColor(.green)

            // 未完了の祖先がある場合：全祖先を表示（完了済み祖先は打ち消し線）
            if hasIncompleteAncestor {
                ForEach(Array(ancestorInfo.enumerated()), id: \.offset) { _, info in
                    Text(info.title)
                        .font(.body)
                        .strikethrough(info.isCompleted)
                        .foregroundColor(.secondary.opacity(info.isCompleted ? 0.4 : 0.6))
                        .lineLimit(1)
                    Text(">")
                        .font(.caption)
                        .foregroundColor(.secondary.opacity(0.4))
                }
            }

            Text(task.title)
                .font(.body)
                .strikethrough()
                .foregroundColor(.secondary)
                .lineLimit(1)

            Spacer()

            effortText(task)
        }
        .padding(.leading, Self.completedInset(level: showIndent ? task.indentLevel : 0))
        .contextMenu {
            Button(String(localized: "button.rename")) { beginRename(task) }
            notesMenuItem(for: task)
            Divider()
            Button(String(localized: "button.uncomplete")) { requestUncomplete(task) }
            duplicateMenuItem(for: task)
            Button(String(localized: "button.delete"), role: .destructive) {
                requestDelete(taskId: task.id)
            }
        }
    }

    // MARK: - Footer Section

    private var footerSection: some View {
        HStack(spacing: 10) {
            let stats = taskListVM.taskList.stats
            Text("\(stats.completed)/\(stats.total)")
                .font(.caption)
                .foregroundColor(.secondary)
                .layoutPriority(1)
                .fixedSize()

            Spacer()

            // よく使うものだけ並べ、残りは「…」とメニューバーに置く
            timerPresetButton()
            plannerToggleButton()
            minimalToggleButton()
            moreMenuButton
            footerButton(id: "settings", icon: "gear", label: String(localized: "menu.settings")) {
                SettingsWindowController.shared.show()
            }
        }
    }

    /// クリップボードから取り込んで結果をトーストで返す（メニューとショートカットで共有）
    private func performImport() {
        let result = taskListVM.importFromClipboard()
        if result.added > 0 {
            keepSorted()
            showToast(
                result.skipped > 0
                    ? String(localized: "toast.importedWithSkipped \(result.added) \(result.skipped)")
                    : String(localized: "toast.imported \(result.added)")
            )
        } else if result.skipped > 0 {
            // 全部重複だったときに無反応だと「効いていない」ように見える
            showToast(String(localized: "toast.importedAllDuplicates \(result.skipped)"))
        }
    }

    /// overflow メニュー: ピン留め・I/O・破壊系をまとめる
    private var moreMenuButton: some View {
        Menu {
            Picker(selection: Binding(get: { sortState }, set: { applySort($0) })) {
                Text(String(localized: "menu.sort.manual")).tag(SortState.unsorted)
                Text(String(localized: "menu.sort.high")).tag(SortState.descending)
                Text(String(localized: "menu.sort.low")).tag(SortState.ascending)
                Text(String(localized: "menu.sort.due")).tag(SortState.due)
            } label: {
                Label(String(localized: "menu.sortBy"), systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)

            Toggle(isOn: Binding(get: { viewMode == .hierarchy }, set: { _ in toggleViewMode() })) {
                Label(String(localized: "menu.keepHierarchy"), systemImage: "list.bullet.indent")
            }
            Toggle(isOn: Binding(get: { timer.timetableEnabled }, set: { _ in toggleTimetableMode() })) {
                Label(String(localized: "settings.timetable.enabled"), systemImage: "calendar.badge.clock")
            }

            Divider()

            Button {
                toggleTopmost()
            } label: {
                Label(
                    isTopmost ? String(localized: "menu.unpin") : String(localized: "menu.pin"),
                    systemImage: isTopmost ? "pin.slash" : "pin"
                )
            }

            Divider()

            Button {
                QuickCaptureController.shared.show()
            } label: {
                Label(String(localized: "menu.quickCapture"), systemImage: "square.and.pencil")
            }
            Button {
                performImport()
            } label: {
                Label(String(localized: "menu.import"), systemImage: "square.and.arrow.down")
            }
            Button {
                performExport()
            } label: {
                Label(String(localized: "menu.export"), systemImage: "square.and.arrow.up")
            }
            .disabled(taskListVM.taskList.tasks.isEmpty)

            Divider()

            Button {
                ShortcutsWindowController.shared.show()
            } label: {
                Label(String(localized: "shortcuts.title"), systemImage: "keyboard")
            }

            Divider()

            Button(role: .destructive) {
                showClearCompletedConfirm = true
            } label: {
                Label(String(localized: "menu.clearCompleted"), systemImage: "checkmark.circle.badge.xmark")
            }
            .disabled(taskListVM.taskList.tasks.filter { $0.isCompleted }.isEmpty)

            Button(role: .destructive) {
                showClearAllConfirm = true
            } label: {
                Label(String(localized: "menu.clearAll"), systemImage: "trash")
            }
            .disabled(taskListVM.taskList.tasks.isEmpty)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 24)
        .help(String(localized: "tooltip.more"))
        .accessibilityLabel(String(localized: "tooltip.more"))
    }

    // MARK: - Helpers

    private func toggleTimer() {
        timer.toggle()
    }

    /// その行が名前変更中か
    private func isRenaming(_ taskId: String) -> Bool {
        if case .rename(let id)? = inlineEdit { return id == taskId }
        return false
    }

    /// 名前変更を開始する（右クリック → 名前を変更）
    private func beginRename(_ task: TodoTask) {
        commitInlineEdit()  // 別の行を編集中なら、打ちかけの内容を捨てずに確定してから移る
        inlineText = task.title
        inlineEdit = .rename(taskId: task.id)
    }

    /// サブタスク追加を開始する（右クリック → サブタスクを追加）
    private func beginNewSubtask(under task: TodoTask) {
        commitInlineEdit()
        inlineText = ""
        inlineEdit = .newSubtask(parentId: task.id)
    }

    /// 入力を確定して編集を閉じ、フォーカスを追加欄へ返す
    private func commitInlineEdit() {
        guard let edit = inlineEdit else { return }
        let text = inlineText
        inlineEdit = nil  // フォーカス喪失経由の再入を先に断つ
        inlineText = ""

        switch edit {
        case .rename(let taskId):
            taskListVM.renameTask(id: taskId, title: text)
        case .newSubtask(let parentId):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                taskListVM.addTask(title: trimmed, parentId: parentId)
            }
        }
        if sortState == .due { keepSorted() }
        isInputFocused = true
    }

    private func cancelInlineEdit() {
        inlineEdit = nil
        inlineText = ""
        isInputFocused = true
    }

    /// 未完了に戻す。完了済みのサブタスクがあれば、それも戻すか尋ねる
    private func requestUncomplete(_ task: TodoTask) {
        let count = taskListVM.completedSubtaskCount(for: task.id)
        guard count > 0 else {
            taskListVM.uncompleteTask(id: task.id)
            return
        }
        pendingUncompleteTaskId = task.id
        pendingUncompleteSubtaskCount = count
        showUncompleteWithSubtasksConfirm = true
    }

    private func dueMenu(for task: TodoTask) -> some View {
        Menu(String(localized: "due.menu")) {
            ForEach([(0, String(localized: "due.today")), (1, String(localized: "due.tomorrow")), (7, String(localized: "due.nextWeek"))], id: \.0) { days, label in
                Button(label) { setDue(Calendar.current.date(byAdding: .day, value: days, to: Date()), for: task) }
            }
            Button(String(localized: "due.pick")) { editingDueTask = task }
            if task.due != nil {
                Divider()
                Button(String(localized: "due.clear")) { setDue(nil, for: task) }
            }
        }
    }

    private func setDue(_ date: Date?, for task: TodoTask) {
        taskListVM.setDue(date, forTaskId: task.id)
        if sortState == .due { keepSorted() }
    }

    /// 右クリックメニューのメモ。まだ無ければ「追加」と出す
    private func notesMenuItem(for task: TodoTask) -> some View {
        Button(task.notes == nil ? String(localized: "button.addNotes") : String(localized: "button.editNotes")) {
            editingNotesTask = task
        }
    }

    /// 右クリックメニューの「複製」（サブタスクがあれば一緒に複製される）
    private func duplicateMenuItem(for task: TodoTask) -> some View {
        Button(String(localized: "button.duplicate")) {
            taskListVM.duplicateTask(id: task.id)
            showToast(String(localized: "toast.duplicated"))
        }
    }

    /// 削除を要求する。サブタスクを巻き添えにする場合だけ確認を挟む
    private func requestDelete(taskId: String) {
        let subtaskCount = taskListVM.subtaskCount(for: taskId)
        if subtaskCount > 0 {
            pendingDeleteTaskId = taskId
            pendingDeleteSubtaskCount = subtaskCount
            showDeleteWithSubtasksConfirm = true
        } else {
            taskListVM.deleteTask(id: taskId)
        }
    }

    private func completeCurrentTask() {
        guard let task = taskListVM.currentTask else { return }
        let count = taskListVM.incompleteSubtaskCount(for: task.id)
        if count > 0 {
            // 未完了サブタスクがある場合は確認モーダル
            pendingCompleteTaskId = task.id
            pendingCompleteSubtaskCount = count
            showCompleteWithSubtasksConfirm = true
        } else {
            performComplete(taskId: task.id)
        }
    }

    /// 実際にタスクを完了 + 演出 + 親（サブタスク全完了時）か次タスクへ遷移
    /// 横線を引いた姿を一拍見せてから一覧から消す。即座に消すと「片付けた」手応えが残らない
    private func performComplete(taskId: String) {
        guard completingTaskIds.isEmpty else { return }  // 横線を見せている間の連打は無視
        let subtaskIds = taskListVM.getSubtaskIds(for: taskId)
        let parentId = taskListVM.taskList.tasks.first(where: { $0.id == taskId })?.parentId
        // 親の未完了サブタスクが「これ＋これの未完了の子」だけなら、これで親の中身が片付く
        let isLastSubtask = parentId.map {
            taskListVM.incompleteSubtaskCount(for: $0) == 1 + taskListVM.incompleteSubtaskCount(for: taskId)
        } ?? false

        // 手応えは押した瞬間に返す（演出と音は待たせない）
        celebrate(milestone: !subtaskIds.isEmpty || isLastSubtask)
        withAnimation(.easeOut(duration: 0.2)) {
            completingTaskIds = Set([taskId] + subtaskIds)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.strikeThroughDelay) {
            withAnimation(.easeInOut(duration: 0.25)) {
                taskListVM.completeTask(id: taskId)
                completingTaskIds = []

                if taskListVM.focusParentIfSubtasksDone(for: taskId) != nil {
                    // 最後のサブタスク。親は閉じずに選び直し、仕上げるかどうかは本人に任せる
                    showToast(String(localized: "toast.subtasksDone"))
                } else {
                    showToast(String(localized: "toast.completed"))
                }

                // 次タスクへ自動遷移（集中状態の維持）
                if taskListVM.currentTaskId == nil {
                    taskListVM.advanceToNextTask(after: taskId)
                }
            }
        }
    }

    /// 完了したタスクに横線を引いたまま見せておく時間
    private static let strikeThroughDelay: TimeInterval = 0.5

    /// 完了の演出。区切りの大きい完了（サブタスクを持つタスク・最後のサブタスク）だけ紙吹雪にして、
    /// 毎回同じ派手さで慣れてしまわないようにする
    private func celebrate(milestone: Bool) {
        celebrationIsMilestone = milestone
        celebrationTrigger += 1
        CompletionBurstView.playSound(milestone: milestone, timer: timer)
    }

    private func postponeCurrentTask() {
        let moved = taskListVM.postponeCurrentTask()
        showToast(moved ? String(localized: "toast.postponed") : String(localized: "toast.nextTask"))
    }

    private func updateTimerTask() {
        if let task = taskListVM.currentTask {
            timer.setCurrentTask(task)
        } else {
            timer.setCurrentTask(nil)
            // 作業フェーズだけ停止する。休憩にタスクは要らないので走らせたままにする
            if timer.isRunning && timer.currentPhase == .work {
                timer.pause()
            }
        }
    }

    private func formatTime(_ seconds: Int) -> String { TomadoFormat.timer(seconds) }

    private var phaseColor: Color {
        switch timer.currentPhase {
        case .work: return .blue
        case .break_: return .green
        case .longBreak: return .purple
        }
    }

    private func colorFor(_ priority: Priority) -> Color {
        switch priority {
        case .low: return .gray
        case .medium: return .blue
        case .high: return .red
        }
    }
}

// MARK: - Modifier Key Aware Priority Buttons

struct ModifierKeyAwarePriorityButtons: View {
    @Binding var activePriority: Priority
    let onAdd: (Priority) -> Void
    let isDisabled: Bool
    let colorFor: (Priority) -> Color

    @StateObject private var monitor = ModifierKeyMonitor()

    var body: some View {
        HStack(spacing: 4) {
            priorityButton(.low, "!")
            priorityButton(.medium, "!!")
            priorityButton(.high, "!!!")
        }
        .onChange(of: monitor.currentPriority) { _, newValue in
            activePriority = newValue
        }
    }

    private func priorityButton(_ priority: Priority, _ label: String) -> some View {
        let isActive = priority == activePriority
        let key = switch priority {
        case .low: "⇧↩"
        case .medium: "↩"
        case .high: "⌘↩"
        }
        return Button(action: { onAdd(priority) }) {
            Text(label)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(isActive ? colorFor(priority) : colorFor(priority).opacity(0.4))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(isActive ? colorFor(priority).opacity(0.25) : colorFor(priority).opacity(0.08))
                .cornerRadius(4)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(String(localized: "tooltip.addPriority \(label) \(key)"))
        .accessibilityLabel(String(localized: "tooltip.addPriority \(label) \(key)"))
    }
}

/// 修飾キーを監視するクラス
class ModifierKeyMonitor: ObservableObject {
    @Published var currentPriority: Priority = .medium
    private var monitor: Any?

    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.updateFromModifiers(event.modifierFlags)
            return event
        }
    }

    deinit {
        if let monitor = monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func updateFromModifiers(_ flags: NSEvent.ModifierFlags) {
        DispatchQueue.main.async { [weak self] in
            if flags.contains(.command) {
                self?.currentPriority = .high
            } else if flags.contains(.shift) {
                self?.currentPriority = .low
            } else {
                self?.currentPriority = .medium
            }
        }
    }
}

// MARK: - Completion Burst

/// タスク完了の瞬間に一度だけ弾ける演出。trigger が変わるたびに最初から再生する
/// 通常はチェックと緑の粒が広がるだけ、区切りの完了では色とりどりの紙吹雪が落ちる
struct CompletionBurstView: View {
    let trigger: Int
    let isMilestone: Bool
    @State private var startedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var duration: TimeInterval { isMilestone ? 1.4 : 0.8 }
    private static let confettiColors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink]

    var body: some View {
        TimelineView(.animation(paused: startedAt == nil)) { context in
            Canvas { ctx, size in
                guard let startedAt else { return }
                let t = context.date.timeIntervalSince(startedAt) / duration
                guard t >= 0, t < 1 else { return }
                draw(in: &ctx, size: size, t: t)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            let start = Date()
            startedAt = start
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                // 再生中に次の完了が来ていたら、そちらの再生を止めない
                if startedAt == start { startedAt = nil }
            }
        }
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        // ミニマル窓のような小さい枠でも収まるよう、タイマー帯（約 240pt）を基準に縮める
        let k = min(1, min(size.width, size.height) / 220)
        let easeOut = 1 - pow(1 - t, 3)
        let fade = t < 0.6 ? 1 : 1 - (t - 0.6) / 0.4

        // 「視差効果を減らす」がオンなら、チェックが出て消えるだけにする
        if reduceMotion {
            var check = ctx
            check.opacity = fade
            let symbol = check.resolve(
                Text(Image(systemName: "checkmark.circle.fill"))
                    .font(.system(size: 44 * k))
                    .foregroundColor(.green))
            check.draw(symbol, at: center, anchor: .center)
            return
        }

        // 広がるリング
        let ringRadius = (24 + 56 * easeOut) * k
        ctx.stroke(
            Path(ellipseIn: CGRect(
                x: center.x - ringRadius, y: center.y - ringRadius,
                width: ringRadius * 2, height: ringRadius * 2)),
            with: .color(.green.opacity(0.5 * (1 - t))),
            lineWidth: 2
        )

        // 粒（決定的な擬似乱数で毎回同じ形に散らす）
        let count = isMilestone ? 40 : 14
        for i in 0..<count {
            let r1 = Self.noise(i, 1), r2 = Self.noise(i, 2)
            let angle = Double(i) / Double(count) * 2 * .pi + r1 * 0.5
            let reach = (isMilestone ? 120 : 70) * (0.6 + 0.4 * r2) * easeOut * k
            // 紙吹雪だけ重力で落とす
            let gravity = isMilestone ? 90 * t * t * k : 0
            let p = CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach + gravity)
            let color = isMilestone ? Self.confettiColors[i % Self.confettiColors.count] : .green
            if isMilestone {
                var piece = ctx
                piece.translateBy(x: p.x, y: p.y)
                piece.rotate(by: .radians(angle + t * 8 * (r1 - 0.5)))
                piece.scaleBy(x: k, y: k)
                piece.fill(Path(CGRect(x: -3, y: -1.5, width: 6, height: 3)), with: .color(color.opacity(fade)))
            } else {
                let d = 4 * (1 - t) * k
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)),
                         with: .color(color.opacity(0.8 * fade)))
            }
        }

        // 中央のチェック: 小さく出て一瞬大きくなり、落ち着いてから消える
        let pop = t < 0.25 ? 0.4 + 0.8 * (t / 0.25) : 1.2 - 0.2 * min(1, (t - 0.25) / 0.2)
        var check = ctx
        check.opacity = fade
        check.translateBy(x: center.x, y: center.y)
        check.scaleBy(x: pop * k, y: pop * k)
        let symbol = check.resolve(
            Text(Image(systemName: "checkmark.circle.fill"))
                .font(.system(size: 44))
                .foregroundColor(.green))
        check.draw(symbol, at: .zero, anchor: .center)
    }

    /// 完了音。タイマーのサウンド設定（オン/オフ・音量）に従う
    @MainActor
    static func playSound(milestone: Bool, timer: PomodoroTimer) {
        guard timer.canPlaySound, let sound = NSSound(named: milestone ? "Glass" : "Pop") else { return }
        sound.volume = Float(timer.soundVolume)
        sound.play()
    }

    private static func noise(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i * 127 + salt * 311)) * 43758.5453
        return x - floor(x)
    }
}

// MARK: - Hold To Skip Button

/// 長押しで発火するボタン（休憩中の摩擦用）
struct HoldToSkipButton: View {
    let holdSeconds: Double
    var icon = "forward.fill"
    var label = String(localized: "breakLock.holdToSkip")
    let action: () -> Void

    @State private var progress: Double = 0
    @State private var holdTask: Task<Void, Never>?
    @State private var isHolding = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.25), lineWidth: 2)
                .frame(width: 44, height: 44)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 44, height: 44)
                .rotationEffect(.degrees(-90))

            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(isHolding ? .accentColor : .secondary)
        }
        .scaleEffect(isHolding ? 1.08 : 1.0)
        .animation(.easeOut(duration: 0.1), value: isHolding)
        .help(label)
        .accessibilityLabel(label)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isHolding {
                        startHold()
                    }
                }
                .onEnded { _ in
                    cancelHold()
                }
        )
    }

    private func startHold() {
        isHolding = true
        let steps = 30
        let stepDuration = holdSeconds / Double(steps)
        let stepNanos = UInt64(stepDuration * 1_000_000_000)
        holdTask = Task { @MainActor in
            for i in 1...steps {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: stepNanos)
                if Task.isCancelled { return }
                withAnimation(.linear(duration: stepDuration)) {
                    progress = Double(i) / Double(steps)
                }
            }
            // 完了 — アクション発火
            action()
            withAnimation(.easeOut(duration: 0.2)) {
                progress = 0
                isHolding = false
            }
            holdTask = nil
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        withAnimation(.easeOut(duration: 0.2)) {
            progress = 0
            isHolding = false
        }
    }
}

/// 「戻ったら最初にすること」の 1 行。手を止めている間に書き、再開したらそのまま読める
struct ResumeNoteField: View {
    let task: TodoTask
    let isWorking: Bool
    var fontSize: CGFloat = 11
    let onSave: (String) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    /// 作業中で何も書いていなければ、場所だけ空けておく
    private var isBlank: Bool { isWorking && text.isEmpty && !isFocused }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 9))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "resume.placeholder"), text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: fontSize))
                .focused($isFocused)
                .onSubmit { isFocused = false }
                .onExitCommand {
                    text = task.nextStep ?? ""
                    isFocused = false
                }
                .help(text.isEmpty ? String(localized: "resume.help") : text)
            if !text.isEmpty {
                Button {
                    text = ""
                    onSave("")
                } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)).foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "resume.clear"))
            }
        }
        .padding(.horizontal, 7)
        .frame(height: fontSize + 7)
        .background(Color.primary.opacity(isFocused ? 0.09 : 0.05), in: RoundedRectangle(cornerRadius: 5))
        .opacity(isBlank ? 0 : 1)
        .disabled(isBlank)
        .accessibilityHidden(isBlank)
        .onAppear { text = task.nextStep ?? "" }
        .onChange(of: task.nextStep) { _, new in if !isFocused { text = new ?? "" } }
        .onChange(of: isFocused) { _, focused in if !focused { onSave(text) } }
        .onDisappear { if isFocused { onSave(text) } }
    }
}

// MARK: - Break Lock Window (Fullscreen)

/// 休憩中に全画面ロックウィンドウを管理するコントローラー
@MainActor
/// borderless な NSWindow は既定でキーウィンドウになれず、
/// SwiftUI の .keyboardShortcut が一切効かなくなるので明示的に許可する
final class KeyableBorderlessWindow: NSWindow {
    nonisolated override var canBecomeKey: Bool { true }
    nonisolated override var canBecomeMain: Bool { true }
}

@MainActor
final class BreakLockWindowController: ObservableObject {
    private var windows: [NSWindow] = []

    func show(timer: PomodoroTimer, taskListVM: TaskListViewModel, onSkip: @escaping () -> Void) {
        guard windows.isEmpty else { return }

        // 外部ディスプレイが空いていると、そちらで作業を続けられてしまうので全画面に出す
        let main = NSScreen.main
        for screen in NSScreen.screens {
            let lockWindow = KeyableBorderlessWindow(
                contentRect: screen.frame,
                styleMask: [.borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            lockWindow.isOpaque = false
            lockWindow.backgroundColor = .clear
            lockWindow.hasShadow = false
            lockWindow.level = .screenSaver
            lockWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            lockWindow.isMovable = false
            lockWindow.isReleasedWhenClosed = false
            lockWindow.setFrame(screen.frame, display: false)

            let host = NSHostingView(rootView: BreakLockView(
                timer: timer,
                taskListVM: taskListVM,
                onSkip: { [weak self] in
                    onSkip()
                    self?.hide()
                }
            ))
            host.frame = NSRect(origin: .zero, size: screen.frame.size)
            host.autoresizingMask = [.width, .height]
            lockWindow.contentView = host
            if screen == main {
                lockWindow.makeKeyAndOrderFront(nil)
            } else {
                lockWindow.orderFront(nil)
            }
            windows.append(lockWindow)
        }
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

/// 全画面ロックビュー
struct BreakLockView: View {
    @ObservedObject var timer: PomodoroTimer
    @ObservedObject var taskListVM: TaskListViewModel
    let onSkip: () -> Void

    @State private var pulse: Bool = false
    @State private var wellnessIndex: Int = 0
    @State private var wellnessTimer: Timer?

    private var phaseColor: Color {
        switch timer.currentPhase {
        case .work: return .blue
        case .break_: return .green
        case .longBreak: return .purple
        }
    }

    private var phaseLabel: String {
        if timer.currentPhase == .work { return "" }
        return TomadoFormat.phase(timer)
    }

    private var phaseProgress: Double { TomadoFormat.phaseProgress(timer) }

    /// 30秒ごとに切替わるウェルネスメッセージ
    private var wellnessMessages: [String] {
        [
            String(localized: "wellness.eyes"),
            String(localized: "wellness.stand"),
            String(localized: "wellness.shoulders"),
            String(localized: "wellness.hydrate"),
            String(localized: "wellness.breathe"),
        ]
    }

    private var currentWellness: String {
        let messages = wellnessMessages
        guard !messages.isEmpty else { return "" }
        return messages[wellnessIndex % messages.count]
    }

    private func formatTime(_ seconds: Int) -> String { TomadoFormat.timer(seconds) }

    var body: some View {
        ZStack {
            // 暗いバックドロップで集中を崩す
            Rectangle()
                .fill(.ultraThickMaterial)
                .ignoresSafeArea()

            // 休憩色のソフトグロー（息づくように脈動）
            RadialGradient(
                colors: [phaseColor.opacity(pulse ? 0.28 : 0.18), .clear],
                center: .center,
                startRadius: 0,
                endRadius: 700
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                // フェーズアイコン（脈動）
                Image(systemName: timer.currentPhase == .longBreak ? "moon.stars" : "leaf")
                    .font(.system(size: 44, weight: .ultraLight))
                    .foregroundColor(phaseColor.opacity(pulse ? 0.95 : 0.55))
                    .scaleEffect(pulse ? 1.04 : 1.0)

                // フェーズラベル
                Text(phaseLabel)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)
                    .tracking(2)

                // 進捗リング + 巨大タイマー
                ZStack {
                    Circle()
                        .stroke(phaseColor.opacity(0.12), lineWidth: 8)
                        .frame(width: 320, height: 320)

                    Ticking(clock: timer.countdown) {
                        Circle()
                            .trim(from: 0, to: phaseProgress)
                            .stroke(phaseColor.opacity(0.85),
                                    style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .frame(width: 320, height: 320)
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.5), value: phaseProgress)
                    }

                    Ticking(clock: timer.countdown) { Text(formatTime(timer.remainingSeconds)) }
                        .font(.system(size: 110, weight: .ultraLight, design: .monospaced))
                        .foregroundColor(.primary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        // 60 分超の休憩でもリングの内側に収める
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: 290)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if timer.isRunning { timer.pause() } else { timer.start() }
                        }
                }

                // ローテーションするウェルネスメッセージ
                Text(currentWellness)
                    .font(.system(size: 17, weight: .light))
                    .foregroundColor(.primary.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                    .padding(.horizontal, 24)
                    .id(wellnessIndex)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))

                // 主メッセージ
                Text(String(localized: "breakLock.message"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(.secondary.opacity(0.7))
                    .multilineTextAlignment(.center)

                // 画面が覆われる前に書く間は無いので、ここでも書けるようにする
                if let task = taskListVM.currentTask {
                    ResumeNoteField(
                        task: task, isWorking: false, fontSize: 15,
                        onSave: { taskListVM.setNextStep($0, forTaskId: task.id) }
                    )
                    .id(task.id)
                    .frame(width: 400)
                }

                // 長押しで延長・スキップ。厳格な休憩なので、どちらも一押しでは抜けられない
                HStack(spacing: 28) {
                    if timer.canExtend {
                        HoldToSkipButton(
                            holdSeconds: 1.5, icon: "goforward.5", label: String(localized: "breakLock.holdToExtend")
                        ) { timer.extend() }
                    }
                    HoldToSkipButton(holdSeconds: 1.5) {
                        timer.skip()
                        onSkip()
                    }
                }
                .padding(.top, 8)
            }
            .padding(60)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) {
                pulse.toggle()
            }
            // 30秒ごとにウェルネスメッセージを切替
            wellnessTimer?.invalidate()
            wellnessTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
                Task { @MainActor in
                    withAnimation(.easeInOut(duration: 0.6)) {
                        wellnessIndex += 1
                    }
                }
            }
        }
        .onDisappear {
            wellnessTimer?.invalidate()
            wellnessTimer = nil
        }
        // 背後への入力を完全にブロック
        .contentShape(Rectangle())
        .onTapGesture { /* 吸収 */ }
    }
}

// MARK: - Minimal Window (Borderless Child)

/// ミニマル表示用の独立 borderless 浮遊ウィンドウ
@MainActor
final class MinimalWindowController: ObservableObject {
    private var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private static let frameKey = "minimal_window_frame"

    func owns(_ candidate: NSWindow) -> Bool { candidate === window }
    static let fixedSize = NSSize(width: 220, height: 140)

    func show(timer: PomodoroTimer, taskListVM: TaskListViewModel, onExit: @escaping () -> Void) {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        // 固定サイズ、ユーザはリサイズ不可。位置だけ記憶
        let frame = NSRect(origin: savedOrigin() ?? defaultOrigin(), size: Self.fixedSize)

        let win = KeyableBorderlessWindow(
            contentRect: frame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        // 起動時の pin 状態を適用
        let pinned = UserDefaults.standard.object(forKey: "minimalIsPinned") as? Bool ?? true
        win.level = pinned ? .floating : .normal
        win.isMovable = true
        win.isMovableByWindowBackground = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        win.isReleasedWhenClosed = false
        win.acceptsMouseMovedEvents = true
        // borderless でもキーになれるように
        win.standardWindowButton(.closeButton)?.isHidden = true
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true

        let view = MinimalTimerView(
            timer: timer,
            taskListVM: taskListVM,
            onExit: onExit
        )
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        win.contentView = host

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // フレーム永続化
        let moveObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: win, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.persistFrame() }
        }
        let resizeObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: win, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.persistFrame() }
        }
        observers = [moveObs, resizeObs]

        self.window = win
    }

    func hide() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        window?.orderOut(nil)
        window = nil
    }

    private func persistFrame() {
        guard let frame = window?.frame else { return }
        // 位置のみ記憶（サイズは固定）
        let arr = [Double(frame.origin.x), Double(frame.origin.y)]
        UserDefaults.standard.set(arr, forKey: Self.frameKey)
    }

    private func savedOrigin() -> NSPoint? {
        guard let arr = UserDefaults.standard.array(forKey: Self.frameKey) as? [Double],
              arr.count >= 2 else { return nil }
        let point = NSPoint(x: arr[0], y: arr[1])
        // 画面内チェック
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let rect = NSRect(origin: point, size: Self.fixedSize)
        if !screen.intersects(rect) { return nil }
        return point
    }

    private func defaultOrigin() -> NSPoint {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // 画面右上に控えめに配置
        return NSPoint(
            x: screen.maxX - Self.fixedSize.width - 24,
            y: screen.maxY - Self.fixedSize.height - 24
        )
    }
}

/// ミニマルウィンドウのコンテンツビュー
struct MinimalTimerView: View {
    @ObservedObject var timer: PomodoroTimer
    @ObservedObject var taskListVM: TaskListViewModel
    let onExit: () -> Void

    @State private var hovering: Bool = false
    @State private var celebrationTrigger: Int = 0
    @State private var celebrationIsMilestone: Bool = false
    @AppStorage("minimalIsPinned") private var isPinned: Bool = true

    private var phaseColor: Color {
        switch timer.currentPhase {
        case .work: return .blue
        case .break_: return .green
        case .longBreak: return .purple
        }
    }

    private var phaseProgress: Double { TomadoFormat.phaseProgress(timer) }

    private var phaseLabel: String {
        TomadoFormat.phase(timer)
    }

    private func formatTime(_ seconds: Int) -> String { TomadoFormat.timer(seconds) }

    var body: some View {
        ZStack {
            // 角丸の背景 (window 自体が透明なので、ここで形を作る)
            RoundedRectangle(cornerRadius: 14)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(phaseColor.opacity(0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                )

            // メインコンテンツ
            VStack(spacing: 4) {
                Spacer(minLength: 6)

                // 巨大タイマー
                Ticking(clock: timer.countdown) { Text(formatTime(timer.remainingSeconds)) }
                    .font(.system(size: 52, weight: .ultraLight, design: .monospaced))
                    .foregroundColor(timer.isRunning ? .primary : .primary.opacity(0.5))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    // 固定 220pt のミニマル窓でも 66:40 を切り落とさない
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { toggleTimer() }

                // タスク名 (サブタスクなら直接の親も薄く prefix) or フェーズラベル
                Group {
                    if timer.currentPhase == .work, !timer.isAwaitingReturn, let task = taskListVM.currentTask {
                        HStack(spacing: 4) {
                            if let parent = directParentTitle(for: task) {
                                Text(parent)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary.opacity(0.4))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("▸")
                                    .font(.system(size: 9))
                                    .foregroundColor(.secondary.opacity(0.3))
                            }
                            Text(task.title)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text(phaseLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(phaseColor.opacity(0.85))
                            .textCase(.uppercase)
                            .tracking(1.2)
                    }
                }
                .padding(.horizontal, 12)

                Spacer(minLength: 6)

                // 底辺の極細プログレスバー
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 2)
                        Ticking(clock: timer.countdown) {
                            Capsule()
                                .fill(phaseColor.opacity(0.7))
                                .frame(width: geo.size.width * phaseProgress, height: 2)
                                .animation(.linear(duration: 0.5), value: phaseProgress)
                        }
                    }
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            // 右上のホバーコントロール (pin + exit)
            VStack {
                HStack(spacing: 4) {
                    Spacer()
                    // Pin トグル
                    Button(action: { togglePin() }) {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 8, weight: .medium))
                            .foregroundColor(isPinned ? .accentColor : .secondary)
                            .frame(width: 18, height: 18)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "tooltip.minimalPin"))
                    .accessibilityLabel(String(localized: "tooltip.minimalPin"))
                    .opacity(hovering ? 1.0 : 0)
                    .animation(.easeOut(duration: 0.15), value: hovering)

                    // Exit ボタン
                    Button(action: onExit) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 18, height: 18)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "tooltip.exitMinimal"))
                    .accessibilityLabel(String(localized: "tooltip.exitMinimal"))
                    .opacity(hovering ? 1.0 : 0)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                }
                Spacer()
            }
            .padding(6)

            CompletionBurstView(trigger: celebrationTrigger, isMilestone: celebrationIsMilestone)
        }
        .onHover { hovering = $0 }
        .onReceive(CommandHub.shared.commands) { handle($0) }
        .onAppear { applyPinState() }
        .onChange(of: isPinned) { _, _ in applyPinState() }
    }

    private func togglePin() {
        isPinned.toggle()
    }

    private func celebrate(milestone: Bool) {
        celebrationIsMilestone = milestone
        celebrationTrigger += 1
        CompletionBurstView.playSound(milestone: milestone, timer: timer)
    }

    private func applyPinState() {
        // ミニマルウィンドウの NSWindow を見つけて level を更新
        for win in NSApp.windows where win.styleMask.contains(.borderless) && win.contentView is NSHostingView<MinimalTimerView> {
            win.level = isPinned ? .floating : .normal
        }
    }

    private func toggleTimer() {
        timer.toggle()
    }

    /// 直接の親タスクのタイトル (なければ nil)
    private func directParentTitle(for task: TodoTask) -> String? {
        guard let parentId = task.parentId,
              let parent = taskListVM.taskList.tasks.first(where: { $0.id == parentId }) else {
            return nil
        }
        return parent.title
    }

    /// メニューとショートカットからの操作のうち、この小さな窓で意味のあるもの
    private func handle(_ command: AppCommand) {
        switch command {
        case .toggleTimer: toggleTimer()
        case .complete:
            // ミニマル時は集中保護のためモーダル無しでカスケード完了 + 自動遷移（間違えたら ⌘Z）
            guard let task = taskListVM.currentTask else { return }
            let hadSubtasks = taskListVM.subtaskCount(for: task.id) > 0
            taskListVM.completeTask(id: task.id)
            let backToParent = taskListVM.focusParentIfSubtasksDone(for: task.id) != nil
            celebrate(milestone: hadSubtasks || backToParent)
            if taskListVM.currentTaskId == nil {
                taskListVM.advanceToNextTask(after: task.id)
            }
        case .postpone: taskListVM.postponeCurrentTask()
        case .extend: timer.canExtend ? timer.extend() : NSSound.beep()
        case .skip: timer.skip()
        case .reset:
            let before = timer.snapshot()
            guard !timer.isTimetableActive else { return }
            timer.resetCycle()
            taskListVM.registerUndo { [timer] in timer.restore(before) }
        case .switchToPlanned:
            guard let planner = TomadoAppDelegate.shared?.dayPlanner,
                  let next = planner.suggestion(
                      currentTaskId: taskListVM.currentTask?.id, tasks: taskListVM.taskList.tasks)
            else { return }
            taskListVM.selectTask(id: next.task.id)
        default: NSSound.beep()  // 一覧や計画が要る操作は、標準表示に戻ってから
        }
    }
}
