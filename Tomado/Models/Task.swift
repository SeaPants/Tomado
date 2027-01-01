import Foundation

/// シンプルな優先度: ! !! !!!
public enum Priority: Int, Codable, CaseIterable, Sendable {
    case low = 1      // !
    case medium = 2   // !!
    case high = 3     // !!!

    public var symbol: String {
        switch self {
        case .low: return "!"
        case .medium: return "!!"
        case .high: return "!!!"
        }
    }
}

public struct TodoTask: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var priority: Priority
    public var isCompleted: Bool
    public var pomodoros: Int  // 実績ポモドーロ数
    /// 実際に作業した秒数。この項目ができる前のタスクは nil（そのときは回数を出す）
    public var workedSeconds: Int?
    public var createdAt: Date
    public var parentId: String?  // 親タスクのID（nilならルートタスク）
    public var indentLevel: Int   // インデントレベル（0=ルート）
    public var notes: String?     // タスクに付随するメモ（複数行可、改行区切り）
    /// 中断から戻ったとき、最初にすること（1 行）
    public var nextStep: String?
    /// 外のツールが付けた目印。同じものを 2 回取り込まないために使う
    public var key: String?

    public init(
        id: String = UUID().uuidString,
        title: String,
        priority: Priority = .medium,
        isCompleted: Bool = false,
        pomodoros: Int = 0,
        workedSeconds: Int? = nil,
        createdAt: Date = Date(),
        parentId: String? = nil,
        indentLevel: Int = 0,
        notes: String? = nil,
        nextStep: String? = nil,
        key: String? = nil
    ) {
        self.id = id
        self.title = title
        self.priority = priority
        self.isCompleted = isCompleted
        self.pomodoros = pomodoros
        self.workedSeconds = workedSeconds
        self.createdAt = createdAt
        self.parentId = parentId
        self.indentLevel = indentLevel
        self.notes = notes
        self.nextStep = nextStep
        self.key = key
    }

    public mutating func complete() {
        isCompleted = true
    }

    public mutating func addPomodoro() {
        pomodoros += 1
    }

    /// 行に出す実績。時間が分かればそれを、古いタスクは回数を出す
    public var effortLabel: String? {
        if let workedSeconds, workedSeconds >= 60 { return DayPlanFormat.duration(seconds: workedSeconds) }
        return pomodoros > 0 ? "\(pomodoros)×" : nil
    }

    /// ルートタスクかどうか
    public var isRoot: Bool {
        parentId == nil
    }
}
