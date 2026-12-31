import AppKit

/// 前面の窓のタイトル。選んだアプリのものだけを読む。
/// macOS は「画面収録」の許可が無いとほかのアプリのタイトルを渡さない（画面そのものは撮らない）
enum WindowTitles {
    private static let appsKey = "appTrackingTitled"  // タイトルも読むアプリ -> 名前

    static var apps: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: appsKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: appsKey) }
    }

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// 初回は macOS が確認を出す。二度目からは出ないので、設定の画面を開く
    static func requestAccess() {
        guard !CGRequestScreenCaptureAccess(),
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        else { return }
        NSWorkspace.shared.open(url)
    }

    static func front(of app: NSRunningApplication) -> String? {
        guard let id = app.bundleIdentifier, apps[id] != nil, isAllowed,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        // 手前から並んでいる
        let title = windows.lazy
            .filter { $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { $0[kCGWindowName as String] as? String }
            .first { !$0.isEmpty }
        return title.flatMap { clean($0, appName: app.localizedName ?? "") }
    }

    private static let privateMarks = [
        "(Private)", "(Incognito)", "InPrivate", "Private Browsing", "(プライベート)", "(シークレット)",
        "プライベートブラウズ", "プライベートウィンドウ",
    ]

    /// 同じ作業が別の名前に割れないよう、動く記号や件数、ホスト名、アプリ名を除く
    static func clean(_ raw: String, appName: String) -> String? {
        // プライベートウィンドウだと分かるものは残さない
        guard !privateMarks.contains(where: raw.contains) else { return nil }
        var title = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        title = title.replacingOccurrences(of: #"^\(\d+\+?\)\s*"#, with: "", options: .regularExpression)
        title = title.replacingOccurrences(of: #"^[^\s:]+\.local: "#, with: "", options: .regularExpression)
        // 「⠂ 」「✳ 」のような、進み具合で変わる印
        title = title.replacingOccurrences(of: #"^[\p{So}\p{Sk}•·*●○]+\s+"#, with: "", options: .regularExpression)
        for separator in [" - ", " — ", " – "] {
            if let range = title.range(of: separator, options: .backwards), !appName.isEmpty {
                let tail = title[range.upperBound...]
                if tail == appName || appName.hasPrefix(tail + " ") { title = String(title[..<range.lowerBound]) }
            }
        }
        title = String(title.prefix(120)).trimmingCharacters(in: .whitespaces)
        return title.isEmpty || title == appName ? nil : title
    }
}
