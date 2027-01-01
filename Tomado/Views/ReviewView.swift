import AppKit
import SwiftUI

/// 記録を振り返る窓
@MainActor
final class ReviewWindowController {
    static let shared = ReviewWindowController()
    private var window: NSWindow?

    func show() {
        guard let delegate = TomadoAppDelegate.shared else { return }
        if window == nil {
            let host = NSHostingController(
                rootView: ReviewView(planner: delegate.dayPlanner, taskListVM: delegate.taskListViewModel))
            let window = NSWindow(contentViewController: host)
            window.title = String(localized: "review.title")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 480, height: 560))
            window.contentMinSize = NSSize(width: 400, height: 360)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// 期間の中の 1 行。タスクか、まだタスクに入れていない作業
struct ReviewItem: Identifiable {
    let id: String
    let title: String
    let seconds: Int
    var sessions: [AppSession] = []  // タスクに入れていない作業だけ

    var isUnsorted: Bool { !sessions.isEmpty }
    var isRegular: Bool { RegularWork.isId(id) }

    static func items(in plans: [DayPlan], tasks: [TodoTask]) -> [ReviewItem] {
        var seconds: [String: Int] = [:]
        var titles: [String: String] = [:]
        for plan in plans {
            for id in plan.workedTaskIds {
                seconds[id, default: 0] += plan.workedSeconds(for: id)
                if let title = plan.titles?[id] { titles[id] = title }
            }
        }
        let finished = plans.reduce(into: Set<String>()) { $0.formUnion($1.finished ?? []) }
        // 消したタスクでも、タイマーで測った時間は残る。今は無いものだと分かるように出す
        let live = Set(tasks.map(\.id))
        for (id, title) in titles where !live.contains(id) && !finished.contains(id) {
            titles[id] = String(localized: "review.removed \(title)")
        }
        for task in tasks { titles[task.id] = task.title }
        for work in RegularWork.all { titles[work.id] = work.name }
        let sorted = seconds.filter { $0.value >= 60 }.map { id, value in
            ReviewItem(id: id, title: titles[id] ?? String(localized: "review.deletedTask"), seconds: value)
        }
        let waiting: [AppSession] = plans.flatMap { $0.sessions ?? [] }.filter { $0.taskIds.isEmpty }
        let unsorted: [ReviewItem] = Dictionary(grouping: waiting, by: \.key)
            .map { key, sessions in
                ReviewItem(
                    id: "app:" + key, title: sessions[0].name, seconds: sessions.reduce(0) { $0 + $1.seconds },
                    sessions: sessions.sorted { $0.span.start < $1.span.start })
            }
        return (sorted + unsorted).sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
    }
}

struct ReviewView: View {
    enum Span: Int { case day = 1, week = 7 }

    @ObservedObject var planner: DayPlanner
    @ObservedObject var taskListVM: TaskListViewModel
    @State var span: Span = .day
    @State var anchor = Date()
    @State private var hoveredDay: String?

    // タスクは 1 色、まだ入れていないものは灰色。どのタスクかは下の一覧が名前で示す
    private static let taskColor = Color.accentColor
    private static let unsortedColor = Color.gray.opacity(0.55)

    private var days: [Date] {
        let calendar = Calendar.current
        let start = span == .day
            ? calendar.startOfDay(for: anchor)
            : calendar.dateInterval(of: .weekOfYear, for: anchor)?.start ?? calendar.startOfDay(for: anchor)
        return (0..<span.rawValue).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        let plans = days.compactMap { planner.dayPlan(DayPlan.dayKey(for: $0)) }
        let items = ReviewItem.items(in: plans, tasks: taskListVM.taskList.tasks)
        VStack(alignment: .leading, spacing: 12) {
            header
            Text(String(
                localized:
                    "review.total \(DayPlanFormat.duration(seconds: plans.reduce(0) { $0 + $1.totalWorkedSeconds })) \(DayPlanFormat.duration(seconds: plans.reduce(0) { $0 + $1.unsortedSeconds }))"))
                .font(.system(size: 20, weight: .light))
            if span == .week { weekChart }
            Divider()
            if items.isEmpty {
                Text(String(localized: "review.empty"))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let longest = items.first?.seconds ?? 1
                ScrollView {
                    VStack(spacing: 10) { ForEach(items) { row($0, longest: longest) } }
                        .padding(.trailing, 6)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Picker("", selection: $span) {
                Text(String(localized: "review.day")).tag(Span.day)
                Text(String(localized: "review.week")).tag(Span.week)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer()
            Button { move(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(DayPlan.dayKey(for: days[0]) <= planner.oldestDay)
                .accessibilityLabel(String(localized: "planner.earlier"))
            Text(periodLabel).monospacedDigit().fixedSize().frame(minWidth: 100)
            Button { move(1) } label: { Image(systemName: "chevron.right") }
                .disabled(days.last.map { DayPlan.dayKey(for: $0) >= planner.plan.day } ?? true)
                .accessibilityLabel(String(localized: "planner.later"))
            Button(String(localized: "planner.title")) { anchor = Date() }
        }
    }

    private var periodLabel: String {
        guard span == .week, let last = days.last else {
            return days[0].formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated))
        }
        let style = Date.FormatStyle.dateTime.month(.defaultDigits).day()
        return days[0].formatted(style) + " – " + last.formatted(style)
    }

    private func move(_ direction: Int) {
        anchor = Calendar.current.date(byAdding: .day, value: direction * span.rawValue, to: anchor) ?? anchor
    }

    /// 日ごとの合計。押すとその日を開く
    private var weekChart: some View {
        let bars = days.map { day -> (day: Date, task: Int, unsorted: Int) in
            let plan = planner.dayPlan(DayPlan.dayKey(for: day))
            return (day, plan?.totalWorkedSeconds ?? 0, plan?.unsortedSeconds ?? 0)
        }
        let top = max(1, bars.map { $0.task + $0.unsorted }.max() ?? 1)
        let height: CGFloat = 90
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(bars, id: \.day) { bar in
                    let key = DayPlan.dayKey(for: bar.day)
                    let total = bar.task + bar.unsorted
                    Button {
                        anchor = bar.day
                        span = .day
                    } label: {
                        VStack(spacing: 3) {
                            Text(total >= 60 ? DayPlanFormat.duration(seconds: total) : " ")
                                .font(.system(size: 10)).monospacedDigit().foregroundColor(.secondary)
                            VStack(spacing: 2) {
                                if bar.unsorted >= 60 {
                                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                                        .fill(Self.unsortedColor)
                                        .frame(height: max(2, height * CGFloat(bar.unsorted) / CGFloat(top)))
                                }
                                if bar.task >= 60 {
                                    let radius: CGFloat = bar.unsorted >= 60 ? 0 : 4
                                    UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
                                        .fill(Self.taskColor)
                                        .frame(height: max(2, height * CGFloat(bar.task) / CGFloat(top)))
                                }
                            }
                            .frame(width: 22, height: height + 2, alignment: .bottom)
                            .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 40, height: 1) }
                            Text(bar.day.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.system(size: 10))
                                .fontWeight(key == planner.plan.day ? .bold : .regular)
                                .foregroundColor(key == planner.plan.day ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .background(Color.primary.opacity(hoveredDay == key ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveredDay = $0 ? key : (hoveredDay == key ? nil : hoveredDay) }
                    .help(chartHelp(bar.day, task: bar.task, unsorted: bar.unsorted))
                    .accessibilityLabel(chartHelp(bar.day, task: bar.task, unsorted: bar.unsorted))
                }
            }
            HStack(spacing: 12) {
                legend(Self.taskColor, String(localized: "review.tasks"))
                legend(Self.unsortedColor, String(localized: "review.unsorted"))
            }
        }
    }

    private func chartHelp(_ day: Date, task: Int, unsorted: Int) -> String {
        let total = String(localized: "review.total \(DayPlanFormat.duration(seconds: task)) \(DayPlanFormat.duration(seconds: unsorted))")
        return day.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated)) + "\n" + total
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(text).font(.system(size: 10)).foregroundColor(.secondary)
        }
    }

    private func row(_ item: ReviewItem, longest: Int) -> some View {
        HStack(spacing: 8) {
            Group {
                if let first = item.sessions.first {
                    AppIconView(appId: first.appId)
                } else {
                    Image(systemName: item.isRegular ? RegularWork.symbol : "checklist").foregroundColor(Self.taskColor)
                }
            }
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.title).lineLimit(1).help(item.title)
                    Spacer(minLength: 4)
                    Text(DayPlanFormat.duration(seconds: item.seconds)).monospacedDigit().foregroundColor(.secondary)
                }
                GeometryReader { geo in
                    UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3)
                        .fill(item.isUnsorted ? Self.unsortedColor : Self.taskColor)
                        .frame(width: max(2, geo.size.width * CGFloat(item.seconds) / CGFloat(max(1, longest))))
                }
                .frame(height: 5)
            }
            if item.isUnsorted {
                SessionButton(sessions: item.sessions, planner: planner, taskListVM: taskListVM) {
                    Text(String(localized: "track.choose")).font(.system(size: 11))
                }
                .buttonStyle(.bordered)
            }
        }
        .font(.system(size: 12))
    }
}
