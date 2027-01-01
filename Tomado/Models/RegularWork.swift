import Foundation

/// いつもの作業（メール、開発など）。終わりが無いのでタスクにはせず、自動記録の入れ先としてだけ使う。
/// 記録には、タスクの ID と同じ欄に、この ID を入れる
struct RegularWork: Codable, Identifiable, Equatable {
    private static let prefix = "regular:"
    static let symbol = "repeat"

    let id: String
    var name: String
    var apps: [String] = []  // ここへ自動で入るアプリ
    /// 一覧から外したもの。これまでの記録で名前が分かるように残す
    var isRemoved: Bool?

    static func isId(_ id: String) -> Bool { id.hasPrefix(prefix) }

    // MARK: - 保存

    static let storageKey = "regularWork"

    static var all: [RegularWork] {
        get {
            UserDefaults.standard.data(forKey: storageKey)
                .flatMap { try? JSONDecoder().decode([RegularWork].self, from: $0) } ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: storageKey) }
    }

    static var active: [RegularWork] { all.filter { $0.isRemoved != true } }

    static func name(of id: String) -> String? { isId(id) ? all.first { $0.id == id }?.name : nil }

    /// 同じ名前のものがあれば、それを使う（外したものなら戻す）。振り返りで同じ名前が 2 行に割れないように
    @discardableResult
    static func add(_ name: String) -> String {
        var list = all
        if let index = list.firstIndex(where: { $0.name == name }) {
            list[index].isRemoved = nil
            all = list
            return list[index].id
        }
        let work = RegularWork(id: prefix + UUID().uuidString, name: name)
        all = list + [work]
        return work.id
    }

    static func rename(_ id: String, to name: String) { update(id) { $0.name = name } }

    static func remove(_ id: String) {
        update(id) {
            $0.apps = []
            $0.isRemoved = true
        }
    }

    // MARK: - アプリとの対応

    static func id(forApp appId: String) -> String? { active.first { $0.apps.contains(appId) }?.id }

    /// 1 つのアプリが自動で入るのは、1 つの作業だけ
    static func setApp(_ appId: String, to id: String?) {
        all = all.map { work in
            var work = work
            work.apps.removeAll { $0 == appId }
            if work.id == id { work.apps.append(appId) }
            return work
        }
    }

    private static func update(_ id: String, _ change: (inout RegularWork) -> Void) {
        var list = all
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        all = list
    }
}
