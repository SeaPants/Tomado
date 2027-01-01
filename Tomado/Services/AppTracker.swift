import AppKit
import Combine
import SwiftUI

/// Tomado の起動中、前面にあるアプリを見て、どのアプリで作業を進めていたかを自動で記録する。
/// 読むのはアプリの名前と、選んだアプリの窓のタイトルだけで、画面の中身は見ない
@MainActor
final class AppTracker {
    static let shared = AppTracker()

    struct App: Equatable {
        let id: String
        let name: String
        var title: String?
        var key: String { AppSession.key(appId: id, title: title) }
    }

    static let enabledKey = "appTracking"
    static let idleMinutesKey = "appTrackingIdleMinutes"
    static let defaultIdleMinutes = 10
    private static let rulesKey = "appTrackingRules"  // アプリ（＋改行＋タイトルに含む言葉） -> 振り分け先
    private static let excludedKey = "appTrackingExcluded"  // アプリ -> 名前

    /// この間に戻ってくれば、離れていた間も進めていたとみなす（AI やビルドを待ちながら別の作業をするため）
    static let returnWindow: TimeInterval = 15 * 60
    /// 前面にいた時間がこれに満たなければ、通りがかっただけとみなして残さない
    static let minimumForeground: TimeInterval = 60
    /// 短く見ただけの窓は、これだけ離れたらアプリ名の記録へまとめる
    private static let briefWindow: TimeInterval = 2 * 60
    private static let sleepThreshold: TimeInterval = 60
    private static let interval: TimeInterval = 15
    private static let titleInterval: TimeInterval = 5  // タブの切り替えは通知が来ないので、こまめに見る

    var clock = PomodoroTimer.Clock()
    var frontmost: () -> App? = {
        guard let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular,
              let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
        return App(id: id, name: app.localizedName ?? id, title: WindowTitles.front(of: app))
    }

    private struct Open {
        var session: AppSession
        var foreground: TimeInterval
        var isSaved = false
        var isDirty = true
    }

    private weak var planner: DayPlanner?
    private weak var taskList: TaskListViewModel?
    private var open: [String: Open] = [:]
    private var current: App?
    private var last: Date?
    private var lastOffset: TimeInterval = 0
    private var ticker: Timer?
    private var activation: NSObjectProtocol?
    private var taskSubscription: AnyCancellable?

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    func attach(planner: DayPlanner, taskList: TaskListViewModel) {
        self.planner = planner
        self.taskList = taskList
        taskSubscription = taskList.$taskList.sink { [weak self] list in self?.closeFinished(tasks: list.tasks) }
        forgetFinishedRules()
        apply()
    }

    /// 設定のオン・オフに合わせる
    func apply() {
        if Self.isEnabled, ticker == nil {
            restart()
            let ticker = Timer(timeInterval: Self.titleInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(ticker, forMode: .common)
            self.ticker = ticker
            activation = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.advance() } }
        } else if !Self.isEnabled, let ticker {
            finish()
            ticker.invalidate()
            self.ticker = nil
            if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
            activation = nil
        }
    }

    private func restart() {
        let now = clock.now()
        last = now
        lastOffset = now.timeIntervalSince1970 - clock.uptime()
        current = frontmost()
        open = [:]
    }

    /// 終わるとき（終了・オフ）に、まだ渡していない分を残す
    func finish() {
        if ticker != nil { advance() }
        push(force: true)
        planner?.deliverCredits(force: true)
        planner?.saveNow()
        open = [:]
        last = nil
    }

    /// 前面の窓が変わったか、しばらく経ったときだけ進める
    private func tick() {
        guard let last, frontmost() == current, clock.now().timeIntervalSince(last) < Self.interval else {
            advance()
            return
        }
    }

    /// 前に見てから今までを、その間前面にいたアプリに付ける
    func advance() {
        let now = clock.now()
        let offset = now.timeIntervalSince1970 - clock.uptime()
        defer {
            last = now
            lastOffset = offset
            current = frontmost()
        }
        guard let last else { return }
        // スリープと日付の変わり目は、そこで区切る
        let isNewDay = DayPlan.dayKey(for: last) != DayPlan.dayKey(for: now)
        if offset - lastOffset > Self.sleepThreshold || isNewDay {
            push(force: true)
            open = [:]
            if isNewDay { forgetFinishedRules() }
            return
        }
        let limit = UserDefaults.standard.object(forKey: Self.idleMinutesKey) as? Int ?? Self.defaultIdleMinutes
        let idle = clock.idleSeconds()
        if idle >= Double(limit * 60) {
            leave(at: now.addingTimeInterval(-idle))
            return
        }
        if let current, !Self.excluded.keys.contains(current.id) { use(current, from: last, to: now) }
        push(force: false)
    }

    private func use(_ app: App, from start: Date, to end: Date) {
        let seconds = end.timeIntervalSince(start)
        guard seconds > 0 else { return }
        if var item = open[app.key], start.timeIntervalSince(item.session.span.end) <= Self.returnWindow {
            item.session.span.end = end
            item.foreground += seconds
            item.isDirty = true
            open[app.key] = item
        } else {
            if let old = open.removeValue(forKey: app.key) { close(old) }
            open[app.key] = Open(
                session: AppSession(
                    appId: app.id, appName: app.name, title: app.title, span: TimeSpan(start: start, end: end)),
                foreground: seconds)
        }
    }

    /// 終わった記録を片付ける。短すぎて名前を残さない窓の分は、消さずにアプリ名の記録へまとめる
    private func close(_ item: Open) {
        guard item.session.title != nil, !item.isSaved, item.foreground < Self.minimumForeground else {
            save([item])
            return
        }
        let appId = item.session.appId, span = item.session.span
        if var base = open[appId], span.start.timeIntervalSince(base.session.span.end) <= Self.returnWindow {
            base.session.span.start = min(base.session.span.start, span.start)
            base.session.span.end = max(base.session.span.end, span.end)
            base.foreground += item.foreground
            base.isDirty = true
            open[appId] = base
        } else {
            if let old = open[appId] { save([old]) }
            open[appId] = Open(
                session: AppSession(appId: appId, appName: item.session.appName, span: span), foreground: item.foreground)
        }
    }

    /// 席を離れた。最後に触ったところまでで締める
    private func leave(at time: Date) {
        guard !open.isEmpty else { return }
        for (id, item) in open where item.session.span.end > time {
            open[id]?.session.span.end = max(time, item.session.span.start)
            open[id]?.isDirty = true
        }
        push(force: true)
        open = [:]
    }

    /// 計画へ渡す。メニューを開いている間は、描き直しで閉じてしまわないよう待つ
    private func push(force: Bool) {
        guard force || !MenuTracking.shared.isOpen else { return }
        let now = clock.now()
        let ended = open.values
            .filter { item in
                let wait = item.isSaved || item.foreground >= Self.minimumForeground ? Self.returnWindow : Self.briefWindow
                return item.session.title != nil && (force || now.timeIntervalSince(item.session.span.end) > wait)
            }
            .sorted { $0.session.span.start < $1.session.span.start }
        for item in ended {
            open[item.session.key] = nil
            close(item)
        }
        save(open.values.filter(\.isDirty))
        for id in open.keys where (open[id]?.foreground ?? 0) >= Self.minimumForeground {
            open[id]?.isSaved = true
            open[id]?.isDirty = false
        }
    }

    private func save(_ items: [Open]) {
        planner?.upsertSessions(
            items.filter { $0.foreground >= Self.minimumForeground }
                .map { item in
                    var session = item.session
                    if !item.isSaved { session.taskIds = destinations(for: session) }
                    return session
                }
                .sorted { $0.span.start < $1.span.start })
    }

    // MARK: 振り分けの決まり

    // 窓とタスクの対応は、そのタスクが終わるまでの一時的なもの。溜めないので、設定画面にも出さない。
    // ずっと続くのは、アプリと「いつもの作業」の対応だけ（RegularWork）

    static var rules: [String: [String]] {
        get { UserDefaults.standard.dictionary(forKey: rulesKey) as? [String: [String]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: rulesKey) }
    }

    static var excluded: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: excludedKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: excludedKey) }
    }

    /// 鍵はアプリ、またはアプリ＋タイトルに含む言葉
    func rule(for key: String) -> [String] { Self.rules[key] ?? [] }

    func setRule(_ taskIds: [String], for key: String) {
        Self.rules[key] = taskIds.isEmpty ? nil : taskIds
    }

    static func parts(of key: String) -> (appId: String, match: String?) {
        guard let index = key.firstIndex(of: "\n") else { return (key, nil) }
        return (String(key[..<index]), String(key[key.index(after: index)...]))
    }

    /// もう効かない対応を捨てる。完了を取り消したときに元へ戻れるよう、完了した時ではなく、起動時と日付の変わり目に行う。
    /// タイトルごとの「いつもの作業」も、ここで終わる
    private func forgetFinishedRules() {
        let tasks = taskList?.taskList.tasks ?? []
        guard !tasks.isEmpty else { return }  // 読み込めなかっただけかもしれない
        let live = Set(tasks.filter { !$0.isCompleted }.map(\.id))
        let kept = Self.rules.mapValues { $0.filter(live.contains) }.filter { !$0.value.isEmpty }
        if kept != Self.rules { Self.rules = kept }
    }

    /// 入れる先。終わっていないタスクとの対応（長い言葉＝細かいものを優先し、最後にアプリ全体）が無ければ、いつもの作業
    private func destinations(for session: AppSession) -> [String] {
        let live = Set((taskList?.taskList.tasks ?? []).filter { !$0.isCompleted }.map(\.id) + RegularWork.active.map(\.id))
        let matched = Self.rules
            .compactMap { key, ids -> (length: Int, ids: [String])? in
                let (appId, match) = Self.parts(of: key)
                let ids = ids.filter(live.contains)
                guard appId == session.appId, !ids.isEmpty else { return nil }
                guard let match else { return (0, ids) }
                return session.title?.localizedCaseInsensitiveContains(match) == true ? (match.count, ids) : nil
            }
            .max { $0.length < $1.length }?.ids
        return matched ?? RegularWork.id(forApp: session.appId).map { [$0] } ?? []
    }

    /// 終わったタスクに時間が入り続けないよう、そこで区切る。続きは新しい記録になる
    private func closeFinished(tasks: [TodoTask]) {
        guard !open.isEmpty else { return }
        let live = Set(tasks.filter { !$0.isCompleted }.map(\.id))
        for (key, item) in open where item.isSaved {
            let assigned = planner?.session(id: item.session.id)?.taskIds ?? []
            if assigned.contains(where: { !live.contains($0) && !RegularWork.isId($0) }) { split(key) }
        }
    }

    /// 今の記録をここで終え、続きを別の記録にする
    func split(_ key: String) { open[key] = nil }

    /// アプリの、すべての窓について区切る
    func splitAll(of appId: String) { open = open.filter { $0.value.session.appId != appId } }
}

/// アイコンの絵。見つからなければ代わりの記号
struct AppIconView: View {
    let appId: String
    var body: some View {
        if let icon = AppIcons.icon(for: appId) {
            Image(nsImage: icon).resizable()
        } else {
            Image(systemName: "app").resizable().foregroundColor(.secondary)
        }
    }
}

/// アプリのアイコン（引くたびにディスクを見ないよう覚えておく）
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage?] = [:]

    static func name(for appId: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appId) else { return appId }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func icon(for appId: String) -> NSImage? {
        if let cached = cache[appId] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appId)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        cache[appId] = .some(icon)
        return icon
    }
}
