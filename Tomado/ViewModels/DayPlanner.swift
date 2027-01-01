import Combine
import EventKit
import Foundation

/// 今日の計画（15 分マスのブロック）と、タイマーから拾った実績を持つ
/// 実績はタイマーの内部に手を入れず、一定間隔で「今なにを作業中か」を見て積む。
/// マス単位の粒度しか要らないので、数秒の誤差よりタイマー側の複雑さに巻き込まれないほうを取る
@MainActor
public final class DayPlanner: ObservableObject {
    @Published public private(set) var plan: DayPlan
    /// 提案を「今はいい」と閉じたブロック。同じブロックの間は出し直さない
    @Published public private(set) var dismissedSuggestionId: String?
    /// 表示の基準になる現在時刻（マスが変わったときだけ進めて、無駄な再描画を避ける）
    @Published public private(set) var currentSlot: Int

    /// カレンダーの予定で埋まっている時間（計画は置けない。斜線で見せる）
    /// Mac のカレンダー（EventKit）と ics の URL の両方から集める
    @Published public private(set) var busy: [BusyBlock] = []
    /// 計画パネルで最後に一番上に見えていたマス（開き直したときにそこから出す）。
    /// スクロールのたびに書かれるので @Published にはしない（全体の再描画を招く）
    public var panelTopSlot: Int?
    /// パネルで見ている過去の日（nil なら今日）
    @Published public private(set) var viewingDay: String?
    public static let paletteSize = 8

    private var taskSubscription: AnyCancellable?
    /// タスクが消えて外したブロック。削除を取り消したら戻す（その日のうちだけ覚えておく）
    private var detachedBlocks: [TimeBlock] = []

    /// 設定のキー
    public static let startHourKey = "plannerStartHour"
    public static let endHourKey = "plannerEndHour"
    public static let calendarEnabledKey = "plannerCalendarEnabled"
    /// 読むカレンダーの ID。未設定なら全カレンダー
    public static let calendarIdsKey = "plannerCalendarIds"
    public static let icsURLsKey = "plannerICSURLs"
    public static let defaultStartHour = 8
    public static let defaultEndHour = 20
    /// 履歴を残す日数
    private static let historyDays = 30
    private static let samplingInterval: TimeInterval = 10
    /// ics を取り直す間隔
    private static let icsRefreshInterval: TimeInterval = 15 * 60

    private let storageURL: URL
    private var history: [String: DayPlan] = [:]
    private weak var timer: PomodoroTimer?
    private var sampler: Timer?
    private var lastSampleAt: Date?
    private var knownTitles: [String: String] = [:]
    private var liveTaskIds: Set<String>?  // 一覧にあるタスク（一覧につなぐまでは nil）
    private var doneTaskIds: Set<String> = []
    /// メニューを開いている間に測った実績。閉じてから載せる
    private var heldWork: [Work] = []
    private typealias Work = (day: String, slot: Int, taskId: String, seconds: Int, span: TimeSpan)

    /// 自動記録から振り分けた時間を、タスクの作業時間へ渡す（増えた分。減ったら負）
    var onCredit: ((_ taskId: String, _ seconds: Int) -> Void)?
    private let eventStore = EKEventStore()
    private var lastHourRange: [Int?] = []
    private var calendarSettings = CalendarSettings()
    private var macBusy: [BusyBlock] = [] { didSet { mergeBusy() } }
    private var icsBusy: [BusyBlock] = [] { didSet { mergeBusy() } }
    private var icsEvents: [String: [ICSCalendar.Event]] = [:]  // URL -> 最後に取れた ics の予定
    private var lastICSFetchAt: Date?
    private var macReloadGeneration = 0  // 重なった読み直しのうち、最後のものだけ結果を使う

    /// カレンダー連携の設定。変わったときだけ読み直す
    private struct CalendarSettings: Equatable {
        var macEnabled = false
        var calendarIds: [String]?
        var icsURLs: [String] = []

        @MainActor static func current() -> CalendarSettings {
            let defaults = UserDefaults.standard
            return CalendarSettings(
                macEnabled: defaults.bool(forKey: DayPlanner.calendarEnabledKey),
                calendarIds: defaults.stringArray(forKey: DayPlanner.calendarIdsKey),
                icsURLs: defaults.stringArray(forKey: DayPlanner.icsURLsKey) ?? [])
        }
    }

    public init() {
        storageURL = FileManager.default.appStorageURL().appendingPathComponent("dayplans.json")
        let now = Date()
        currentSlot = DayPlan.slot(for: now)
        plan = DayPlan(day: DayPlan.dayKey(for: now))
        load()
        observeSettingsAndCalendar()
    }

    /// 設定（表示範囲・カレンダー連携）とカレンダー側の変更に追従する
    /// （DayPlanner はアプリと同じ寿命なので明示的な removeObserver は不要）
    private func observeSettingsAndCalendar() {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.settingsDidChange() }
        }
        NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadMacBusy() }
        }
        settingsDidChange()
    }

    private func settingsDidChange() {
        // didChange は無関係なキーの書き込みでも飛んでくるので、範囲が変わったときだけ描き直す
        let defaults = UserDefaults.standard
        let range = [defaults.object(forKey: Self.startHourKey) as? Int,
                     defaults.object(forKey: Self.endHourKey) as? Int]
        if range != lastHourRange {
            lastHourRange = range
            objectWillChange.send()
        }
        let newSettings = CalendarSettings.current()
        guard newSettings != calendarSettings else { return }
        let urlsChanged = newSettings.icsURLs != calendarSettings.icsURLs
        calendarSettings = newSettings
        reloadMacBusy()
        if urlsChanged { refreshICS() }
    }

    /// タイマーを見て実績を積み始める
    public func attach(timer: PomodoroTimer) {
        self.timer = timer
        sampler?.invalidate()
        let ticker = Timer.scheduledTimer(withTimeInterval: Self.samplingInterval, repeats: true) {
            [weak self] _ in
            Task { @MainActor in self?.sample(now: Date()) }
        }
        RunLoop.main.add(ticker, forMode: .common)
        sampler = ticker
    }

    private weak var taskList: TaskListViewModel?
    private var isEditingUndoably = false

    /// タスク一覧の変化に追従する。ミニマル表示でも動くよう、画面ではなくここで見る
    public func attach(taskList: TaskListViewModel) {
        self.taskList = taskList
        taskSubscription = taskList.$taskList.sink { [weak self] list in
            self?.syncBlocks(with: list.tasks)
            self?.rememberTitles(of: list.tasks)
            self?.syncRemovedTasks(list.tasks)
        }
    }

    /// 題名が変わったりタスクが消えたりする前に、記録のある日へ控える
    private func rememberTitles(of tasks: [TodoTask]) {
        let titles = Dictionary(tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        guard titles != knownTitles else { return }
        let all = knownTitles.merging(titles) { $1 }
        knownTitles = titles
        for day in [plan] + history.values.filter({ $0.day != plan.day }) {
            let changed = all.filter { day.workedTaskIds.contains($0.key) && day.titles?[$0.key] != $0.value }
            guard !changed.isEmpty else { continue }
            edit(day: day.day) { $0.titles = ($0.titles ?? [:]).merging(changed) { $1 } }
        }
    }

    /// 消されたタスクの記録は、まだタスクに入れていないものへ戻す。戻ってきたらつなぎ直す。
    /// ここではタスクの作業時間に触らない（取り消しで戻るタスクは、消える前の時間を持って戻ってくる）
    private func syncRemovedTasks(_ tasks: [TodoTask]) {
        let live = Set(tasks.map(\.id))
        let wasDone = doneTaskIds
        doneTaskIds = Set(tasks.filter(\.isCompleted).map(\.id))
        guard live != liveTaskIds else { return }
        liveTaskIds = live
        var changedAny = false
        for day in [plan] + history.values.filter({ $0.day != plan.day }) {
            let used = (day.sessions ?? []).reduce(into: day.workedTaskIds) { $0.formUnion($1.taskIds) }
            let finished = (day.finished ?? []).subtracting(live).union(used.subtracting(live).intersection(wasDone))
            let sessions = (day.sessions ?? []).map { session -> AppSession in
                let gone = session.taskIds.filter { !live.contains($0) && !finished.contains($0) && !RegularWork.isId($0) }
                let back = (session.released ?? []).filter(live.contains)
                guard !gone.isEmpty || !back.isEmpty else { return session }
                var new = session
                new.taskIds = session.taskIds.filter { !gone.contains($0) } + back.filter { !session.taskIds.contains($0) }
                let rest = (session.released ?? []).filter { !live.contains($0) } + gone
                new.released = rest.isEmpty ? nil : rest
                return new
            }
            guard sessions != day.sessions ?? [] || finished != day.finished ?? [] else { continue }
            changedAny = true
            edit(day: day.day) { plan in
                plan.finished = finished.isEmpty ? nil : finished
                plan.sessions = sessions.isEmpty ? nil : sessions
                plan.recredit()
            }
        }
        if changedAny { save() }
    }

    func sample(now: Date) {
        // 描き直すと、選んでいる途中のメニューが閉じてしまう。測るだけにして、載せるのは閉じてから
        if MenuTracking.shared.isOpen {
            if let work = measure(now: now) { heldWork.append(work) }
            lastSampleAt = now
            return
        }
        let held = heldWork
        heldWork = []
        for work in held { record(work) }
        rollOverIfNeeded(now)
        let slot = DayPlan.slot(for: now)
        if slot != currentSlot { currentSlot = slot }

        if let last = lastICSFetchAt, now.timeIntervalSince(last) > Self.icsRefreshInterval {
            refreshICS()
        }

        defer { lastSampleAt = now }
        if let work = measure(now: now) { record(work) }
        if !held.isEmpty || lastSampleAt != nil && timer?.isRunning == true { save() }
    }

    /// 前に見てから今までの作業
    private func measure(now: Date) -> Work? {
        guard let timer, timer.isRunning, timer.currentPhase == .work, !timer.isInterruptionMode,
              let taskId = timer.currentTask?.id, let last = lastSampleAt else { return nil }
        // スリープ明けなどで間が空いても、その空白は作業として数えない
        let delta = Int(min(now.timeIntervalSince(last), Self.samplingInterval * 2).rounded())
        guard delta > 0 else { return nil }
        let span = TimeSpan(start: now.addingTimeInterval(-Double(delta)), end: now)
        return (DayPlan.dayKey(for: now), DayPlan.slot(for: now), taskId, delta, span)
    }

    private func record(_ work: Work) {
        edit(day: work.day) { plan in
            plan.worked[work.slot, default: [:]][work.taskId, default: 0] += work.seconds
            var spans = plan.timed?[work.taskId] ?? []
            // 数秒のすき間はつなげて、区間の数が増え続けないようにする
            if let last = spans.last, work.span.start.timeIntervalSince(last.end) < 3 {
                spans[spans.count - 1].end = work.span.end
            } else {
                spans.append(work.span)
            }
            plan.timed = (plan.timed ?? [:]).merging([work.taskId: spans]) { $1 }
            if plan.sessions != nil { plan.recredit() }
        }
    }

    // MARK: - App sessions

    /// 記録のある日とその自動記録（新しい日から）
    private var daysWithSessions: [DayPlan] {
        ([plan] + history.values.filter { $0.day != plan.day }).filter { $0.sessions?.isEmpty == false }
            .sorted { $0.day > $1.day }
    }

    /// 今日の記録を、作業（窓のタイトルかアプリ）と振り分け先でまとめたもの
    struct WorkLog: Identifiable {
        let sessions: [AppSession]  // 始まりの順。空にはならない
        var first: AppSession { sessions[0] }
        /// 振り分けを変えても同じ行のままでいるよう、最初の記録で見分ける
        var id: String { first.id }
        var seconds: Int { sessions.reduce(0) { $0 + $1.seconds } }
    }

    /// これより短いものは、計画パネルの帯には出さない（細かすぎて読めない）。一覧には出す
    static let minimumShownSeconds = 5 * 60

    /// 長い順
    var workLog: [WorkLog] {
        Dictionary(grouping: plan.sessions ?? [], by: { [$0.key] + $0.taskIds })
            .map { WorkLog(sessions: $0.value.sorted { $0.span.start < $1.span.start }) }
            .sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
    }

    func session(id: String) -> AppSession? {
        for day in daysWithSessions {
            if let found = day.sessions?.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    /// 自動記録を足す。もうあれば終わりの時刻だけ伸ばす（振り分けは画面で変えられているかもしれない）
    func upsertSessions(_ sessions: [AppSession]) {
        guard !sessions.isEmpty else { return }
        rollOverIfNeeded(Date())
        for session in sessions {
            editSessions(day: DayPlan.dayKey(for: session.span.start)) { list in
                if let index = list.firstIndex(where: { $0.id == session.id }) {
                    list[index].span = session.span
                } else {
                    list.append(session)
                }
            }
        }
        deliverCredits(force: false)
        save()
    }

    /// 振り分けを変える
    func setSessionTasks(_ changes: [String: [String]]) {
        for day in daysWithSessions where day.sessions?.contains(where: { changes[$0.id] != nil }) == true {
            editSessions(day: day.day) { list in
                for index in list.indices {
                    if let taskIds = changes[list[index].id] { list[index].taskIds = taskIds }
                }
            }
        }
        deliverCredits(force: true)
        save()
    }

    /// 記録を消す
    /// - Returns: 消したもの（取り消し用）
    func removeSessions(where matches: (AppSession) -> Bool) -> [AppSession] {
        var removed: [AppSession] = []
        for day in daysWithSessions {
            let gone = (day.sessions ?? []).filter(matches)
            guard !gone.isEmpty else { continue }
            removed += gone
            editSessions(day: day.day) { $0.removeAll(where: matches) }
        }
        deliverCredits(force: true)
        save()
        return removed
    }

    private func editSessions(day: String, _ change: (inout [AppSession]) -> Void) {
        edit(day: day) { plan in
            var list = plan.sessions ?? []
            change(&list)
            plan.sessions = list.isEmpty ? nil : list
            plan.recredit()
            plan.assignTints(paletteSize: Self.paletteSize)
        }
    }

    /// 振り分けた時間をタスクへ渡す。タスクが変わると一覧を描き直すので、ふだんは 1 分たまるごとにする
    func deliverCredits(force: Bool) {
        var deltas: [String: Int] = [:]
        for day in [plan] + history.values.filter({ $0.day != plan.day && ($0.sessions != nil || $0.delivered != nil) }) {
            let totals = day.creditTotals
            for taskId in Set(totals.keys).union((day.delivered ?? [:]).keys) {
                let delta = (totals[taskId] ?? 0) - (day.delivered?[taskId] ?? 0)
                // 消えたタスクの分は、取り消しで戻ったときに二重に足さないよう、渡した記録ごとそのままにする
                guard !RegularWork.isId(taskId), liveTaskIds?.contains(taskId) ?? true, delta != 0, force || abs(delta) >= 60 else { continue }
                deltas[taskId, default: 0] += delta
                edit(day: day.day) {
                    $0.delivered = $0.delivered ?? [:]
                    $0.delivered?[taskId] = totals[taskId]
                }
            }
        }
        for (taskId, delta) in deltas where delta != 0 { onCredit?(taskId, delta) }
    }

    func saveNow() { save() }

    /// いつもの作業の名前が変わったとき、出ている画面を描き直す
    func refreshNames() { objectWillChange.send() }

    /// 今日でも過去の日でも、同じように書き換える（保存は呼ぶ側で）
    private func edit(day: String, _ change: (inout DayPlan) -> Void) {
        if day == plan.day {
            change(&plan)
        } else {
            objectWillChange.send()  // history は通知しないので
            change(&history[day, default: DayPlan(day: day)])
        }
    }

    private func rollOverIfNeeded(_ now: Date) {
        let today = DayPlan.dayKey(for: now)
        guard plan.day != today else { return }
        history[plan.day] = plan
        plan = history[today] ?? DayPlan(day: today)
        dismissedSuggestionId = nil
        viewingDay = nil
        detachedBlocks = []
        panelTopSlot = nil  // 前の日に見ていた時刻ではなく、今のあたりから開く
        save()
        reloadMacBusy()
        rebuildICSBusy()
    }

    // MARK: - Calendar

    /// 今日の範囲（0:00〜翌 0:00）
    private func todayInterval() -> DateInterval {
        let dayStart = Calendar.current.startOfDay(for: Date())
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        return DateInterval(start: dayStart, end: dayEnd)
    }

    /// 予定の時間帯をマスにする。終わりはマスの途中なら切り上げ（10:40 終わりなら 10:45 まで塞ぐ）
    private func busyBlock(id: String, title: String, start: Date, end: Date, in day: DateInterval) -> BusyBlock? {
        let start = max(start, day.start)
        let end = min(end, day.end)
        guard end > start else { return nil }
        let startSlot = DayPlan.slot(for: start)
        let endMinutes = Int(end.timeIntervalSince(day.start) / 60)
        let endSlot = (endMinutes + DayPlan.slotMinutes - 1) / DayPlan.slotMinutes
        return BusyBlock(id: id, title: title, startSlot: startSlot, endSlot: max(startSlot + 1, endSlot))
    }

    private func mergeBusy() {
        // 同じカレンダーを Mac と ics の両方で読んでいると同じ予定が 2 つ来るので、1 つにまとめる
        var seen: Set<String> = []
        busy = (macBusy + icsBusy)
            .filter { seen.insert("\($0.startSlot)-\($0.endSlot) \($0.title)").inserted }
            .sorted { $0.startSlot < $1.startSlot }
    }

    /// Mac のカレンダー（選んだものだけ）から今日の予定を引き直す。初回は許可を求める
    public func reloadMacBusy() {
        let settings = calendarSettings
        macReloadGeneration += 1
        let generation = macReloadGeneration
        guard settings.macEnabled else {
            macBusy = []
            return
        }
        Task { @MainActor in
            let granted = await ensureCalendarAccess()
            // 許可ダイアログを待つ間に設定が変わっていたら、この結果は捨てる
            guard generation == macReloadGeneration else { return }
            guard granted else {
                macBusy = []
                return
            }
            var calendars: [EKCalendar]?
            if let ids = settings.calendarIds {
                calendars = eventStore.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
                // 空配列を渡すと全カレンダー扱いになるので、何も選んでいなければ読まない
                if calendars?.isEmpty == true {
                    macBusy = []
                    return
                }
            }
            let day = todayInterval()
            let predicate = eventStore.predicateForEvents(withStart: day.start, end: day.end, calendars: calendars)
            macBusy = eventStore.events(matching: predicate)
                // 終日予定と「空き時間」扱いの予定は作業時間を塞がない
                .filter { !$0.isAllDay && $0.availability != .free }
                // 中止になった予定と、自分が辞退した招待も同じ
                .filter { event in
                    event.status != .canceled
                        && event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
                }
                .compactMap { event in
                    busyBlock(
                        // 1 日に何度もある繰り返しは同じ ID で来るので、開始時刻で区別する
                        id: "ek:\(event.eventIdentifier ?? UUID().uuidString)@\(event.startDate.timeIntervalSince1970)",
                        title: event.title ?? "", start: event.startDate, end: event.endDate, in: day)
                }
        }
    }

    /// ics の URL を取り直す。取れなかった URL は前回の中身（ディスクのキャッシュ）を使い続ける
    public func refreshICS() {
        lastICSFetchAt = Date()
        let urls = calendarSettings.icsURLs
        icsEvents = icsEvents.filter { urls.contains($0.key) }
        for url in urls where icsEvents[url] == nil {
            if let cached = try? String(contentsOf: icsCacheURL(for: url), encoding: .utf8) {
                icsEvents[url] = ICSCalendar.parse(cached)
            }
        }
        rebuildICSBusy()

        for urlString in urls {
            // webcal:// は https:// の別名
            let normalized = urlString.replacingOccurrences(of: "webcal://", with: "https://")
            guard let url = URL(string: normalized) else { continue }
            Task { @MainActor in
                guard let (data, response) = try? await URLSession.shared.data(from: url),
                      (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                      let text = String(data: data, encoding: .utf8), text.contains("BEGIN:VCALENDAR")
                else { return }
                // 数年ぶんの予定が入った ics は読むだけで時間がかかるので、画面を止めないよう裏で読む
                let events = await Task.detached { ICSCalendar.parse(text) }.value
                guard calendarSettings.icsURLs.contains(urlString) else { return }
                icsEvents[urlString] = events
                try? text.write(to: icsCacheURL(for: urlString), atomically: true, encoding: .utf8)
                rebuildICSBusy()
            }
        }
    }

    private func rebuildICSBusy() {
        let day = todayInterval()
        icsBusy = icsEvents.sorted { $0.key < $1.key }.flatMap { url, events in
            ICSCalendar.occurrences(of: events, in: day).enumerated().compactMap { index, occurrence in
                busyBlock(
                    id: "ics:\(url)#\(index)", title: occurrence.title,
                    start: occurrence.start, end: occurrence.end, in: day)
            }
        }
    }

    private func icsCacheURL(for url: String) -> URL {
        var hash: UInt64 = 5381
        for byte in url.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        let dir = FileManager.default.appStorageURL().appendingPathComponent("ics-cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(hash).ics")
    }

    private func ensureCalendarAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return true
        case .notDetermined:
            return (try? await eventStore.requestFullAccessToEvents()) ?? false
        default:
            return false
        }
    }

    public func isBusy(_ slot: Int) -> Bool {
        busy.contains { $0.contains(slot) }
    }

    // MARK: - Editing

    /// 計画への 1 回の操作を、タスクと同じ ⌘Z の並びに載せる。中で別の操作を呼んでも 1 回と数える
    private func undoable<T>(_ edit: () -> T) -> T {
        guard !isEditingUndoably else { return edit() }
        isEditingUndoably = true
        defer { isEditingUndoably = false }
        let day = plan.day, before = plan.blocks
        let result = edit()
        if plan.blocks != before {
            taskList?.registerUndo { [weak self] in
                // 日付が変わっていたら、前の日の計画を今日に持ち込まない
                guard let self, self.plan.day == day else { return }
                self.plan.blocks = before
                self.save()
                // その間に変わった題名や完了を写し直す
                if let tasks = self.taskList?.taskList.tasks { self.syncBlocks(with: tasks) }
            }
        }
        return result
    }

    /// タスクをマスに置く。既存ブロックの上なら、そのブロックのタスクを差し替える
    /// - Returns: 置けたら true（予定で埋まっているマスには置けない）
    @discardableResult
    public func place(taskId: String, title: String? = nil, at slot: Int, length: Int = 2) -> Bool {
        undoable {
            guard (0..<DayPlan.slotsPerDay).contains(slot), !isBusy(slot) else { return false }
            if let index = plan.blocks.firstIndex(where: { $0.contains(slot) }) {
                plan.blocks[index].taskId = taskId
                plan.blocks[index].title = title
                plan.blocks[index].isDone = false
            } else {
                let fitted = min(length, freeSlots(after: slot, excluding: nil))
                plan.blocks.append(TimeBlock(taskId: taskId, startSlot: slot, length: max(1, fitted), title: title, isDone: false))
            }
            save()
            return true
        }
    }

    /// いくつかの操作を 1 回の ⌘Z にまとめる。途中で失敗したら、全部やらなかったことにする
    func arrange<T>(_ edit: () throws -> T) throws -> T {
        let before = plan.blocks
        return try undoable {
            Result { try edit() }.mapError { error in
                if plan.blocks != before {
                    plan.blocks = before
                    save()
                }
                return error
            }
        }.get()
    }

    /// 空いているところにだけ置く（place と違い、縮めたり差し替えたりしない）
    /// - Parameter slot: nil なら、今から先で length が収まる最初の場所
    func insert(taskId: String, title: String, at slot: Int?, length: Int) -> TimeBlock? {
        let candidates = slot.map { $0..<$0 + 1 } ?? currentSlot..<DayPlan.slotsPerDay
        guard length > 0, let start = candidates.first(where: { isFree($0, length: length) }) else { return nil }
        let block = TimeBlock(taskId: taskId, startSlot: start, length: length, title: title, isDone: false)
        undoable {
            plan.blocks.append(block)
            save()
        }
        return block
    }

    /// 場所と長さを一度に変える。収まらなければ何もしない
    func rearrange(blockId: String, to slot: Int, length: Int) -> Bool {
        guard length > 0, isFree(slot, length: length, excluding: blockId),
              let index = plan.blocks.firstIndex(where: { $0.id == blockId }) else { return false }
        undoable {
            plan.blocks[index].startSlot = slot
            plan.blocks[index].length = length
            save()
        }
        return true
    }

    private func isFree(_ slot: Int, length: Int, excluding blockId: String? = nil) -> Bool {
        let end = slot + length
        guard slot >= 0, end <= DayPlan.slotsPerDay else { return false }
        return !plan.blocks.contains { $0.id != blockId && $0.startSlot < end && slot < $0.endSlot }
            && !busy.contains { $0.startSlot < end && slot < $0.endSlot }
    }

    /// 今から先で最初に空いているマスに置く。ドラッグを使わずに計画に入れるための道
    /// - Returns: 置いたマス（空きが無ければ nil）
    @discardableResult
    public func placeNext(taskId: String, title: String? = nil) -> Int? {
        let slot = (currentSlot..<DayPlan.slotsPerDay).first { !isBusy($0) && plan.block(at: $0) == nil }
        guard let slot, place(taskId: taskId, title: title, at: slot) else { return nil }
        return slot
    }

    /// ブロックを別の開始マスへ動かす。他のブロックと重なるなら動かさない
    public func move(blockId: String, to startSlot: Int) {
        undoable {
            guard let index = plan.blocks.firstIndex(where: { $0.id == blockId }) else { return }
            let length = plan.blocks[index].length
            let start = min(max(0, startSlot), DayPlan.slotsPerDay - length)
            let overlaps = plan.blocks.contains {
                $0.id != blockId && $0.startSlot < start + length && start < $0.endSlot
            } || busy.contains { $0.startSlot < start + length && start < $0.endSlot }
            guard !overlaps, plan.blocks[index].startSlot != start else { return }
            plan.blocks[index].startSlot = start
            save()
        }
    }

    /// ブロックの長さを変える。次のブロックや日付の終わりにぶつかるところで止める
    public func resize(blockId: String, to length: Int) {
        undoable {
            guard let index = plan.blocks.firstIndex(where: { $0.id == blockId }) else { return }
            let block = plan.blocks[index]
            let fitted = min(max(1, length), freeSlots(after: block.startSlot, excluding: blockId))
            guard fitted != block.length else { return }
            plan.blocks[index].length = fitted
            save()
        }
    }

    public func remove(blockId: String) {
        undoable {
            plan.blocks.removeAll { $0.id == blockId }
            save()
        }
    }

    /// ブロックにタスク名と完了の控えを取り、消えたタスクのブロックを片付ける。
    /// やり終えたタスクのブロックは、一覧から消しても今日の記録として残す。
    /// やらずに消したタスクのブロックは外す（残すと、誰のものでもないブロックがマスを塞ぐ）
    public func syncBlocks(with tasks: [TodoTask]) {
        let live = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var blocks: [TimeBlock] = []
        for var block in plan.blocks {
            if let task = live[block.taskId] {
                block.title = task.title
                block.isDone = task.isCompleted
                blocks.append(block)
            } else if block.isDone == true {
                blocks.append(block)
            } else {
                detachedBlocks.append(block)
            }
        }
        // 削除を取り消したタスクのブロックは、場所が空いていれば戻す
        detachedBlocks.removeAll { block in
            guard live[block.taskId] != nil else { return false }
            let isFree = !blocks.contains { $0.startSlot < block.endSlot && block.startSlot < $0.endSlot }
            if isFree { blocks.append(block) }
            return true
        }
        guard blocks != plan.blocks else { return }
        plan.blocks = blocks
        save()
    }

    // MARK: - Past days

    /// 今パネルに出す計画（過去の日を見ているならその日）
    public var shownPlan: DayPlan { viewingDay.flatMap { history[$0] } ?? plan }

    func dayPlan(_ day: String) -> DayPlan? { day == plan.day ? plan : history[day] }

    /// 記録の残っている一番古い日
    var oldestDay: String { pastDays.first ?? plan.day }

    /// 記録のある日（古い順、今日を含まない）
    private var pastDays: [String] {
        history.filter { $0.key < plan.day && !$0.value.isEmpty }.keys.sorted()
    }

    public var hasEarlierDay: Bool { pastDays.contains { $0 < (viewingDay ?? plan.day) } }

    public func showEarlierDay() {
        if let day = pastDays.last(where: { $0 < (viewingDay ?? plan.day) }) { viewingDay = day }
    }

    public func showLaterDay() {
        guard let current = viewingDay else { return }
        viewingDay = pastDays.first { $0 > current }  // 無ければ今日に戻る
    }

    public func showToday() { viewingDay = nil }

    /// タスクごとの作業秒数（残っている全日ぶん）
    public var workedSecondsByTask: [String: Int] {
        var result: [String: Int] = [:]
        for (_, day) in history {
            for slot in day.worked.values { result.merge(slot, uniquingKeysWith: +) }
            result.merge(day.creditTotals, uniquingKeysWith: +)
        }
        return result
    }

    /// 前に計画した日の、まだ終わっていないタスクと残りのマス数。今日すでに計画したものは除く
    public func leftovers(tasks: [TodoTask]) -> [(taskId: String, length: Int)] {
        guard let day = pastDays.last(where: { history[$0]?.blocks.isEmpty == false }),
              let past = history[day] else { return [] }
        let open = Set(tasks.filter { !$0.isCompleted }.map(\.id))
        let planned = Set(plan.blocks.map(\.taskId))
        var lengths: [String: Int] = [:]
        var order: [String] = []
        for block in past.blocks.sorted(by: { $0.startSlot < $1.startSlot })
        where open.contains(block.taskId) && !planned.contains(block.taskId) {
            if lengths[block.taskId] == nil { order.append(block.taskId) }
            lengths[block.taskId, default: 0] += block.length
        }
        return order.map { id in
            let workedSlots = past.workedSeconds(for: id) / (DayPlan.slotMinutes * 60)
            return (id, max(1, (lengths[id] ?? 1) - workedSlots))
        }
    }

    /// 前の日の残りを、今から先の空いているところへ順に置く
    /// - Returns: 置けた数
    @discardableResult
    public func placeLeftovers(tasks: [TodoTask]) -> Int {
        undoable {
            let startHour = UserDefaults.standard.object(forKey: Self.startHourKey) as? Int ?? Self.defaultStartHour
            var cursor = max(currentSlot, startHour * 4)
            var placed = 0
            for item in leftovers(tasks: tasks) {
                while cursor < DayPlan.slotsPerDay, isBusy(cursor) || plan.block(at: cursor) != nil { cursor += 1 }
                guard cursor < DayPlan.slotsPerDay else { break }
                let length = min(item.length, freeSlots(after: cursor, excluding: nil))
                let title = tasks.first { $0.id == item.taskId }?.title
                plan.blocks.append(
                    TimeBlock(taskId: item.taskId, startSlot: cursor, length: length, title: title, isDone: false))
                cursor += length
                placed += 1
            }
            if placed > 0 { save() }
            return placed
        }
    }

    /// slot から数えて、他のブロックか予定にぶつかるまで何マス空いているか
    private func freeSlots(after slot: Int, excluding blockId: String?) -> Int {
        let nextStart = (plan.blocks.filter { $0.id != blockId }.map(\.startSlot) + busy.map(\.startSlot))
            .filter { $0 > slot }
            .min() ?? DayPlan.slotsPerDay
        return nextStart - slot
    }

    // MARK: - Suggestion

    /// 今のマスに計画されているのに、別のタスクを選んでいるときの提案先
    /// 切り替えは提案に留める。作業中のタスクを時刻だけで勝手に差し替えない
    public func suggestion(currentTaskId: String?, tasks: [TodoTask]) -> (block: TimeBlock, task: TodoTask)? {
        guard let block = plan.block(at: currentSlot),
              block.id != dismissedSuggestionId,
              block.taskId != currentTaskId,
              let task = tasks.first(where: { $0.id == block.taskId && !$0.isCompleted }) else { return nil }
        return (block, task)
    }

    public func dismissSuggestion(blockId: String) {
        dismissedSuggestionId = blockId
    }

    // MARK: - Display range

    /// 表示する範囲（設定の時間帯を、計画・実績・現在時刻を含むよう広げる）
    public var visibleSlots: Range<Int> { visibleSlots(for: plan, isToday: true) }

    public func visibleSlots(for plan: DayPlan, isToday: Bool) -> Range<Int> {
        let defaults = UserDefaults.standard
        let startHour = defaults.object(forKey: Self.startHourKey) as? Int ?? Self.defaultStartHour
        let endHour = defaults.object(forKey: Self.endHourKey) as? Int ?? Self.defaultEndHour
        var lower = startHour * 4
        var upper = max(endHour, startHour + 1) * 4
        for block in plan.blocks {
            lower = min(lower, block.startSlot)
            upper = max(upper, block.endSlot)
        }
        for slot in Array(plan.worked.keys) + (plan.sessions ?? []).filter({ $0.seconds >= Self.minimumShownSeconds })
            .flatMap({ $0.span.secondsBySlot().keys }) {
            lower = min(lower, slot)
            upper = max(upper, slot + 1)
        }
        if isToday {
            lower = min(lower, currentSlot)
            upper = max(upper, currentSlot + 1)
        }
        // 時の区切りで揃える
        return (lower / 4 * 4)..<min(DayPlan.slotsPerDay, (upper + 3) / 4 * 4)
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        guard let decoded = try? JSONDecoder().decode([String: DayPlan].self, from: data) else {
            // このまま始めると次の保存で 30 日ぶんを上書きするので、元データは退避しておく（tasks.json と同じ扱い）
            let backupURL = storageURL.deletingLastPathComponent().appendingPathComponent("dayplans.corrupt.json")
            try? FileManager.default.removeItem(at: backupURL)
            try? FileManager.default.copyItem(at: storageURL, to: backupURL)
            return
        }
        history = decoded
        if let today = history[plan.day] { plan = today }
        plan.assignTints(paletteSize: Self.paletteSize)
    }

    private func save() {
        plan.assignTints(paletteSize: Self.paletteSize)
        history[plan.day] = plan
        // 古い日は落とす（日付キーは yyyy-MM-dd なので文字列比較で並ぶ）
        let keep = Set(history.keys.sorted().suffix(Self.historyDays))
        history = history.filter { keep.contains($0.key) }
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}
