import Foundation

/// 締切。題名の先頭に書いた日付（「1/15 レポート」）をそのまま締切として読む。
/// 別の項目に持たないので、題名を直せば締切も変わり、書き出しても失われない
public enum DueDate {
    private struct Written {
        var year: Int?
        let month: Int
        let day: Int
        let rest: String
    }

    /// 書いた日より少し前の日付は、来年ではなく「もう過ぎた締切」とみなす
    private static let pastDays = 60

    private static func parse(_ title: String) -> Written? {
        guard title.first?.isNumber == true, let match = title.firstMatch(
            of: #/^(?:(\d{4})[\/／\-年])?(\d{1,2})[\/／月](\d{1,2})日?(?:\s?[(（][日月火水木金土祝][)）])?(?:まで|締切|〆切?)?[\s　]+(?=\S)/#),
            let month = Int(match.2), let day = Int(match.3), (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        return Written(year: match.1.flatMap { Int($0) }, month: month, day: day, rest: String(title[match.range.upperBound...]))
    }

    /// - Parameter base: 題名を書いた日。年を省いた日付が、どの年のことかを決める
    static func date(in title: String, base: Date, calendar: Calendar = .current) -> Date? {
        parse(title).flatMap { resolve($0, base: base, calendar: calendar) }
    }

    private static func resolve(_ written: Written, base: Date, calendar: Calendar) -> Date? {
        func make(_ year: Int) -> Date? {
            let parts = DateComponents(year: year, month: written.month, day: written.day)
            guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == written.day else { return nil }
            return date
        }
        if let year = written.year { return make(year) }
        let year = calendar.component(.year, from: base)
        guard let oldest = calendar.date(byAdding: .day, value: -pastDays, to: calendar.startOfDay(for: base)) else { return nil }
        return (year - 1...year + 1).lazy.compactMap(make).first { $0 >= oldest }
    }

    static func titleWithoutDate(_ title: String) -> String { parse(title)?.rest ?? title }

    /// 打たれた題名を整える。「明日 …」は日付に直し、年を省くと別の年に読めてしまうときは年を足す
    static func normalize(_ title: String, createdAt: Date, replacing old: String? = nil, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if let match = title.firstMatch(of: #/^(今日|明日|明後日|today|tomorrow)(?:まで|締切)?[\s　]+(?=\S)/#.ignoresCase()) {
            let offset = ["今日": 0, "today": 0, "明日": 1, "tomorrow": 1, "明後日": 2][match.1.lowercased()] ?? 0
            let date = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))
            return setting(date, in: String(title[match.range.upperBound...]), createdAt: createdAt)
        }
        guard let written = parse(title), written.year == nil else { return title }
        // 日付を触っていなければ、いまの読みのまま
        if let before = old.flatMap(parse), before.month == written.month, before.day == written.day { return title }
        return setting(resolve(written, base: now, calendar: calendar), in: title, createdAt: createdAt)
    }

    /// 題名の締切を付け替える（nil なら外す）
    static func setting(_ date: Date?, in title: String, createdAt: Date) -> String {
        let rest = titleWithoutDate(title)
        guard let date else { return rest }
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let short = "\(parts.month ?? 1)/\(parts.day ?? 1) \(rest)"
        return self.date(in: short, base: createdAt) == calendar.startOfDay(for: date) ? short : "\(parts.year ?? 0)/\(short)"
    }

    static func daysLeft(until date: Date, now: Date = Date()) -> Int {
        let calendar = Calendar.current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}

extension TodoTask {
    /// 締切（題名の先頭の日付）
    public var due: Date? { DueDate.date(in: title, base: createdAt) }
    /// 日付を別に出すときの題名
    public var titleWithoutDue: String { due == nil ? title : DueDate.titleWithoutDate(title) }
}
