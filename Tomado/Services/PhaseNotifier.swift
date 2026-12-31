import AppKit
import UserNotifications

/// フェーズの区切りを通知で知らせる（設定でオンにしたときと、音を止めている通話中）。Tomado を見ている間は出さない
@MainActor
enum PhaseNotifier {
    static let enabledKey = "notifyPhaseEnd"

    /// - Returns: 許可されたら true
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
    }

    /// 通話中の通知に要る許可を、まだ聞いていなければ聞く。通話の最中には聞かない
    static func preparePermissionForCalls() {
        guard MicrophoneMonitor.isQuietEnabled, !MicrophoneMonitor.isInUse else { return }
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            if status == .notDetermined { _ = await requestPermission() }
        }
    }

    static func notify(entering phase: PomodoroTimer.Phase, taskTitle: String?, isAwaitingReturn: Bool) {
        let isQuietCall = MicrophoneMonitor.isQuietEnabled && MicrophoneMonitor.isInUse
        guard UserDefaults.standard.bool(forKey: enabledKey) || isQuietCall, !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        switch phase {
        case .work:
            content.title = String(localized: "notify.work")
            content.body = isAwaitingReturn ? String(localized: "phase.awaiting") : (taskTitle ?? "")
        case .break_: content.title = String(localized: "notify.break")
        case .longBreak: content.title = String(localized: "notify.longBreak")
        }
        // 音はタイマー側で鳴らす。ID を固定して、古い区切りの通知を溜めない
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "phase", content: content, trigger: nil))
    }
}
