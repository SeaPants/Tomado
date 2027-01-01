import Foundation

/// 1 日を 15 分マス（96 個）に区切ったときの、計画ブロック 1 つ
public struct TimeBlock: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var taskId: String
    public var startSlot: Int  // 0 = 0:00〜0:15
    public var length: Int     // マス数（1 マス = 15 分）
    /// タスクが一覧から消えたあとも計画を読めるようにする控え
    public var title: String?
    public var isDone: Bool?

    public init(
        id: String = UUID().uuidString, taskId: String, startSlot: Int, length: Int,
        title: String? = nil, isDone: Bool? = nil
    ) {
        self.id = id
        self.taskId = taskId
        self.startSlot = startSlot
        self.length = length
        self.title = title
        self.isDone = isDone
    }

    public var endSlot: Int { startSlot + length }

    public func contains(_ slot: Int) -> Bool {
        slot >= startSlot && slot < endSlot
    }
}

/// カレンダーの予定で埋まっている時間帯（保存しない。毎回カレンダーから引く）
public struct BusyBlock: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let startSlot: Int
    public let endSlot: Int  // このマスは含まない

    public func contains(_ slot: Int) -> Bool {
        slot >= startSlot && slot < endSlot
    }
}

/// 時間の区間
public struct TimeSpan: Codable, Hashable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    /// 重なりとつながりをまとめる
    static func union(_ spans: [TimeSpan]) -> [TimeSpan] {
        var result: [TimeSpan] = []
        for span in spans.sorted(by: { $0.start < $1.start }) where span.end > span.start {
            if let last = result.last, span.start <= last.end {
                result[result.count - 1].end = max(last.end, span.end)
            } else {
                result.append(span)
            }
        }
        return result
    }

    /// spans から holes を除いた残り
    static func subtract(_ holes: [TimeSpan], from spans: [TimeSpan]) -> [TimeSpan] {
        union(holes).reduce(union(spans)) { rest, hole in
            rest.flatMap { span -> [TimeSpan] in
                guard hole.start < span.end, span.start < hole.end else { return [span] }
                return [TimeSpan(start: span.start, end: hole.start), TimeSpan(start: hole.end, end: span.end)]
                    .filter { $0.end > $0.start }
            }
        }
    }

    /// マスごとの秒数（区間は 1 日に収まっている前提）
    func secondsBySlot(calendar: Calendar = .current) -> [Int: Int] {
        let dayStart = calendar.startOfDay(for: start)
        let from = Int(start.timeIntervalSince(dayStart)), to = Int(end.timeIntervalSince(dayStart))
        let unit = DayPlan.slotMinutes * 60
        var result: [Int: Int] = [:]
        var cursor = from
        while cursor < to {
            let next = min(to, (cursor / unit + 1) * unit)
            result[min(cursor / unit, DayPlan.slotsPerDay - 1), default: 0] += next - cursor
            cursor = next
        }
        return result
    }
}

/// あるアプリで進めていた時間のひと続き（自動記録）。行き来しながら並行して進めるので、ほかのアプリの分と重なる
public struct AppSession: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let appId: String
    public let appName: String
    /// 窓のタイトル（選んだアプリだけ。作業の名前として使う）
    public var title: String?
    public var span: TimeSpan
    /// 振り分けた先（タスクか、いつもの作業）。1 つのアプリで複数のタスクを並行していることもある
    public var taskIds: [String]
    /// 入れていたが、消されたタスク。削除を取り消したら taskIds へ戻す
    public var released: [String]?

    public init(id: String = UUID().uuidString, appId: String, appName: String, title: String? = nil, span: TimeSpan, taskIds: [String] = []) {
        self.id = id
        self.appId = appId
        self.appName = appName
        self.title = title
        self.span = span
        self.taskIds = taskIds
    }

    /// 同じ作業かどうかを見分ける鍵
    public var key: String { Self.key(appId: appId, title: title) }
    public var name: String { title ?? appName }

    public static func key(appId: String, title: String?) -> String { title.map { appId + "\n" + $0 } ?? appId }

    public var seconds: Int { max(0, Int(span.end.timeIntervalSince(span.start))) }
}

/// ある 1 日の計画（どのマスで何をやるつもりか）と実績（どのマスで何を何秒やったか）
public struct DayPlan: Codable, Equatable, Sendable {
    public static let slotMinutes = 15
    public static let slotsPerDay = 24 * 60 / slotMinutes

    public var day: String  // yyyy-MM-dd（ローカル時刻）
    public var blocks: [TimeBlock]
    public var worked: [Int: [String: Int]]  // slot -> taskId -> 実作業秒数
    public var sessions: [AppSession]?  // アプリの自動記録
    public var timed: [String: [TimeSpan]]?  // taskId -> タイマーで測った区間（自動記録と二重に数えないため）
    public var credited: [Int: [String: Int]]?  // slot -> taskId -> 自動記録から振り分けた秒数（worked には含めない）
    public var delivered: [String: Int]?  // taskId -> credited のうち、タスクの作業時間に足し終えた秒数
    public var titles: [String: String]?  // taskId -> 題名。一覧から消したタスクも、振り返りで名前が分かるように
    public var finished: Set<String>?  // 完了してから片付けたタスク。やった記録なので、つながりを残す
    public var tints: [String: Int]?  // taskId -> 色の番号（その日のタスク同士でなるべく重ならないように割り当てる）

    public init(day: String, blocks: [TimeBlock] = [], worked: [Int: [String: Int]] = [:]) {
        self.day = day
        self.blocks = blocks
        self.worked = worked
    }

    public func block(at slot: Int) -> TimeBlock? {
        blocks.first { $0.contains(slot) }
    }

    /// そのマスで一番長く作業したタスク（実績の色付け用）
    public func dominantTask(at slot: Int) -> (taskId: String, seconds: Int)? {
        (worked[slot] ?? [:]).merging(credited?[slot] ?? [:], uniquingKeysWith: +)
            .max { ($0.value, $1.key) < ($1.value, $0.key) }.map { ($0.key, $0.value) }
    }

    /// 並行して進めた分は重ねて数える（1 時間に 3 件なら 3 時間）
    public var totalWorkedSeconds: Int {
        worked.values.reduce(0) { $0 + $1.values.reduce(0, +) } + creditTotals.values.reduce(0, +)
    }

    /// 自動記録から振り分けた秒数の、タスクごとの合計
    public var creditTotals: [String: Int] {
        (credited ?? [:]).values.reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) }
    }

    /// 振り分けから各タスクの時間を出し直す。重ねて数えるのはタスク同士だけで、
    /// 同じタスクの時間は、アプリが 2 つでも、タイマーと重なっても、二重に数えない
    public mutating func recredit() {
        var result: [Int: [String: Int]] = [:]
        let sessions = self.sessions ?? []
        for taskId in Set(sessions.flatMap(\.taskIds)) {
            let spans = sessions.filter { $0.taskIds.contains(taskId) }.map(\.span)
            for span in TimeSpan.subtract(timed?[taskId] ?? [], from: spans) {
                for (slot, seconds) in span.secondsBySlot() { result[slot, default: [:]][taskId, default: 0] += seconds }
            }
        }
        credited = result.isEmpty ? nil : result
    }

    public func workedSeconds(for taskId: String) -> Int {
        worked.values.reduce(0) { $0 + ($1[taskId] ?? 0) } + (creditTotals[taskId] ?? 0)
    }

    /// 実績のあるタスク
    public var workedTaskIds: Set<String> {
        worked.values.reduce(into: Set(creditTotals.keys)) { $0.formUnion($1.keys) }
    }

    /// まだタスクに入れていない自動記録
    public var unsortedSeconds: Int {
        (sessions ?? []).reduce(0) { $0 + ($1.taskIds.isEmpty ? $1.seconds : 0) }
    }

    public var isEmpty: Bool { blocks.isEmpty && worked.isEmpty && (sessions ?? []).isEmpty }

    /// まだ色の無いタスクに色を割り当てる。いつもの色が空いていればそれを、使われていれば空いている色を選ぶ
    public mutating func assignTints(paletteSize: Int) {
        let ids = blocks.sorted { $0.startSlot < $1.startSlot }.map(\.taskId)
            + worked.sorted { $0.key < $1.key }.flatMap { $0.value.keys.sorted() }
            + (sessions ?? []).flatMap(\.taskIds)
        var assigned = tints ?? [:]
        let active = Set(ids)
        for id in ids where assigned[id] == nil {
            var usage = Array(repeating: 0, count: paletteSize)
            for (other, index) in assigned where active.contains(other) && usage.indices.contains(index) {
                usage[index] += 1
            }
            let preferred = Self.preferredTint(for: id, paletteSize: paletteSize)
            let least = usage.min() ?? 0
            assigned[id] = (0..<paletteSize).map { (preferred + $0) % paletteSize }.first { usage[$0] == least }
        }
        if assigned != tints { tints = assigned }
    }

    /// 計画に無いときの色。String.hashValue は起動ごとに変わるので、自前の決定的なハッシュを使う
    public static func preferredTint(for taskId: String, paletteSize: Int) -> Int {
        var hash: UInt64 = 5381
        for byte in taskId.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return Int(hash % UInt64(paletteSize))
    }

    public var totalPlannedSlots: Int {
        blocks.reduce(0) { $0 + $1.length }
    }

    // MARK: - Calendar helpers

    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func slot(for date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return ((c.hour ?? 0) * 60 + (c.minute ?? 0)) / slotMinutes
    }

    public static func date(forKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// "9:15" のようなマス開始時刻の表記
    public static func label(for slot: Int) -> String {
        let minutes = slot * slotMinutes
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}

public enum DayPlanFormat {
    /// マスの始まりの時刻
    static func time(slot: Int) -> String { String(format: "%d:%02d", slot / 4, slot % 4 * 15) }

    /// 秒数を "1:20" / "45m" のような短い表記にする
    public static func duration(seconds: Int) -> String {
        let minutes = seconds / 60
        return minutes >= 60 ? String(format: "%d:%02d", minutes / 60, minutes % 60) : "\(minutes)m"
    }
}
