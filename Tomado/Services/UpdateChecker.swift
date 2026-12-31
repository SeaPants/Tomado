import AppKit

/// GitHub に新しい版が出ているかを 1 日 1 回見る。送るのは公開情報の問い合わせだけで、入れ替えは本人に任せる
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let enabledKey = "checkForUpdates"
    static let releasesPage = URL(string: "https://github.com/SeaPants/Tomado/releases/latest")!
    private static let endpoint = URL(string: "https://api.github.com/repos/SeaPants/Tomado/releases/latest")!
    private static let dismissedKey = "dismissedUpdate"
    private static let latestKey = "latestKnownVersion"
    private static let lastCheckKey = "lastUpdateCheck"
    private static let interval: TimeInterval = 86400

    /// 知らせる新しい版（無い・閉じたなら nil）
    @Published private(set) var available: String?
    private var timer: Timer?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    func start() {
        guard timer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
        timer.tolerance = 300
        self.timer = timer
        Task { await checkIfDue() }
    }

    private func checkIfDue() async {
        guard Self.isEnabled else { available = nil; return }
        let defaults = UserDefaults.standard
        let last = defaults.double(forKey: Self.lastCheckKey)
        if abs(Date().timeIntervalSince1970 - last) >= Self.interval, let latest = await Self.latestVersion() {
            defaults.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            defaults.set(latest, forKey: Self.latestKey)
        }
        // 前に見つけた版も、入れ替えるか閉じるまでは起動し直しても知らせる
        available = Self.versionToAnnounce(
            latest: defaults.string(forKey: Self.latestKey), current: Self.currentVersion,
            dismissed: defaults.string(forKey: Self.dismissedKey))
    }

    nonisolated static func versionToAnnounce(latest: String?, current: String, dismissed: String?) -> String? {
        guard let latest, isNewer(latest, than: current), latest != dismissed else { return nil }
        return latest
    }

    /// 同じ版はもう知らせない
    func dismiss() {
        UserDefaults.standard.set(available, forKey: Self.dismissedKey)
        available = nil
    }

    /// メニューから確かめたとき。結果を必ず返す
    func checkNow() async {
        let latest = await Self.latestVersion()
        let alert = NSAlert()
        if let latest, Self.isNewer(latest, than: Self.currentVersion) {
            alert.messageText = String(localized: "update.available \(latest)")
            alert.informativeText = String(localized: "update.how")
            alert.addButton(withTitle: String(localized: "update.open"))
            alert.addButton(withTitle: String(localized: "button.cancel"))
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Self.releasesPage) }
            return
        }
        alert.messageText = latest == nil
            ? String(localized: "update.failed") : String(localized: "update.latest \(Self.currentVersion)")
        alert.runModal()
    }

    private static func latestVersion() async -> String? {
        struct Release: Decodable { let tag_name: String }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(Release.self, from: data) else { return nil }
        return release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
    }

    nonisolated static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }
}
