import Foundation

/// 2.0 までの識別子（com.example.Tomado）で保存したタスク・記録・設定を引き継ぐ。
/// サンドボックスのアプリは識別子ごとに保存場所が分かれるので、変えた後の最初の起動で一度だけ写す。
/// 元のファイルは読むだけで、消さない
enum LegacyData {
    enum Outcome { case nothing, copied, unreadable }

    static let oldBundleId = "com.example.Tomado"
    private static let doneKey = "legacyDataChecked"
    private static let retryKey = "legacyDataRetry"
    private(set) static var outcome = Outcome.nothing

    /// タスクや設定を読み始める前に呼ぶ
    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard Bundle.main.bundleIdentifier != oldBundleId, !defaults.bool(forKey: doneKey) else { return }
        let target = FileManager.default.appStorageURL()
        let isInUse = FileManager.default.fileExists(atPath: target.appendingPathComponent("tasks.json").path)
        // 新しい識別子で使い始めていたら上書きしない（読み直しを頼まれたときは別）
        guard !isInUse || defaults.bool(forKey: retryKey) else { return finish() }
        outcome = migrate(from: oldLibrary, to: target, defaults: defaults)
        if outcome != .unreadable { finish() }
    }

    /// 読めなかったとき、次の起動でもう一度試す
    static func retryOnNextLaunch() { UserDefaults.standard.set(true, forKey: retryKey) }

    /// 引き継がずに始める
    static func finish() {
        UserDefaults.standard.set(true, forKey: doneKey)
        UserDefaults.standard.removeObject(forKey: retryKey)
    }

    static func migrate(from library: URL, to target: URL, defaults: UserDefaults) -> Outcome {
        let files = FileManager.default
        let source = library.appendingPathComponent("Application Support/com.tomado.app", isDirectory: true)
        do {
            let names = try files.contentsOfDirectory(atPath: source.path)
            // 途中で失敗しても半端な状態を残さないよう、全部読めてから書く
            let contents = try names.filter { $0.hasSuffix(".json") }.map {
                ($0, try Data(contentsOf: source.appendingPathComponent($0)))
            }
            let settings = try? Data(contentsOf: library.appendingPathComponent("Preferences/\(oldBundleId).plist"))
            for (name, data) in contents {
                try data.write(to: target.appendingPathComponent(name), options: .atomic)
            }
            let values = settings.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
            for (key, value) in values as? [String: Any] ?? [:] { defaults.set(value, forKey: key) }
            return .copied
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .nothing
        } catch {
            return .unreadable
        }
    }

    /// サンドボックスの中では NSHomeDirectory() が自分の保存場所を指すので、本当のホームから組み立てる
    private static var oldLibrary: URL {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir }.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Containers/\(oldBundleId)/Data/Library")
    }
}
