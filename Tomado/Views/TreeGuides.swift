import SwiftUI

/// 階層の線。親から子へ途切れずにつなぎ、枝の終わりは「└」で閉じる
struct TreeGuides: View {
    /// 各階層について、この行より下にも同じ枝が続くか（最後の要素がこの行自身の枝）
    let continues: [Bool]
    /// 行の上端から題名の中央まで
    let titleY: CGFloat
    let leading: CGFloat
    let step: CGFloat

    var body: some View {
        if !continues.isEmpty {
            Canvas { ctx, size in
                var path = Path()
                for (level, goesOn) in continues.enumerated() {
                    let x = leading + CGFloat(level) * step
                    let isOwnBranch = level == continues.count - 1
                    if goesOn {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    guard isOwnBranch else { continue }
                    let radius: CGFloat = goesOn ? 0 : 4
                    if !goesOn {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: titleY - radius))
                        path.addQuadCurve(
                            to: CGPoint(x: x + radius, y: titleY), control: CGPoint(x: x, y: titleY))
                    } else {
                        path.move(to: CGPoint(x: x, y: titleY))
                    }
                    path.addLine(to: CGPoint(x: x + 9, y: titleY))
                }
                ctx.stroke(path, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// 表示順の階層から、各行の線を求める
    static func continuations(levels: [Int]) -> [[Bool]] {
        var result = Array(repeating: [Bool](), count: levels.count)
        var open: [Bool] = []  // 下から見て、この階層の枝がまだ続くか
        for index in levels.indices.reversed() {
            let level = max(0, levels[index])
            while open.count <= level { open.append(false) }
            // 自分より深い枝は、ここで始まる（上の行には続かない）
            for deeper in open.indices where deeper > level { open[deeper] = false }
            result[index] = level == 0 ? [] : Array(open[1...level])
            open[level] = true
        }
        return result
    }
}
