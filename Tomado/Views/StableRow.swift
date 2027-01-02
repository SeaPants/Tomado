import SwiftUI

/// 中身を決める値（key）が変わったときだけ描き直す行。
/// 一覧の親はタイマーの 1 秒ごとにも描き直されるので、そのままでは件数に比例して重くなる。
/// 見た目に関わる値は、すべて key に入れること（入れ忘れると、変わっても古いまま残る）
struct StableRow<Key: Equatable, Content: View>: View, Equatable {
    nonisolated(unsafe) let key: Key  // 比べるだけで、書き換えない
    @ViewBuilder let content: () -> Content

    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}
