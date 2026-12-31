import AVFoundation
import AppKit
import Foundation
import _Concurrency

@MainActor
public class PomodoroTimer: ObservableObject {

    // 介入記録の構造体
    public struct InterruptionRecord: Codable, Identifiable {
        public let id: String
        public let startTime: Date
        public let endTime: Date
        public let durationSeconds: Int
        public let interruptionType: String?  // 中断タイプ
        public let selectedAction: String?  // 選択された行動

        public init(
            id: String = UUID().uuidString, startTime: Date, endTime: Date, durationSeconds: Int,
            interruptionType: String? = nil, selectedAction: String? = nil
        ) {
            self.id = id
            self.startTime = startTime
            self.endTime = endTime
            self.durationSeconds = durationSeconds
            self.interruptionType = interruptionType
            self.selectedAction = selectedAction
        }
    }

    public enum Phase: String {
        case work = "work"
        case break_ = "break"
        case longBreak = "longBreak"

        var title: String {
            switch self {
            case .work: return "作業"
            case .break_: return "休憩"
            case .longBreak: return "長い休憩"
            }
        }
    }

    @Published public private(set) var currentPhase: Phase = .work
    /// 残り秒数の通知は countdown だけに流す（毎秒の変化で画面全体を描き直さない）
    public let countdown = SecondsClock()
    public private(set) var remainingSeconds: Int {
        get { countdown.seconds }
        set { if countdown.seconds != newValue { countdown.seconds = newValue } }
    }
    @Published public private(set) var isRunning = false
    @Published public private(set) var sessionPomodoros = 0
    @Published public private(set) var currentTask: TodoTask?
    @Published public var isInterruptionMode = false  // 雑務・介入モード
    @Published public private(set) var interruptionStartTime: Date?  // 介入開始時刻
    @Published public private(set) var interruptionRecords: [InterruptionRecord] = []  // 介入記録
    @Published public private(set) var currentInterruptionType: String?  // 現在の中断タイプ
    @Published public private(set) var currentInterruptionAction: String?  // 現在の中断行動

    // タスクごとの実作業時間追跡（雑務時間を除外）
    private var accumulatedWorkSecondsByTask: [String: Int] = [:]  // taskId -> 累積実作業秒数

    // 雑務・介入時間の累積（タイマー動作中のみ）
    private var accumulatedInterruptionSeconds: Int = 0  // タイマー動作中の雑務時間

    // タイムスタンプベースのタイマー追跡
    private var phaseStartTime: Date?  // 現在のフェーズ開始時刻
    private var pausedAt: Date?  // 一時停止時刻
    private var totalPausedDuration: TimeInterval = 0  // 累積一時停止時間

    // タスクごとの作業開始時刻と一時停止時間
    private var taskStartTime: Date?  // 現在のタスクの作業開始時刻
    private var taskPausedDuration: TimeInterval = 0  // 現在のタスクの一時停止時間

    @Published public var workDuration: Int {
        didSet {
            saveSettings()
        }
    }
    @Published public var breakDuration: Int {
        didSet {
            saveSettings()
        }
    }
    @Published public var longBreakDuration: Int {
        didSet {
            saveSettings()
        }
    }
    @Published public var pomodorosUntilLongBreak: Int {
        didSet {
            saveSettings()
        }
    }
    // MARK: 時間割モード（絶対時刻ベース）

    /// 時間割モード。ON の間、フェーズは「押した時刻」ではなく壁時計が決める
    @Published public var timetableEnabled: Bool = false {
        didSet {
            guard !isInitializing, oldValue != timetableEnabled else { return }
            saveSettings()
            refreshTimetable()
        }
    }
    /// 時限表
    @Published public var timetable: Timetable = .standard {
        didSet {
            guard !isInitializing, oldValue != timetable else { return }
            saveSettings()
            refreshTimetable()
        }
    }
    /// 🐢 側の「1 時限あたりのセッション数」。🐇 はこの 2 倍になる（Short×2 = Long）
    @Published public var timetableSessions: Int = 3 {
        didSet {
            guard !isInitializing, oldValue != timetableSessions else { return }
            saveSettings()
            refreshTimetable()
        }
    }
    /// 作業:休憩 の比（4 なら 4:1）
    @Published public var timetableRatio: Double = 4.0 {
        didSet {
            guard !isInitializing, oldValue != timetableRatio else { return }
            saveSettings()
            refreshTimetable()
        }
    }
    /// 時間割モードで現在いる区間。時間割の外（始業前・終業後）や OFF のときは nil
    @Published public private(set) var currentSegment: TimetableSegment?

    @Published public var soundEnabled: Bool = true {
        didSet {
            saveSettings()
        }
    }
    @Published public var completionSound: String = "Glass" {
        didSet {
            saveSettings()
        }
    }
    @Published public var separateStartEndSounds: Bool = false {
        didSet {
            saveSettings()
        }
    }
    @Published public var startSound: String = "Ping" {
        didSet {
            saveSettings()
        }
    }
    @Published public var soundVolume: Double = 1.0 {
        didSet {
            saveSettings()
        }
    }
    @Published public private(set) var availableSounds: [String] = []

    // MARK: 時計・スリープ・離席

    /// 時刻の取り出し口（テストで差し替える）。uptime はスリープ中に進まない時計
    struct Clock {
        var now: () -> Date = { Date() }
        var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        /// 最後にキーボードやマウスに触ってからの秒数
        var idleSeconds: () -> TimeInterval = {
            guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        }
    }
    var clock = Clock()

    /// 休憩が終わったが席に居ないので、戻るのを待っている
    @Published public private(set) var isAwaitingReturn = false
    private var returnWatcher: Timer?
    /// 「席に戻るまで次の作業を始めない」設定のキー（既定はオン）
    public static let waitForReturnKey = "waitForReturn"
    private var waitsForReturn: Bool {
        UserDefaults.standard.object(forKey: Self.waitForReturnKey) as? Bool ?? true
    }
    /// これだけ操作が無ければ離席とみなす
    private static let awayThreshold: TimeInterval = 60
    /// これより長いスリープのあとは、勝手に再開せず止めておく
    private static let longSleep: TimeInterval = 5 * 60

    /// 壁時計と uptime の差。スリープした分だけ広がる
    private var lastClockOffset: TimeInterval?
    /// 今回の tick で吸収したスリープの長さ
    private var absorbedSleep: TimeInterval = 0

    /// 走行中に長さの設定が変わったとき、今のフェーズだけ元の長さで走りきるための控え
    private var phaseDurationOverride: Int? {
        didSet { if phaseDurationOverride == nil { extendedSeconds = 0 } }
    }
    /// 今の作業フェーズを延ばした合計。1 🍅 の長さには含めない
    private var extendedSeconds = 0
    /// 直前に最後まで走りきった作業。休憩に入ってからでも、続きとして延ばせるように控える
    private var finishedWork: (duration: Int, extended: Int, pomodoros: Int)?
    /// 1 回で延ばす長さ
    public static let extensionSeconds = 5 * 60

    /// フェーズが自然に切り替わったとき（スキップや設定変更では呼ばない）
    var onPhaseChange: ((Phase) -> Void)?

    /// 今のフェーズを一度でも走らせたか（「開始前」と「一時停止」の区別）
    public var isPhaseStarted: Bool { phaseStartTime != nil }

    /// 今のフェーズの長さ（通常モード）
    private var currentPhaseDuration: Int { phaseDurationOverride ?? configuredDuration(of: currentPhase) }

    private func configuredDuration(of phase: Phase) -> Int {
        switch phase {
        case .work: return max(1, workDuration)
        case .break_: return max(1, breakDuration)
        case .longBreak: return max(1, longBreakDuration)
        }
    }

    private var timer: Timer?
    private var tickerInterval: TimeInterval = 0
    private var isInitializing = false
    private var audioPlayer: AVAudioPlayer?

    public init(
        workMinutes: Int = 25, breakMinutes: Int = 5, longBreakMinutes: Int = 15,
        pomodorosUntilLongBreak: Int = 4
    ) {
        isInitializing = true

        self.workDuration = workMinutes * 60
        self.breakDuration = breakMinutes * 60
        self.longBreakDuration = longBreakMinutes * 60
        self.pomodorosUntilLongBreak = pomodorosUntilLongBreak
        self.remainingSeconds = workMinutes * 60

        isInitializing = false

        // 保存された設定を読み込み
        loadSettings()

        // 利用可能なサウンドを取得
        loadAvailableSounds()

        // タイマー状態を復元
        loadTimerState()

        // 介入記録を復元
        loadInterruptionRecords()

        // アプリケーションの状態変化を監視
        setupApplicationObservers()

        // 時間割モードなら、起動直後から壁時計に合わせる
        refreshTimetable()
    }

    // MARK: - Timetable Mode

    /// 現在有効な時間割スケジュール（OFF・時限が空なら nil）
    public var schedule: TimetableSchedule? {
        guard timetableEnabled, !timetable.isEmpty else { return nil }
        return TimetableSchedule(
            timetable: timetable,
            sessionsPerPeriod: effectiveSessionsPerPeriod,
            workBreakRatio: timetableRatio
        )
    }

    /// 🐇 なら 2 倍、🐢 ならそのまま。プリセットは View 側の @AppStorage が正なのでここで読む
    public var effectiveSessionsPerPeriod: Int {
        let isFine = (UserDefaults.standard.string(forKey: "timerPreset") ?? "shortFocus")
            != "deepFocus"
        return max(1, isFine ? timetableSessions * 2 : timetableSessions)
    }

    /// 時間割が今この瞬間を支配しているか（始業前・終業後は false → 通常のポモドーロに戻る）
    public var isTimetableActive: Bool { currentSegment != nil }

    /// 現在フェーズの総尺（進捗バー用）。時間割モードでは区間ごとに変わる
    public var phaseTotalSeconds: Int {
        if let segment = currentSegment { return segment.totalSeconds }
        return currentPhaseDuration
    }

    /// 1 🍅 に相当する作業秒数。時間割モードでは時限から導かれる
    public var workSegmentSeconds: Int {
        if let segment = currentSegment, segment.workSeconds > 0 { return segment.workSeconds }
        return currentPhase == .work ? max(1, currentPhaseDuration - extendedSeconds) : max(1, workDuration)
    }

    /// 時間割の設定・プリセットが変わったときに、その場で壁時計へ合わせ直す。
    /// 既定では「引き直し」扱いでチャイムを鳴らさない
    public func refreshTimetable(announceFreshBoundary: Bool = false) {
        updateTickerState()
        absorbSleep()
        defer { absorbedSleep = 0 }

        guard timetableEnabled, let segment = schedule?.segment(at: clock.now()) else {
            if currentSegment != nil { leaveTimetableMode() }
            return
        }
        let now = clock.now()
        // 直前に越えたばかりの区切りなら、引き直しで飲み込まずに鳴らす
        let isFresh =
            announceFreshBoundary
            && now.timeIntervalSince(segment.start) < Self.freshBoundaryGrace
        applyTimetableSegment(segment, now: now, silent: !isFresh)
    }

    /// これ以内に始まった区間は「今まさに越えた区切り」として扱う
    private static let freshBoundaryGrace: TimeInterval = 15

    /// 壁時計から求めた区間を反映する。
    /// silent は「時刻が進んだのではなく設定を引き直しただけ」を意味する
    private func applyTimetableSegment(_ segment: TimetableSegment, now: Date, silent: Bool) {
        let previous = currentSegment
        // 開始時刻は Double 演算の結果なので、厳密比較だと 1 ULP の差を
        // 「区切りを越えた」と読んでしまう。秒より細かい差は同じ区間とみなす
        let crossedBoundary =
            previous == nil || previous!.kind != segment.kind
            || abs(previous!.start.timeIntervalSince(segment.start)) > 0.001

        if crossedBoundary {
            handleTimetableBoundary(from: previous, to: segment, now: now, silent: silent)
        }

        if currentSegment != segment { currentSegment = segment }
        if crossedBoundary { updateTickerState() }

        let phase: Phase
        switch segment.kind {
        case .work: phase = .work
        case .shortBreak: phase = .break_
        case .longBreak: phase = .longBreak
        }
        if currentPhase != phase { currentPhase = phase }

        remainingSeconds = max(0, Int(segment.end.timeIntervalSince(now).rounded(.up)))

        // 実作業時間の累積（一時停止中は伸ばさない）
        if isRunning {
            if isInterruptionMode {
                if let interruptionStart = interruptionStartTime {
                    accumulatedInterruptionSeconds = Int(now.timeIntervalSince(interruptionStart))
                }
            } else if phase == .work, let taskId = currentTask?.id, let taskStart = taskStartTime {
                accumulatedWorkSecondsByTask[taskId] = max(
                    0, Int(now.timeIntervalSince(taskStart) - taskPausedDuration))
            }
        }

        if crossedBoundary || remainingSeconds % 30 == 0 {
            saveTimerState()
        }
    }

    /// 区間の境目（＝チャイム）の処理
    private func handleTimetableBoundary(
        from previous: TimetableSegment?, to segment: TimetableSegment, now: Date, silent: Bool
    ) {
        // 直前が作業ブロックなら、そこまでの実績を確定させる
        // （currentPhase はまだ更新前なので、work のときだけ記録される）
        // 起動直後（previous == nil かつ停止中）は、前回セッションの積み残しを
        // リスナー登録前に取りこぼさないよう触らない
        if previous != nil || isRunning {
            closeOutWorkBlock(previous, now: now)
            recordAllAccumulatedProgress()
        }

        // 「押していなくてもチャイムは鳴る」— 時間割モードの一時停止は作業計上を止めるだけ。
        // 始業（時間割の外から 1 限へ）も区切りなので鳴らす
        if !silent {
            playBoundarySound(entering: segment.kind)
            let entering: Phase = segment.kind == .work ? .work : (segment.kind == .shortBreak ? .break_ : .longBreak)
            onPhaseChange?(entering)
        }

        // 表示用の「済んだセッション数」
        sessionPomodoros =
            segment.kind == .work
            ? max(0, segment.sessionIndex - 1)
            : min(segment.sessionIndex, segment.sessionsPerPeriod)

        // 通常モード用のタイムスタンプは、時間割モードでは参照されないが整合させておく
        phaseStartTime = segment.start
        totalPausedDuration = 0

        if segment.kind == .work, isRunning, currentTask != nil {
            // 時刻が進んで区切りに達したのなら区間の頭から数える（tick は最大 1 秒遅れて
            // 来るので、now を起点にすると 1 フェーズ働いても 1🍅 に届かない）。
            // 設定を引き直しただけのときは区間の途中に居るので、過去は遡らない
            // スリープ中に区切りを越えたときも、眠っていた間は作業に数えない
            taskStartTime = (silent || absorbedSleep > 0) ? now : segment.start
            taskPausedDuration = 0
        } else {
            taskStartTime = nil
            taskPausedDuration = 0
        }
    }

    /// 終わった作業ブロックを、その区間の終わりまでで締める。
    /// tick は workEnd を過ぎてから来るので、放っておくと最後の 1 秒が欠けて
    /// 1600/1600 のはずが 1599/1600 になり、🍅 の整数が永久に 1 つ遅れる
    private func closeOutWorkBlock(_ previous: TimetableSegment?, now: Date) {
        guard let previous, previous.kind == .work,
            isRunning, !isInterruptionMode,
            let taskId = currentTask?.id, let taskStart = taskStartTime
        else { return }

        let workedUntil = min(now, previous.end)
        let worked = workedUntil.timeIntervalSince(taskStart) - taskPausedDuration
        guard worked > 0 else { return }
        accumulatedWorkSecondsByTask[taskId] = max(
            accumulatedWorkSecondsByTask[taskId] ?? 0, Int(worked.rounded()))
    }

    /// 時間割の外へ出た（終業・時間割 OFF）。通常のポモドーロへ戻す
    private func leaveTimetableMode() {
        recordAllAccumulatedProgress()

        currentSegment = nil
        currentPhase = .work
        phaseDurationOverride = nil
        remainingSeconds = workDuration
        sessionPomodoros = 0
        phaseStartTime = isRunning ? clock.now() : nil
        totalPausedDuration = 0
        pausedAt = isRunning ? nil : clock.now()
        taskStartTime = (isRunning && currentTask != nil) ? clock.now() : nil
        taskPausedDuration = 0

        saveTimerState()
        updateTickerState()
    }

    /// 時間割モードでは停止中も 1 秒刻みが要る（壁時計を映し続けるため）。
    /// ただし時間割の外で止まっているだけのときは、始業を拾える粗さまで落とす
    private func updateTickerState() {
        guard isRunning || timetableEnabled else {
            timer?.invalidate()
            timer = nil
            tickerInterval = 0
            return
        }

        let desired: TimeInterval = (isRunning || currentSegment != nil) ? 1.0 : 5.0
        guard timer == nil || tickerInterval != desired else { return }

        timer?.invalidate()
        let ticker = Timer.scheduledTimer(withTimeInterval: desired, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.handleTick()
            }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
        tickerInterval = desired
    }

    // MARK: - Application State Observers

    /// アプリケーションの状態変化を監視するオブザーバーを設定
    private func setupApplicationObservers() {
        // アプリがアクティブになった時
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleAppDidBecomeActive()
            }
        }

        // アプリが非アクティブになった時
        NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleAppWillResignActive()
            }
        }
    }

    /// アプリがアクティブになった時の処理
    private func handleAppDidBecomeActive() {
        // 時間割モードは常に壁時計から引き直す（スリープ復帰でもズレない）。
        // アクティブ化が区切りと同じ瞬間に来ても、そのチャイムを飲み込まない
        if timetableEnabled {
            refreshTimetable(announceFreshBoundary: true)
            return
        }

        guard isRunning, phaseStartTime != nil else { return }
        handleTick()
    }

    /// スリープしていた時間を、作業にも経過にも数えないようにする。
    /// スリープ中は tick が来ないので、壁時計と uptime の差がどれだけ広がったかで測る
    /// （App Nap などで tick が遅れただけなら差は広がらず、作業として数え続ける）
    private func absorbSleep() {
        let offset = clock.now().timeIntervalSince1970 - clock.uptime()
        defer { lastClockOffset = offset }
        guard let last = lastClockOffset, isRunning else { return }
        let gap = offset - last
        guard gap > 2 else { return }
        absorbedSleep = gap

        // 休憩は眠っていても休憩なので、そのまま進める
        guard currentPhase == .work else { return }
        if taskStartTime != nil { taskPausedDuration += gap }
        if !isTimetableActive { totalPausedDuration += gap }
        if gap > Self.longSleep { pause() }
    }

    /// アプリが非アクティブになった時の処理
    private func handleAppWillResignActive() {
        // 現在の状態を保存
        if isRunning {
            saveTimerState()
        }
    }

    // MARK: - Settings Persistence

    private func saveSettings() {
        // 初期化中は保存しない
        guard !isInitializing else { return }

        UserDefaults.standard.set(workDuration, forKey: "pomodoro_work_duration")
        UserDefaults.standard.set(breakDuration, forKey: "pomodoro_break_duration")
        UserDefaults.standard.set(longBreakDuration, forKey: "pomodoro_long_break_duration")
        UserDefaults.standard.set(pomodorosUntilLongBreak, forKey: "pomodoro_cycle_count")
        UserDefaults.standard.set(soundEnabled, forKey: "pomodoro_sound_enabled")
        UserDefaults.standard.set(completionSound, forKey: "pomodoro_completion_sound")
        UserDefaults.standard.set(
            separateStartEndSounds, forKey: "pomodoro_separate_start_end_sounds")
        UserDefaults.standard.set(startSound, forKey: "pomodoro_start_sound")
        UserDefaults.standard.set(soundVolume, forKey: "pomodoro_sound_volume")

        UserDefaults.standard.set(timetableEnabled, forKey: "timetable_enabled")
        UserDefaults.standard.set(timetableSessions, forKey: "timetable_sessions")
        UserDefaults.standard.set(timetableRatio, forKey: "timetable_ratio")
        if let encoded = try? JSONEncoder().encode(timetable) {
            UserDefaults.standard.set(encoded, forKey: "timetable_periods")
        }
    }

    private func loadSettings() {
        isInitializing = true

        // 保存された設定があれば読み込み、なければデフォルト値を使用
        if UserDefaults.standard.object(forKey: "pomodoro_work_duration") != nil {
            workDuration = UserDefaults.standard.integer(forKey: "pomodoro_work_duration")
        }

        if UserDefaults.standard.object(forKey: "pomodoro_break_duration") != nil {
            breakDuration = UserDefaults.standard.integer(forKey: "pomodoro_break_duration")
        }

        if UserDefaults.standard.object(forKey: "pomodoro_long_break_duration") != nil {
            longBreakDuration = UserDefaults.standard.integer(
                forKey: "pomodoro_long_break_duration")
        }

        if UserDefaults.standard.object(forKey: "pomodoro_cycle_count") != nil {
            pomodorosUntilLongBreak = UserDefaults.standard.integer(forKey: "pomodoro_cycle_count")
        }

        if UserDefaults.standard.object(forKey: "pomodoro_sound_enabled") != nil {
            soundEnabled = UserDefaults.standard.bool(forKey: "pomodoro_sound_enabled")
        }

        if let sound = UserDefaults.standard.string(forKey: "pomodoro_completion_sound") {
            completionSound = sound
        }

        if UserDefaults.standard.object(forKey: "pomodoro_separate_start_end_sounds") != nil {
            separateStartEndSounds = UserDefaults.standard.bool(
                forKey: "pomodoro_separate_start_end_sounds")
        }

        if let sound = UserDefaults.standard.string(forKey: "pomodoro_start_sound") {
            startSound = sound
        }

        if UserDefaults.standard.object(forKey: "pomodoro_sound_volume") != nil {
            soundVolume = UserDefaults.standard.double(forKey: "pomodoro_sound_volume")
        }

        if UserDefaults.standard.object(forKey: "timetable_enabled") != nil {
            timetableEnabled = UserDefaults.standard.bool(forKey: "timetable_enabled")
        }

        if let stored = UserDefaults.standard.object(forKey: "timetable_sessions") as? Int,
            stored > 0
        {
            timetableSessions = stored
        }

        if let stored = UserDefaults.standard.object(forKey: "timetable_ratio") as? Double,
            stored > 0
        {
            timetableRatio = stored
        }

        if let data = UserDefaults.standard.data(forKey: "timetable_periods"),
            let decoded = try? JSONDecoder().decode(Timetable.self, from: data)
        {
            let clean = decoded.sanitized()
            if !clean.isEmpty { timetable = clean }
        }

        // 現在のフェーズに応じて remainingSeconds を更新
        switch currentPhase {
        case .work:
            remainingSeconds = workDuration
        case .break_:
            remainingSeconds = breakDuration
        case .longBreak:
            remainingSeconds = longBreakDuration
        }

        isInitializing = false
    }

    // MARK: - Timer State Persistence

    /// タイマーの現在状態を保存
    private func saveTimerState() {
        // 時間割モードのフェーズは壁時計から毎回引き直せるので保存しない。
        // 書き込むと、時間割の外（夜など）で再起動したときに
        // 「休み時間の残り 20:00」のような時間割由来の値を通常モードが拾ってしまう
        guard !isTimetableActive else {
            saveAccumulatedWorkTime()
            return
        }

        UserDefaults.standard.set(remainingSeconds, forKey: "pomodoro_remaining_seconds")
        UserDefaults.standard.set(currentPhase.rawValue, forKey: "pomodoro_current_phase")
        UserDefaults.standard.set(sessionPomodoros, forKey: "pomodoro_session_count")

        // タイムスタンプを保存
        if let startTime = phaseStartTime {
            UserDefaults.standard.set(
                startTime.timeIntervalSince1970, forKey: "pomodoro_phase_start_time")
        } else {
            UserDefaults.standard.removeObject(forKey: "pomodoro_phase_start_time")
        }

        UserDefaults.standard.set(totalPausedDuration, forKey: "pomodoro_total_paused_duration")
        UserDefaults.standard.set(phaseDurationOverride, forKey: "pomodoro_phase_duration_override")
        UserDefaults.standard.set(extendedSeconds, forKey: "pomodoro_extended_seconds")

        // pausedAt を永続化（再起動後も「アプリを閉じていた時間 = 一時停止時間」として扱える）
        if let pausedAt = pausedAt {
            UserDefaults.standard.set(
                pausedAt.timeIntervalSince1970, forKey: "pomodoro_paused_at")
        } else {
            UserDefaults.standard.removeObject(forKey: "pomodoro_paused_at")
        }

        // 累積作業時間を保存
        saveAccumulatedWorkTime()
    }

    /// 累積作業時間を保存
    private func saveAccumulatedWorkTime() {
        if let encoded = try? JSONEncoder().encode(accumulatedWorkSecondsByTask) {
            UserDefaults.standard.set(encoded, forKey: "pomodoro_accumulated_work_time")
        }
    }

    /// 累積作業時間を読み込み
    private func loadAccumulatedWorkTime() {
        if let data = UserDefaults.standard.data(forKey: "pomodoro_accumulated_work_time"),
            let decoded = try? JSONDecoder().decode([String: Int].self, from: data)
        {
            accumulatedWorkSecondsByTask = decoded
        }
    }

    /// タイマーの状態を復元
    private func loadTimerState() {
        if UserDefaults.standard.object(forKey: "pomodoro_remaining_seconds") != nil {
            remainingSeconds = UserDefaults.standard.integer(forKey: "pomodoro_remaining_seconds")
        }

        if let phaseRawValue = UserDefaults.standard.object(forKey: "pomodoro_current_phase")
            as? String,
            let savedPhase = Phase(rawValue: phaseRawValue)
        {
            currentPhase = savedPhase
        }

        if UserDefaults.standard.object(forKey: "pomodoro_session_count") != nil {
            sessionPomodoros = UserDefaults.standard.integer(forKey: "pomodoro_session_count")
        }

        // タイムスタンプを復元
        if let startTimeInterval = UserDefaults.standard.object(forKey: "pomodoro_phase_start_time")
            as? TimeInterval
        {
            phaseStartTime = Date(timeIntervalSince1970: startTimeInterval)
        }

        if UserDefaults.standard.object(forKey: "pomodoro_total_paused_duration") != nil {
            totalPausedDuration = UserDefaults.standard.double(
                forKey: "pomodoro_total_paused_duration")
        }

        phaseDurationOverride = UserDefaults.standard.object(
            forKey: "pomodoro_phase_duration_override") as? Int
        if phaseDurationOverride != nil {
            extendedSeconds = UserDefaults.standard.integer(forKey: "pomodoro_extended_seconds")
        }

        // pausedAt を復元（再起動後の resume で正しく経過時間を補正できる）
        if let pausedAtInterval = UserDefaults.standard.object(forKey: "pomodoro_paused_at") as? TimeInterval {
            pausedAt = Date(timeIntervalSince1970: pausedAtInterval)
        }

        // 累積作業時間を復元
        loadAccumulatedWorkTime()

        // 安全のため、復元時は常にタイマーを停止状態にする
        isRunning = false

        // 復元後の整合性チェック: phaseStartTime があるが remainingSeconds が phaseDuration を
        // 既に超えるほど経過しているなら、タイマーをクリーンな停止状態に戻す
        // （つまり次の start() でフェーズ完了になる事故を防ぐ）
        sanitizeRestoredState()
    }

    /// 復元したタイマー状態が現実的かを確認、不整合なら安全な停止状態に戻す
    private func sanitizeRestoredState() {
        guard let startTime = phaseStartTime else { return }
        let phaseDur = currentPhaseDuration
        // pausedAt 以降は一時停止扱い (実質 totalPausedDuration を増やしたのと同等)
        // 経過時間 = (pausedAt があれば pausedAt まで) - phaseStartTime - totalPausedDuration
        let endReference: Date = pausedAt ?? clock.now()
        let elapsed = endReference.timeIntervalSince(startTime) - totalPausedDuration
        // remainingSeconds が現実から大きく乖離している場合は phaseStartTime をリセット
        let computedRemaining = max(0, phaseDur - Int(elapsed))
        if abs(computedRemaining - remainingSeconds) > 5 {
            // 不整合 → remainingSeconds を信頼してフェーズタイムスタンプをリセット
            phaseStartTime = nil
            totalPausedDuration = 0
            pausedAt = nil
        }
    }

    // MARK: - Static Settings Access

    /// 設定されたポモドーロ作業時間（秒）を取得（インスタンス不要）
    public static var defaultWorkDuration: Int {
        return UserDefaults.standard.object(forKey: "pomodoro_work_duration") != nil
            ? UserDefaults.standard.integer(forKey: "pomodoro_work_duration") : 25 * 60
    }

    /// 設定された休憩時間（秒）を取得（インスタンス不要）
    public static var defaultBreakDuration: Int {
        return UserDefaults.standard.object(forKey: "pomodoro_break_duration") != nil
            ? UserDefaults.standard.integer(forKey: "pomodoro_break_duration") : 5 * 60
    }

    /// 設定された長い休憩時間（秒）を取得（インスタンス不要）
    public static var defaultLongBreakDuration: Int {
        return UserDefaults.standard.object(forKey: "pomodoro_long_break_duration") != nil
            ? UserDefaults.standard.integer(forKey: "pomodoro_long_break_duration") : 15 * 60
    }

    /// 設定された長い休憩までのポモドーロ数を取得（インスタンス不要）
    public static var defaultPomodorosUntilLongBreak: Int {
        return UserDefaults.standard.object(forKey: "pomodoro_cycle_count") != nil
            ? UserDefaults.standard.integer(forKey: "pomodoro_cycle_count") : 4
    }

    /// 作業・休憩の長さを変える。走りかけのフェーズは元の長さのまま続け、次のフェーズから新しい長さにする
    /// - Returns: すぐ反映できたら true（走りかけなら false）
    @discardableResult
    public func applyDurations(
        workMinutes: Int, breakMinutes: Int, longBreakMinutes: Int, pomodorosUntilLongBreak: Int
    ) -> Bool {
        let isMidPhase = !isTimetableActive && phaseStartTime != nil
        if isMidPhase, phaseDurationOverride == nil {
            phaseDurationOverride = currentPhaseDuration
        }
        isInitializing = true
        workDuration = workMinutes * 60
        breakDuration = breakMinutes * 60
        longBreakDuration = longBreakMinutes * 60
        self.pomodorosUntilLongBreak = pomodorosUntilLongBreak
        isInitializing = false
        saveSettings()

        if !isMidPhase && !isTimetableActive {
            phaseDurationOverride = nil
            remainingSeconds = currentPhaseDuration
        }
        if !isTimetableActive { saveTimerState() }
        refreshTimetable()
        return !isMidPhase
    }

    public func updateSettings(
        workMinutes: Int, breakMinutes: Int, longBreakMinutes: Int, pomodorosUntilLongBreak: Int
    ) {
        let wasRunning = isRunning
        pause()

        isInitializing = true

        workDuration = workMinutes * 60
        breakDuration = breakMinutes * 60
        longBreakDuration = longBreakMinutes * 60
        self.pomodorosUntilLongBreak = pomodorosUntilLongBreak

        // 時間割モードのときは走行中のサイクルが壁時計側にあるので畳まない
        if !isTimetableActive {
            cancelAwaitingReturn()
            phaseDurationOverride = nil
            remainingSeconds = workDuration
            currentPhase = .work
            sessionPomodoros = 0

            // フェーズのタイムスタンプも必ずクリアする。
            // 残したままだと handleTick が「経過 > 新しいフェーズ長」と判定して即完了してしまう
            phaseStartTime = nil
            totalPausedDuration = 0
            pausedAt = nil
            taskStartTime = nil
            taskPausedDuration = 0
        }

        isInitializing = false

        // 設定を保存
        saveSettings()

        // プリセット切替は 🐇/🐢 のセッション数も変えるので、時間割を取り直す
        refreshTimetable()

        // 時間割モードでは壁時計が止まらない。設定をいじっただけで
        // 「カウントダウンは進むのに作業が計上されない」状態に落とさない
        if isTimetableActive && wasRunning && !isRunning {
            start()
        }
    }

    /// サイクルのリセットを取り消すための控え
    struct Snapshot {
        let phase: Phase
        let remainingSeconds: Int
        let sessionPomodoros: Int
        let phaseDurationOverride: Int?
        let extendedSeconds: Int
        let isStarted: Bool
        let wasRunning: Bool
    }

    func snapshot() -> Snapshot {
        Snapshot(
            phase: currentPhase, remainingSeconds: remainingSeconds, sessionPomodoros: sessionPomodoros,
            phaseDurationOverride: phaseDurationOverride, extendedSeconds: extendedSeconds, isStarted: isPhaseStarted, wasRunning: isRunning)
    }

    func restore(_ snapshot: Snapshot) {
        guard !isTimetableActive else { return }
        pause()
        cancelAwaitingReturn()
        currentPhase = snapshot.phase
        phaseDurationOverride = snapshot.phaseDurationOverride
        extendedSeconds = snapshot.extendedSeconds
        remainingSeconds = min(snapshot.remainingSeconds, currentPhaseDuration)
        sessionPomodoros = snapshot.sessionPomodoros
        let now = clock.now()
        phaseStartTime = snapshot.isStarted
            ? now.addingTimeInterval(-Double(currentPhaseDuration - remainingSeconds)) : nil
        pausedAt = snapshot.isStarted ? now : nil
        totalPausedDuration = 0
        taskStartTime = nil
        taskPausedDuration = 0
        saveTimerState()
        if snapshot.wasRunning { start() }
    }

    public func resetCycle() {
        let wasRunning = isRunning
        pause()

        // 時間割モードではサイクルは壁時計のもの。実績だけ巻き戻して、走行状態は保つ
        guard !isTimetableActive else {
            accumulatedWorkSecondsByTask.removeAll()
            saveTimerState()
            if wasRunning { start() }
            return
        }

        cancelAwaitingReturn()
        isInitializing = true
        currentPhase = .work
        phaseDurationOverride = nil
        remainingSeconds = workDuration
        sessionPomodoros = 0
        phaseStartTime = nil
        pausedAt = nil
        totalPausedDuration = 0
        taskStartTime = nil
        taskPausedDuration = 0

        // 実作業時間追跡をリセット
        accumulatedWorkSecondsByTask.removeAll()
        // 注: 雑務タイムは現在進行中のセッションがある可能性があるためリセットしない

        isInitializing = false
        saveTimerState()
    }

    public func start() {
        guard !isRunning else { return }

        cancelAwaitingReturn()
        isRunning = true
        lastClockOffset = clock.now().timeIntervalSince1970 - clock.uptime()

        // 再開元の時刻を先に控える（下でクリアするとタスク側の計算に使えなくなるため）
        let resumedFrom = pausedAt

        // フェーズ開始時刻を設定（初回のみ）
        if phaseStartTime == nil {
            phaseStartTime = clock.now()
            totalPausedDuration = 0
        } else if let pausedTime = resumedFrom {
            // 一時停止から再開する場合、一時停止時間を累積
            totalPausedDuration += clock.now().timeIntervalSince(pausedTime)
        }

        // 作業フェーズでタスクがある場合、タスク開始時刻を設定
        if currentPhase == .work && currentTask != nil && !isInterruptionMode {
            if taskStartTime == nil {
                taskStartTime = clock.now()
                taskPausedDuration = 0
            } else if let pausedTime = resumedFrom {
                // タスクの一時停止から再開
                taskPausedDuration += clock.now().timeIntervalSince(pausedTime)
            }
        }

        pausedAt = nil

        timer?.invalidate()  // 既存のタイマーがあれば停止
        timer = nil
        updateTickerState()

        if let task = currentTask {
            currentTask = task
            NotificationCenter.default.post(
                name: .taskUpdated,
                object: nil,
                userInfo: [
                    "task": task,
                    "source": "pomodoro_started",
                ]
            )
        }
    }

    public func pause() {
        guard isRunning else { return }

        isRunning = false
        pausedAt = clock.now()
        // 時間割モードでは止めても壁時計は進むので、刻みは残す
        updateTickerState()

        // 一時停止時に累積作業時間を記録（次回再開時のため）
        recordCurrentProgress()

        saveTimerState()
    }

    public func toggle() {
        if isRunning {
            pause()
        } else {
            start()
        }
    }

    public func skip() {
        // 時間割モードでは区切りは壁時計が決めるので、先送りできない
        guard !isTimetableActive else { return }

        // 停止中にスキップしても勝手に走り出さないよう、元の状態を保つ
        let wasRunning = isRunning
        cancelAwaitingReturn()
        pause()
        handlePhaseCompletion(skip: true)
        if wasRunning {
            start()
        } else {
            // 停止したままなら、handlePhaseCompletion が打った開始時刻を捨てる。
            // 残すと止まっている間の実時間が新フェーズの経過として計上されてしまう
            phaseStartTime = nil
            totalPausedDuration = 0
            pausedAt = nil
            taskStartTime = nil
            taskPausedDuration = 0
            saveTimerState()
        }
    }

    /// 作業を延ばせるか。作業中か、最後まで走りきった作業の直後の休憩の間だけ。
    /// 時間割モードでは区切りは壁時計が決めるので延ばせない
    public var canExtend: Bool {
        guard !isTimetableActive, isPhaseStarted else { return false }
        return currentPhase == .work || finishedWork != nil
    }

    /// 作業を 5 分延ばす。休憩に入っていたら、いま終えた作業の続きに戻る
    /// （休憩に入ってから押すまでの時間は作業に数えない）
    public func extend() {
        guard canExtend else { return }
        if currentPhase == .work {
            phaseDurationOverride = currentPhaseDuration + Self.extensionSeconds
            extendedSeconds += Self.extensionSeconds
            remainingSeconds += Self.extensionSeconds
        } else if let work = finishedWork {
            start()
            let now = clock.now()
            finishedWork = nil
            currentPhase = .work
            sessionPomodoros = work.pomodoros
            phaseDurationOverride = work.duration + Self.extensionSeconds
            extendedSeconds = work.extended + Self.extensionSeconds
            remainingSeconds = Self.extensionSeconds
            phaseStartTime = now.addingTimeInterval(-Double(work.duration))
            totalPausedDuration = 0
            pausedAt = nil
            taskStartTime = currentTask != nil && !isInterruptionMode ? now : nil
            taskPausedDuration = 0
        }
        saveTimerState()
    }

    public func reset() {
        // リセット前に現在の進捗を記録
        recordCurrentProgress()

        let wasRunning = isRunning
        pause()

        // 時間割モードでは残り時間は壁時計のもの。実績だけリセットして、走行状態は保つ
        guard !isTimetableActive else {
            if let taskId = currentTask?.id {
                accumulatedWorkSecondsByTask[taskId] = 0
            }
            accumulatedInterruptionSeconds = 0
            saveTimerState()
            if wasRunning { start() }
            return
        }

        phaseStartTime = nil
        totalPausedDuration = 0
        pausedAt = nil

        phaseDurationOverride = nil
        switch currentPhase {
        case .work:
            remainingSeconds = workDuration
            // 作業フェーズのリセット時は現在のタスクの実作業時間をリセット
            if let taskId = currentTask?.id {
                accumulatedWorkSecondsByTask[taskId] = 0
            }
            // タスク時刻もリセット
            taskStartTime = nil
            taskPausedDuration = 0
            // 雑務・介入時間もリセット
            accumulatedInterruptionSeconds = 0
        case .break_:
            remainingSeconds = breakDuration
        case .longBreak:
            remainingSeconds = longBreakDuration
        }
        saveTimerState()
    }

    /// 全ての累積がある未記録タスクの進捗を記録
    private func recordAllAccumulatedProgress() {
        guard currentPhase == .work else { return }

        // 累積時間があるタスクを全て処理
        for (taskId, seconds) in accumulatedWorkSecondsByTask {
            guard seconds > 0 else { continue }

            // タスクIDから経過ポモドーロを計算
            // 1/100 単位に丸めない: 記録が複数回に分かれると切り捨て誤差が積もり、
            // 1フェーズ働いても実績が 1.00 に届かなくなる
            let denominator = workSegmentSeconds
            guard denominator > 0 else { continue }
            let elapsedPomodoros = Double(seconds) / Double(denominator)

            guard elapsedPomodoros > 0 else { continue }

            // タスクを構築して通知（現在のタスクかどうかに関わらず）
            // 注: ここではタスクオブジェクトがないので、taskIdのみで通知
            NotificationCenter.default.post(
                name: .pomodoroProgressByTaskId,
                object: nil,
                userInfo: [
                    "taskId": taskId,
                    "elapsedPomodoros": elapsedPomodoros,
                    "seconds": seconds,
                ]
            )
        }

        // 全てのタスクの累積をリセット
        accumulatedWorkSecondsByTask.removeAll()

        // 記録済みの時間を次回また送ってしまわないよう、タスク時刻の基準を採り直す
        // （累積値は taskStartTime からの絶対値なので、ここを戻さないと二重計上になる）
        taskStartTime = isRunning ? clock.now() : nil
        taskPausedDuration = 0

        // 注: 雑務・介入時間の記録はendInterruptionMode()でのみ行う
        // 一時停止時は累積を止めるだけで記録は作成しない
    }

    /// 現在の進捗を記録（一時停止・リセット時）
    private func recordCurrentProgress() {
        // 全ての累積がある未記録タスクを記録
        recordAllAccumulatedProgress()
    }

    func handleTick() {
        absorbSleep()
        defer { absorbedSleep = 0 }
        // 時間割モード: フェーズは壁時計が決める（停止中でも進む）
        if timetableEnabled, let segment = schedule?.segment(at: clock.now()) {
            applyTimetableSegment(segment, now: clock.now(), silent: false)
            return
        }
        if currentSegment != nil {
            // 時間割の外へ出た（終業など）→ 通常のポモドーロへ
            leaveTimetableMode()
        }

        // 通常モードは走っている間だけ進む
        guard isRunning else { return }

        // タイムスタンプベースで経過時間を計算
        guard let startTime = phaseStartTime else {
            // 開始時刻が設定されていない場合は従来の方法にフォールバック
            guard remainingSeconds > 0 else {
                handlePhaseCompletion()
                return
            }
            remainingSeconds -= 1
            if remainingSeconds % 30 == 0 {
                saveTimerState()
            }
            return
        }

        let phaseDuration = currentPhaseDuration

        // 実際の経過時間を計算（一時停止時間を除く）
        let elapsedTime = clock.now().timeIntervalSince(startTime) - totalPausedDuration
        let newRemainingSeconds = max(0, phaseDuration - Int(elapsedTime))

        // 累積時間の計算（1秒ごと）
        // フェーズ完了チェックより前に行うこと。後ろに置くと完了時の tick が early return して
        // 最後の1秒分が記録されず、1フェーズ働いても実績が1ポモドーロに届かなくなる
        if isInterruptionMode {
            // 雑務・介入モード: interruptionStartTimeからの経過時間を累積
            if let interruptionStart = interruptionStartTime {
                let interruptionElapsed = clock.now().timeIntervalSince(interruptionStart)
                accumulatedInterruptionSeconds = Int(interruptionElapsed)
            }
        }

        // 作業フェーズでの時間累積（雑務・介入モード時は除外）
        if currentPhase == .work && !isInterruptionMode {
            if let taskId = currentTask?.id, let taskStart = taskStartTime {
                // 通常モード: タスクの実作業時間を累積（タイムスタンプベース）
                // taskStartTimeからの経過時間（一時停止時間を除く）
                // tick が大きく遅れても、フェーズの終わりを過ぎた分は作業に数えない
                let overshoot = max(0, elapsedTime - Double(phaseDuration))
                let taskElapsed = max(
                    0, clock.now().timeIntervalSince(taskStart) - taskPausedDuration - overshoot)
                accumulatedWorkSecondsByTask[taskId] = Int(taskElapsed)
            }
        }

        // フェーズ完了チェック
        if newRemainingSeconds <= 0 {
            remainingSeconds = 0
            handlePhaseCompletion()
            return
        }

        // 残り時間を更新（UIのため）
        remainingSeconds = newRemainingSeconds

        // 30秒ごとに状態を保存（パフォーマンス配慮）
        if remainingSeconds % 30 == 0 {
            saveTimerState()
        }
    }

    private func handlePhaseCompletion(skip: Bool = false) {
        // Play completion sound（スキップは「完了」ではないので鳴らさない）
        if soundEnabled && !skip {
            playCompletionSound()
        }

        finishedWork = currentPhase == .work && !skip
            ? (currentPhaseDuration, extendedSeconds, sessionPomodoros) : nil

        switch currentPhase {
        case .work:
            // スキップした作業フェーズは1ポモドーロとして数えない
            if !skip {
                sessionPomodoros += 1
            }

            // 全ての累積がある未記録タスクを記録（実際に働いた分だけが入っている）
            recordAllAccumulatedProgress()

            if sessionPomodoros >= pomodorosUntilLongBreak {
                currentPhase = .longBreak
                remainingSeconds = longBreakDuration
                sessionPomodoros = 0
            } else {
                currentPhase = .break_
                remainingSeconds = breakDuration
            }

        case .break_, .longBreak:
            currentPhase = .work
            remainingSeconds = workDuration
        }
        phaseDurationOverride = nil

        // 新しいフェーズのためにタイムスタンプをリセット
        phaseStartTime = clock.now()
        totalPausedDuration = 0
        pausedAt = nil

        // 作業フェーズに移行する場合、タスク時刻をリセット
        if currentPhase == .work && currentTask != nil {
            taskStartTime = clock.now()
            taskPausedDuration = 0
        } else {
            // 休憩フェーズに移行する場合、タスク時刻をクリア
            taskStartTime = nil
            taskPausedDuration = 0
        }

        if !skip {
            // 休憩が終わっても席に居ないなら始めない。長く眠っていたときも、次の作業は自分で始めてもらう
            if currentPhase == .work, isRunning {
                if absorbedSleep > Self.longSleep {
                    holdBeforeStart()
                } else if waitsForReturn, clock.idleSeconds() >= Self.awayThreshold {
                    holdBeforeStart()
                    beginAwaitingReturn()
                }
            }
            onPhaseChange?(currentPhase)
        }

        // フェーズ完了時に状態を保存
        saveTimerState()
    }

    /// 次のフェーズを「開始前」の状態で止めておく
    private func holdBeforeStart() {
        isRunning = false
        phaseStartTime = nil
        totalPausedDuration = 0
        pausedAt = nil
        taskStartTime = nil
        taskPausedDuration = 0
        updateTickerState()
    }

    /// キーボードかマウスに触れたら（＝席に戻ったら）作業を始める
    private func beginAwaitingReturn() {
        isAwaitingReturn = true
        returnWatcher?.invalidate()
        let watcher = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkReturn() }
        }
        RunLoop.main.add(watcher, forMode: .common)
        returnWatcher = watcher
    }

    func checkReturn() {
        guard isAwaitingReturn, clock.idleSeconds() < 2 else { return }
        start()
    }

    private func cancelAwaitingReturn() {
        returnWatcher?.invalidate()
        returnWatcher = nil
        if isAwaitingReturn { isAwaitingReturn = false }
    }

    /// 通話中か（テストで差し替える）
    var isInCall: () -> Bool = { MicrophoneMonitor.isInUse }
    /// 通話中は、音が相手に聞こえないよう鳴らさない
    var canPlaySound: Bool { soundEnabled && !(MicrophoneMonitor.isQuietEnabled && isInCall()) }

    private func playCompletionSound() {
        guard canPlaySound else {
            return
        }

        // フェーズに応じて適切な音を選択
        // work完了時 → 終了音（completionSound）
        // 休憩完了時（work開始時） → 開始音（startSound）または終了音
        let targetSoundName: String
        if separateStartEndSounds && (currentPhase == .break_ || currentPhase == .longBreak) {
            // 休憩完了時（次はwork開始）→ 開始音を使用
            targetSoundName = startSound
        } else {
            // work完了時または、別々の音を使わない場合
            targetSoundName = completionSound
        }

        playSound(named: targetSoundName)
    }

    /// 時間割モードのチャイム。これから始まる区間で音を選ぶ
    private func playBoundarySound(entering kind: TimetableSegmentKind) {
        guard canPlaySound else { return }
        playSound(named: (separateStartEndSounds && kind == .work) ? startSound : completionSound)
    }

    private func playSound(named targetSoundName: String) {
        // 既存のaudioPlayerを適切に停止・解放
        audioPlayer?.stop()
        audioPlayer = nil

        let effectiveVolume = min(Float(soundVolume), 1.0)
        var soundPlayed = false

        // 方法1: 選択されたサウンドを再生
        if let sound = NSSound(named: targetSoundName) {
            sound.volume = effectiveVolume
            soundPlayed = sound.play()
        }

        // 方法2: 選択されたサウンドが見つからない場合、システムサウンドファイルから直接読み込み
        if !soundPlayed, let soundURL = getSystemSoundURL(for: targetSoundName) {
            do {
                audioPlayer = try AVAudioPlayer(contentsOf: soundURL)
                audioPlayer?.volume = effectiveVolume
                soundPlayed = audioPlayer?.play() ?? false
            } catch {
                // サウンド再生失敗は無視
            }
        }

        // 方法3: 最後のフォールバック - システムビープ音
        if !soundPlayed {
            NSSound.beep()
        }
    }

    private func getSystemSoundURL(for soundName: String) -> URL? {
        // macOSのシステムサウンドディレクトリを検索
        let systemSoundPaths = [
            "/System/Library/Sounds/",
            "/Library/Sounds/",
            "~/Library/Sounds/".expandingTildeInPath,
        ]

        let extensions = ["aiff", "wav", "mp3", "m4a", "caf"]

        for path in systemSoundPaths {
            for ext in extensions {
                let fullPath = path + soundName + "." + ext
                let url = URL(fileURLWithPath: fullPath)
                if FileManager.default.fileExists(atPath: fullPath) {
                    return url
                }
            }
        }

        return nil
    }

    public func loadAvailableSounds() {
        var sounds: Set<String> = []

        // システムサウンドディレクトリを検索
        let systemSoundPaths = [
            "/System/Library/Sounds/",
            "/Library/Sounds/",
            "~/Library/Sounds/".expandingTildeInPath,
        ]

        let extensions = ["aiff", "wav", "mp3", "m4a", "caf"]

        for path in systemSoundPaths {
            guard let enumerator = FileManager.default.enumerator(atPath: path) else { continue }

            while let file = enumerator.nextObject() as? String {
                let fileURL = URL(fileURLWithPath: file)
                let fileName = fileURL.deletingPathExtension().lastPathComponent
                let fileExtension = fileURL.pathExtension.lowercased()

                if extensions.contains(fileExtension) {
                    sounds.insert(fileName)
                }
            }
        }

        // デフォルトサウンドを含める（システムで見つからない場合のみ）
        let defaultSounds = [
            "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
            "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
        ]

        for sound in defaultSounds {
            if !sounds.contains(sound) {
                sounds.insert(sound)
            }
        }

        // アルファベット順にソート
        availableSounds = Array(sounds).sorted()

        // 現在選択されているサウンドが利用可能リストにない場合、デフォルトに戻す
        if !availableSounds.contains(completionSound) {
            completionSound = availableSounds.first ?? "Glass"
        }
    }

    public func testPlaySound() {
        playCompletionSound()
    }

    public func setCurrentTask(_ task: TodoTask?) {
        // タスク切り替え時に、前のタスクの累積時間を記録
        if let oldTask = currentTask, oldTask.id != task?.id {
            recordCurrentProgress()

            // 新しいタスクの開始時刻をリセット
            if isRunning && currentPhase == .work && !isInterruptionMode {
                taskStartTime = clock.now()
                taskPausedDuration = 0
            }
        }

        currentTask = task
        if task == nil { cancelAwaitingReturn() }

        // 初めてタスクが設定される場合（タイマー開始前など）
        if task != nil && taskStartTime == nil && isRunning && currentPhase == .work
            && !isInterruptionMode
        {
            taskStartTime = clock.now()
            taskPausedDuration = 0
        }
    }

    /// 指定したタスクの累積時間をクリア（スキップ・完了時に二重記録を防ぐため）
    public func clearAccumulatedTime(for taskId: String) {
        accumulatedWorkSecondsByTask.removeValue(forKey: taskId)
    }

    /// 中断モードを開始（新しいインターフェース）
    public func startInterruptionMode(type: String, action: String?) {
        if !isInterruptionMode {
            isInterruptionMode = true
            interruptionStartTime = clock.now()
            accumulatedInterruptionSeconds = 0
            currentInterruptionType = type
            currentInterruptionAction = action

            // タイマーが停止している場合は自動的に開始
            if !isRunning {
                start()
            }
        }
    }

    /// 中断モードを終了
    public func endInterruptionMode() {
        if isInterruptionMode {
            // 介入終了 - 記録を保存してタスク作成通知を送信
            if let startTime = interruptionStartTime {
                let endTime = clock.now()
                // タイマーが停止している場合でも正確な経過時間を計算
                // accumulatedInterruptionSecondsはタイマー実行中のみ更新されるため、
                // startTimeからの実際の経過時間を使用する
                let effectiveDuration = Int(endTime.timeIntervalSince(startTime))

                // 雑務時間がある場合のみ記録を作成
                if effectiveDuration > 0 {
                    let record = InterruptionRecord(
                        startTime: startTime,
                        endTime: endTime,
                        durationSeconds: effectiveDuration,
                        interruptionType: currentInterruptionType,
                        selectedAction: currentInterruptionAction
                    )
                    interruptionRecords.append(record)
                    saveInterruptionRecords()

                    // タスク作成通知を送信
                    NotificationCenter.default.post(
                        name: .interruptionEnded,
                        object: nil,
                        userInfo: [
                            "startTime": startTime,
                            "endTime": endTime,
                            "durationSeconds": effectiveDuration,
                            "interruptionType": currentInterruptionType ?? "",
                            "selectedAction": currentInterruptionAction ?? "",
                        ]
                    )
                }
            }

            isInterruptionMode = false
            interruptionStartTime = nil
            accumulatedInterruptionSeconds = 0
            currentInterruptionType = nil
            currentInterruptionAction = nil

            // 介入モード終了後、作業フェーズでタスクがある場合は作業時刻を再開
            if isRunning && currentPhase == .work && currentTask != nil {
                taskStartTime = clock.now()
                taskPausedDuration = 0
            }
        }
    }

    /// 雑務・介入モードをトグルする（後方互換性のため残す）
    public func toggleInterruptionMode() {
        if isInterruptionMode {
            endInterruptionMode()
        } else {
            // デフォルトの雑務モードとして開始
            startInterruptionMode(type: "雑務", action: nil)
        }
    }

    /// 介入記録を保存
    private func saveInterruptionRecords() {
        if let encoded = try? JSONEncoder().encode(interruptionRecords) {
            UserDefaults.standard.set(encoded, forKey: "pomodoro_interruption_records")
        }
    }

    /// 介入記録を読み込み
    private func loadInterruptionRecords() {
        if let data = UserDefaults.standard.data(forKey: "pomodoro_interruption_records"),
            let records = try? JSONDecoder().decode([InterruptionRecord].self, from: data)
        {
            interruptionRecords = records
        }
    }

    /// 介入記録をクリア
    public func clearInterruptionRecords() {
        interruptionRecords.removeAll()
        saveInterruptionRecords()
    }

    public func getElapsedPomodoros() -> Double {
        if currentPhase == .work, let taskId = currentTask?.id {
            // 現在のタスクの累積実作業時間を取得
            let totalWorkSeconds = accumulatedWorkSecondsByTask[taskId] ?? 0

            // 0.01ポモドーロ単位で計算
            let elapsedSeconds = Double(totalWorkSeconds)
            let hundredthPomodoroSeconds = Double(workSegmentSeconds) / 100.0
            let completedHundredths = floor(elapsedSeconds / hundredthPomodoroSeconds)
            return completedHundredths * 0.01
        } else {
            return 0.0
        }
    }

    deinit {
        timer?.invalidate()
        audioPlayer?.stop()
        audioPlayer = nil
    }
}

extension Notification.Name {
    static let taskUpdated = Notification.Name("taskUpdated")
    static let interruptionEnded = Notification.Name("interruptionEnded")
    static let pomodoroProgressByTaskId = Notification.Name("pomodoroProgressByTaskId")
}

extension String {
    var expandingTildeInPath: String {
        return NSString(string: self).expandingTildeInPath
    }
}
