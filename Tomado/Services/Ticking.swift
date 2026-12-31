import AppKit
import SwiftUI

/// 1 秒ごとに変わる数字だけを流す。これを画面全体が見ると毎秒ぜんぶ描き直しになり、
/// 開いているメニューまで閉じてしまうので、数字を出す部分（Ticking）だけが見る
@MainActor
public final class SecondsClock: ObservableObject {
    @Published public internal(set) var seconds = 0
}

/// 秒の表示だけを描き直すための入れ物
struct Ticking<Content: View>: View {
    @ObservedObject var clock: SecondsClock
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// メニューが開いている間かどうか。開いている間に中身を描き直すと、選んでいる途中のメニューが閉じる
@MainActor
final class MenuTracking {
    static let shared = MenuTracking()
    private(set) var isOpen = false

    private init() {
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isOpen = open }
            }
        }
    }
}
