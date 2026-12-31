import EventKit
import SwiftUI

/// タスクの色。隣り合うブロックが同じ優先度でも見分けられるよう、優先度とは別の色を使う
/// 現在時刻の線と紛れる赤は入れない。似た色（青と藍、橙と茶）は離して並べる
enum TaskTint {
    static let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]

    static func color(for taskId: String, in plan: DayPlan) -> Color {
        let index = plan.tints?[taskId] ?? DayPlan.preferredTint(for: taskId, paletteSize: palette.count)
        return palette[index % palette.count]
    }
}

extension DayPlanner {
    /// 「タスク 1:20 ＋ 未整理 16m · 計画 3:00」。未整理は、まだタスクに入れていない自動記録
    func summary(of plan: DayPlan) -> String {
        let worked = DayPlanFormat.duration(seconds: plan.totalWorkedSeconds)
        let planned = DayPlanFormat.duration(seconds: plan.totalPlannedSlots * DayPlan.slotMinutes * 60)
        guard plan.unsortedSeconds >= 60 else { return String(localized: "planner.summary \(worked) \(planned)") }
        let unsorted = DayPlanFormat.duration(seconds: plan.unsortedSeconds)
        return String(localized: "planner.summaryUnsorted \(worked) \(unsorted) \(planned)")
    }
}

// MARK: - Strip

/// タイマー帯の下に置く、今日を 15 分マスで 1 行に並べた帯
/// 薄い色が計画、濃い色が実績。今のマスには枠を付ける
struct DayStripView: View {
    @ObservedObject var planner: DayPlanner
    @ObservedObject var taskListVM: TaskListViewModel
    var onTogglePanel: () -> Void

    static let height: CGFloat = 40

    var body: some View {
        let range = planner.visibleSlots
        VStack(spacing: 3) {
            headerLine
                .frame(height: 14)

            GeometryReader { geo in
                let cell = geo.size.width / CGFloat(range.count)
                HStack(spacing: 0) {
                    ForEach(Array(range), id: \.self) { slot in
                        cellView(slot)
                            .frame(width: cell)
                    }
                }
            }
            .frame(height: 8)

            GeometryReader { geo in
                let cell = geo.size.width / CGFloat(range.count)
                ForEach(Array(range).filter { $0 % 12 == 0 }, id: \.self) { slot in
                    Text("\(slot / 4)")
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.6))
                        .position(x: CGFloat(slot - range.lowerBound) * cell + 4, y: 4)
                }
            }
            .frame(height: 8)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onTapGesture { onTogglePanel() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "planner.title"))
        .accessibilityAddTraits(.isButton)
        .help(String(localized: "planner.toggle"))
    }

    @ViewBuilder
    private var headerLine: some View {
        if let (block, task) = planner.suggestion(
            currentTaskId: taskListVM.currentTask?.id, tasks: taskListVM.taskList.tasks
        ).map({ ($0.block, $0.task) }) {
            HStack(spacing: 6) {
                Circle().fill(TaskTint.color(for: task.id, in: planner.plan)).frame(width: 6, height: 6)
                Text(String(localized: "planner.suggestion \(task.title)"))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button(String(localized: "planner.switch")) {
                    taskListVM.selectTask(id: task.id)
                }
                .buttonStyle(.plain)
                .foregroundColor(.accentColor)
                Button {
                    planner.dismissSuggestion(blockId: block.id)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 8))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
            }
            .font(.system(size: 10, weight: .medium))
        } else {
            HStack {
                Text(planner.summary(of: planner.plan))
                Spacer()
            }
            .font(.system(size: 10))
            .foregroundColor(.secondary)
        }
    }

    private func cellView(_ slot: Int) -> some View {
        let plan = planner.plan
        let worked = plan.dominantTask(at: slot)
        let isNow = slot == planner.currentSlot
        let isPast = slot < planner.currentSlot
        // 計画 > カレンダーの予定（濃い灰色）> 空き の順に背景を決める
        let background: Color =
            plan.block(at: slot).map { TaskTint.color(for: $0.taskId, in: plan).opacity(0.3) }
            ?? (planner.isBusy(slot) ? Color.primary.opacity(0.28) : Color.primary.opacity(isPast ? 0.04 : 0.08))

        return ZStack {
            RoundedRectangle(cornerRadius: 1)
                .fill(background)
            if let worked {
                // 15 分のうちどれだけ作業したかを濃さで出す（少しでもやったら見えるよう下限を置く）
                RoundedRectangle(cornerRadius: 1)
                    .fill(TaskTint.color(for: worked.taskId, in: plan)
                        .opacity(0.35 + 0.65 * min(1, Double(worked.seconds) / 900)))
            }
            if isNow {
                RoundedRectangle(cornerRadius: 1)
                    .stroke(Color.primary.opacity(0.7), lineWidth: 1)
            }
        }
        .padding(.horizontal, 0.5)
    }
}

// MARK: - Panel

/// 右に引き出す、今日の 15 分刻みタイムライン
/// 一覧からタスクをドラッグして置き、ブロックをドラッグで移動、下端で長さを変える
struct DayPlannerPanel: View {
    @ObservedObject var planner: DayPlanner
    @ObservedObject var taskListVM: TaskListViewModel
    var onClose: () -> Void

    static let width: CGFloat = 220
    private static let rowHeight: CGFloat = 18

    init(planner: DayPlanner, taskListVM: TaskListViewModel, onClose: @escaping () -> Void) {
        self.planner = planner
        self.taskListVM = taskListVM
        self.onClose = onClose
        // 前回閉じたときの位置。このセッションで初めて開くなら、今の少し前から
        initialTopSlot = planner.panelTopSlot ?? max(planner.visibleSlots.lowerBound, planner.currentSlot - 4)
    }
    private static let labelWidth: CGFloat = 34
    /// ブロックを横にこれだけ引きずり出したら「外へ捨てる」とみなす
    private static let discardDistance: CGFloat = 70

    private let initialTopSlot: Int  // 開いたときに一番上に出すマス
    @State private var topSlot: Int?  // いま一番上に見えているマス（スクロールの追跡用）
    private static let verticalPadding: CGFloat = 6
    @State private var isDropTargeted = false
    @State private var dragOffset: [String: CGSize] = [:]  // 移動中ブロックのずれ
    @State private var resizeOffset: [String: CGFloat] = [:]  // 伸縮中ブロックの長さの変化
    @State private var resizeHoverId: String?  // 伸縮つまみのカーソルを出しているブロック

    var body: some View {
        // 中身は常に全幅で描き、見えている幅だけ切り取る。開閉でウィンドウが伸び縮みする間、
        // 中身を潰さずに右から引き出し・引っ込めて見せるため
        HStack(spacing: 0) {
            Divider()
            content
                .frame(width: Self.width)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.4))
        }
        // 最小幅は 0 にしておく。固定幅にするとホスティングビューの最小幅に「パネル込み」が残り、
        // 閉じるときにウィンドウが縮みきらず、開閉のたびに幅が増えていく。
        // 開いている間の最小幅はウィンドウ側（contentMinSize）で守る
        .frame(minWidth: 0, idealWidth: Self.width + 1, maxWidth: Self.width + 1, alignment: .leading)
        .clipped()
        .layoutPriority(1)
    }

    private var plan: DayPlan { planner.shownPlan }
    private var isToday: Bool { planner.viewingDay == nil }
    private var visibleRange: Range<Int> { planner.visibleSlots(for: plan, isToday: isToday) }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if isToday {
                leftoverBar
            } else {
                pastSummary
            }
            // 開いた瞬間から前回の位置で出す。開いてから scrollTo すると先頭から動いて見え、
            // scrollPosition(id:) の初期値は（Lazy でないスタックでは）効かないので、
            // 初期位置は defaultScrollAnchor で決める。scrollPosition は位置を覚えるためだけに使う
            GeometryReader { geo in
                ScrollView {
                    timeline
                        .padding(.vertical, Self.verticalPadding)
                }
                .defaultScrollAnchor(initialAnchor(viewportHeight: geo.size.height))
                .scrollPosition(id: $topSlot, anchor: .top)
                .onChange(of: topSlot) { _, slot in
                    // 過去の日を見ている間の位置は、今日の位置として覚えない
                    if let slot, isToday { planner.panelTopSlot = slot }
                }
            }
            .id(plan.day)
        }
    }

    /// 前の日の残りを今日へ移す提案。今日の計画をまだ立てていないときだけ出す
    @ViewBuilder
    private var leftoverBar: some View {
        let count = plan.blocks.isEmpty ? planner.leftovers(tasks: taskListVM.taskList.tasks).count : 0
        if count > 0 {
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    _ = planner.placeLeftovers(tasks: taskListVM.taskList.tasks)
                }
            } label: {
                Label(String(localized: "planner.leftovers \(count)"), systemImage: "arrow.uturn.forward")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundColor(.accentColor)
            .background(Color.accentColor.opacity(0.1))
            Divider()
        }
    }

    private var pastSummary: some View {
        VStack(spacing: 0) {
            HStack {
                Text(planner.summary(of: plan))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                Button(String(localized: "planner.backToToday")) { planner.showToday() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.accentColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            Divider()
        }
    }

    /// initialTopSlot が一番上に来る anchor。anchor の y は「スクロールできる量のうちどこか」の割合
    private func initialAnchor(viewportHeight: CGFloat) -> UnitPoint {
        let range = visibleRange
        let contentHeight = CGFloat(range.count) * Self.rowHeight + Self.verticalPadding * 2
        let scrollable = contentHeight - viewportHeight
        guard scrollable > 0 else { return .top }
        let top = isToday ? initialTopSlot : range.lowerBound
        let offset = CGFloat(top - range.lowerBound) * Self.rowHeight
        return UnitPoint(x: 0, y: min(1, max(0, offset / scrollable)))
    }

    private var header: some View {
        HStack {
            Text(isToday ? String(localized: "planner.title") : dayLabel)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            if isToday {
                Text(dayLabel)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            dayButton("chevron.left", label: String(localized: "planner.earlier")) { planner.showEarlierDay() }
                .disabled(!planner.hasEarlierDay)
            dayButton("chevron.right", label: String(localized: "planner.later")) { planner.showLaterDay() }
                .disabled(isToday)
            Button(action: onClose) {
                Image(systemName: "sidebar.right").font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .accessibilityLabel(String(localized: "planner.toggle"))
            .help(String(localized: "planner.toggle"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// 「12/31(木)」のような日付
    private var dayLabel: String {
        guard let date = DayPlan.date(forKey: plan.day) else { return plan.day }
        return date.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated))
    }

    private func dayButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(.secondary)
        .help(label)
        .accessibilityLabel(label)
    }

    private var timeline: some View {
        let range = visibleRange
        let height = CGFloat(range.count) * Self.rowHeight
        let lanes = sessionLanes
        let laneWidth = laneWidth(count: lanes.count)
        let laneInset = CGFloat(lanes.count) * laneWidth
        return ZStack(alignment: .topLeading) {
            // 罫線と時刻
            VStack(spacing: 0) {
                ForEach(Array(range), id: \.self) { slot in
                    gridRow(slot)
                        .frame(height: Self.rowHeight)
                        .id(slot)
                }
            }
            .scrollTargetLayout()

            // 現在時刻の線は、題名を横切って読みにくくしないようブロックの下に敷く
            if isToday { nowLine(range: range) }

            // 予定は保存していないので、今日のぶんだけ
            ForEach(isToday ? planner.busy : []) { event in
                if range.contains(event.startSlot) || range.contains(event.endSlot - 1) {
                    busyView(event, range: range).padding(.trailing, laneInset)
                }
            }

            ForEach(plan.blocks) { block in
                if range.contains(block.startSlot) {
                    blockView(
                        block, task: taskListVM.taskList.tasks.first { $0.id == block.taskId }, range: range)
                        .padding(.trailing, laneInset)
                }
            }

            ForEach(lanes.items, id: \.session.id) { item in
                sessionLane(item.session, lane: item.lane, width: laneWidth, range: range)
            }

            if isToday, plan.blocks.isEmpty {
                Text(String(localized: "planner.empty"))
                    .font(.caption)
                    .foregroundColor(.secondary.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, Self.labelWidth)
                    .padding(.trailing, laneInset)
                    .padding(.top, CGFloat(max(0, planner.currentSlot - range.lowerBound)) * Self.rowHeight + 24)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height, alignment: .top)
        .padding(.horizontal, 8)
        .background(isDropTargeted ? Color.accentColor.opacity(0.06) : Color.clear)
        .dropDestination(for: String.self) { ids, location in
            guard isToday, let taskId = ids.first,
                  let task = taskListVM.taskList.tasks.first(where: { $0.id == taskId }) else { return false }
            return planner.place(taskId: taskId, title: task.title, at: slot(at: location.y, range: range))
        } isTargeted: { isDropTargeted = $0 }
    }

    private func gridRow(_ slot: Int) -> some View {
        let isHour = slot % 4 == 0
        let isPast = isToday && slot < planner.currentSlot
        return HStack(spacing: 4) {
            Text(isHour ? DayPlan.label(for: slot) : "")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.secondary.opacity(isPast ? 0.5 : 0.9))
                .frame(width: Self.labelWidth - 4, alignment: .trailing)
            // 実績: マスの左端に、作業した割合だけ伸びる細い棒
            GeometryReader { geo in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.primary.opacity(isHour ? 0.15 : 0.06))
                        .frame(height: 0.5)
                    Spacer(minLength: 0)
                }
                if let worked = plan.dominantTask(at: slot) {
                    Capsule()
                        .fill(TaskTint.color(for: worked.taskId, in: plan))
                        .frame(width: 3, height: max(2, geo.size.height * min(1, Double(worked.seconds) / 900)))
                        .offset(y: 1)
                }
            }
        }
    }

    private func blockView(_ block: TimeBlock, task: TodoTask?, range: Range<Int>) -> some View {
        let tint = TaskTint.color(for: block.taskId, in: plan)
        // 今日のブロックは今のタスクの状態を、過去の日はその日の終わりの状態を出す
        let isDone = isToday ? (task?.isCompleted ?? block.isDone ?? false) : (block.isDone ?? task?.isCompleted ?? false)
        let title = task?.title ?? block.title ?? "—"
        let baseHeight = CGFloat(block.length) * Self.rowHeight
        let height = max(Self.rowHeight, baseHeight + (resizeOffset[block.id] ?? 0)) - 2
        let drag = dragOffset[block.id] ?? .zero
        let y = CGFloat(block.startSlot - range.lowerBound) * Self.rowHeight + 1 + drag.height
        let isCurrent = isToday && taskListVM.currentTask?.id == block.taskId
        let willDiscard = abs(drag.width) > Self.discardDistance

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if isCurrent {
                    Image(systemName: "play.fill").font(.system(size: 7))
                }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .strikethrough(isDone)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(DayPlanFormat.duration(seconds: block.length * DayPlan.slotMinutes * 60))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)
            Spacer(minLength: 0)
            // 下端のつまみ: 引っ張ると 15 分単位で伸び縮みする
            Rectangle()
                .fill(Color.clear)
                .frame(height: 5)
                .contentShape(Rectangle())
                .onHover { inside in
                    // push と pop を必ず対にする（入らずに出たときに他のカーソルを剥がさない）
                    if inside, resizeHoverId == nil {
                        resizeHoverId = block.id
                        NSCursor.resizeUpDown.push()
                    } else if !inside, resizeHoverId == block.id {
                        resizeHoverId = nil
                        NSCursor.pop()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { resizeOffset[block.id] = $0.translation.height }
                        .onEnded { value in
                            let delta = Int((value.translation.height / Self.rowHeight).rounded())
                            resizeOffset[block.id] = nil
                            planner.resize(blockId: block.id, to: block.length + delta)
                        }
                )
        }
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(tint.opacity(isDone ? 0.12 : 0.25))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(tint.opacity(isCurrent ? 0.9 : 0.4), lineWidth: isCurrent ? 1.5 : 0.5)
        )
        .overlay {
            if willDiscard {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundColor(.red)
            }
        }
        .opacity(willDiscard ? 0.45 : 1)
        .foregroundColor(isDone ? .secondary : .primary)
        .padding(.leading, Self.labelWidth + 4)
        .offset(x: drag.width, y: y)
        .zIndex(dragOffset[block.id] == nil ? 0 : 1)
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { dragOffset[block.id] = $0.translation }
                .onEnded { value in
                    dragOffset[block.id] = nil
                    // 横に引きずり出したら計画から外す。縦なら 15 分単位で移動
                    if abs(value.translation.width) > Self.discardDistance {
                        withAnimation(.easeOut(duration: 0.15)) { planner.remove(blockId: block.id) }
                        return
                    }
                    let delta = Int((value.translation.height / Self.rowHeight).rounded())
                    planner.move(blockId: block.id, to: block.startSlot + delta)
                }
        )
        .onTapGesture { taskListVM.selectTask(id: block.taskId) }
        .contextMenu {
            if !isDone {
                Button(String(localized: "planner.startNow")) { taskListVM.selectTask(id: block.taskId) }
                Divider()
                Button(String(localized: "planner.moveEarlier")) { planner.move(blockId: block.id, to: block.startSlot - 1) }
                Button(String(localized: "planner.moveLater")) { planner.move(blockId: block.id, to: block.startSlot + 1) }
                Button(String(localized: "planner.longer")) { planner.resize(blockId: block.id, to: block.length + 1) }
                Button(String(localized: "planner.shorter")) { planner.resize(blockId: block.id, to: block.length - 1) }
                    .disabled(block.length <= 1)
                Divider()
            }
            Button(String(localized: "planner.remove"), role: .destructive) {
                planner.remove(blockId: block.id)
            }
        }
        .allowsHitTesting(isToday)  // 過去の日は見るだけ
        .accessibilityElement(children: .combine)
    }

    private static let laneWidth: CGFloat = 14

    private static let maxLanes = 5
    /// 計画も予定も無い日に、作業名を読めるよう広げる幅（左側はタスクを置く場所として空けておく）
    private static let wideLanesWidth: CGFloat = 104

    private func laneWidth(count: Int) -> CGFloat {
        guard count > 0, plan.blocks.isEmpty, !isToday || planner.busy.isEmpty else { return Self.laneWidth }
        return max(Self.laneWidth, Self.wideLanesWidth / CGFloat(count))
    }

    /// 自動記録を、重なるものが横に並ぶように列へ割り当てる。
    /// 列が増えて計画が読めなくならないよう、長いものから入れ、入りきらないものは一覧だけに出す
    private var sessionLanes: (items: [(session: AppSession, lane: Int)], count: Int) {
        var lanes: [[TimeSpan]] = []
        var items: [(session: AppSession, lane: Int)] = []
        for session in (plan.sessions ?? []).filter({ $0.seconds >= DayPlanner.minimumShownSeconds })
            .sorted(by: { ($0.seconds, $1.id) > ($1.seconds, $0.id) }) {
            let span = session.span
            let free = lanes.firstIndex { $0.allSatisfy { $0.end <= span.start || span.end <= $0.start } }
            guard let lane = free ?? (lanes.count < Self.maxLanes ? lanes.count : nil) else { continue }
            if lane == lanes.count { lanes.append([]) }
            lanes[lane].append(span)
            items.append((session, lane))
        }
        return (items, lanes.count)
    }

    /// 自動記録の 1 本。色は振り分け先のタスク、灰色はまだ選んでいないもの。押すと選び直せる
    private func sessionLane(_ session: AppSession, lane: Int, width: CGFloat, range: Range<Int>) -> some View {
        let unit = Double(DayPlan.slotMinutes * 60)
        let dayStart = Calendar.current.startOfDay(for: session.span.start)
        let top = session.span.start.timeIntervalSince(dayStart) / unit - Double(range.lowerBound)
        let height = max(12, CGFloat(Double(session.seconds) / unit) * Self.rowHeight - 1)
        let colors = session.taskIds.map { TaskTint.color(for: $0, in: plan) }
        let isWide = width >= 44
        return SessionButton(sessions: [session], planner: planner, taskListVM: taskListVM) {
            VStack(spacing: 0) {
                ForEach(Array((colors.isEmpty ? [Color.gray] : colors).enumerated()), id: \.offset) {
                    $0.element.opacity(isWide ? 0.3 : colors.isEmpty ? 0.4 : 1)
                }
            }
            .frame(width: width - 2, height: height)
            .overlay(alignment: .topLeading) {
                // 幅が足りないときは、名前が途中で折れないようアイコンの下に置く
                let layout = width < 70
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1)) : AnyLayout(HStackLayout(alignment: .top, spacing: 3))
                layout {
                    AppIconView(appId: session.appId).frame(width: 11, height: 11)
                    if isWide {
                        Text(session.name)
                            .font(.system(size: 9))
                            .foregroundColor(.primary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.leading, isWide ? 2 : 0.5)
                .padding(.top, isWide ? 1 : 0)
                .frame(width: width - 2, height: height, alignment: .topLeading)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, CGFloat(lane) * width)
        .offset(y: CGFloat(top) * Self.rowHeight)
        .zIndex(2)
        .help(AppSessionText.summary(session, tasks: taskListVM.taskList.tasks, remembered: plan.titles))
        .accessibilityLabel(AppSessionText.summary(session, tasks: taskListVM.taskList.tasks, remembered: plan.titles))
    }

    /// カレンダーの予定。計画は置けない時間なので斜線で「埋まっている」と見せる
    /// （黒く塗りつぶすとダークモードで背景に沈み、予定名も読めない）
    private func busyView(_ event: BusyBlock, range: Range<Int>) -> some View {
        let start = max(event.startSlot, range.lowerBound)
        let end = min(event.endSlot, range.upperBound)
        return HStack(alignment: .top) {
            Text(event.title)
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "calendar")
                .font(.system(size: 8))
                .foregroundColor(.secondary.opacity(0.7))
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
        .frame(height: CGFloat(end - start) * Self.rowHeight - 2, alignment: .top)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06))
                DiagonalHatch().stroke(Color.primary.opacity(0.12), lineWidth: 1)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.18), lineWidth: 0.5)
            }
        )
        .padding(.leading, Self.labelWidth + 4)
        .offset(y: CGFloat(start - range.lowerBound) * Self.rowHeight + 1)
        .contentShape(Rectangle())
        .help(event.title)
    }

    /// 現在時刻の赤線（分単位で位置を出す）
    private func nowLine(range: Range<Int>) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let c = Calendar.current.dateComponents([.hour, .minute], from: context.date)
            let minutes = CGFloat((c.hour ?? 0) * 60 + (c.minute ?? 0))
            let y = (minutes / CGFloat(DayPlan.slotMinutes) - CGFloat(range.lowerBound)) * Self.rowHeight
            HStack(spacing: 0) {
                Circle().fill(Color.red).frame(width: 5, height: 5)
                Rectangle().fill(Color.red.opacity(0.7)).frame(height: 1)
            }
            .padding(.leading, Self.labelWidth - 2)
            .offset(y: y - 2.5)
            .allowsHitTesting(false)
        }
    }

    private func slot(at y: CGFloat, range: Range<Int>) -> Int {
        let index = Int(floor(max(0, y) / Self.rowHeight))
        return min(range.upperBound - 1, range.lowerBound + index)
    }
}

/// 予定で埋まった時間に引く斜線
struct DiagonalHatch: Shape {
    var spacing: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += spacing
        }
        return path
    }
}

// MARK: - Calendar Settings

/// 設定画面の「予定で埋める」部分。Mac のカレンダーはチェックで選び、ics は URL を足していく
/// 値は SettingsView の下書きに書き、保存を押したときに確定する
struct PlannerCalendarSettings: View {
    @Binding var macEnabled: Bool
    @Binding var selectedIds: Set<String>?  // nil = 全カレンダー（あとから増えたカレンダーも含む）
    @Binding var icsURLs: [String]

    @State private var store = EKEventStore()
    @State private var calendars: [EKCalendar] = []
    @State private var accessDenied = false
    @State private var newURL = ""

    var body: some View {
        Section(String(localized: "settings.planner.calendar.section")) {
            Toggle(String(localized: "settings.planner.calendar"), isOn: $macEnabled)
            if macEnabled {
                if accessDenied {
                    Text(String(localized: "settings.planner.calendar.denied"))
                        .font(.caption)
                        .foregroundColor(.red)
                } else {
                    ForEach(groupedSources, id: \.self) { source in
                        Text(source)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        ForEach(calendars.filter { $0.source.title == source }, id: \.calendarIdentifier) { calendar in
                            Toggle(isOn: binding(for: calendar.calendarIdentifier)) {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color(nsColor: calendar.color ?? .gray))
                                        .frame(width: 8, height: 8)
                                    Text(calendar.title)
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                }
            }

            ForEach(icsURLs, id: \.self) { url in
                HStack {
                    Image(systemName: "link").font(.caption).foregroundColor(.secondary)
                    Text(url)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        icsURLs.removeAll { $0 == url }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                }
            }
            HStack {
                TextField(
                    "", text: $newURL,
                    prompt: Text(String(localized: "settings.planner.ics.placeholder")))
                    .labelsHidden()
                    .accessibilityLabel(String(localized: "settings.planner.ics.placeholder"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addURL)
                Button(String(localized: "settings.planner.ics.add"), action: addURL)
                    .disabled(!isValidURL(newURL))
            }

            Text(String(localized: "settings.planner.calendar.help"))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { await loadCalendars() }
        .onChange(of: macEnabled) { _, enabled in
            if enabled { Task { await loadCalendars() } }
        }
    }

    private var groupedSources: [String] {
        Array(Set(calendars.map { $0.source.title })).sorted()
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { selectedIds?.contains(id) ?? true },
            set: { on in
                var ids = selectedIds ?? Set(calendars.map(\.calendarIdentifier))
                if on { ids.insert(id) } else { ids.remove(id) }
                // 全部に戻ったら「全カレンダー」として持つ（あとで足したカレンダーも自動で入る）
                selectedIds = ids == Set(calendars.map(\.calendarIdentifier)) ? nil : ids
            })
    }

    /// 許可済みならカレンダー一覧を出す。オンにした直後で未確認なら、ここで許可を求める
    private func loadCalendars() async {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            break
        case .notDetermined where macEnabled:
            guard (try? await store.requestFullAccessToEvents()) == true else {
                accessDenied = true
                return
            }
        case .notDetermined:
            return
        default:
            accessDenied = true
            return
        }
        accessDenied = false
        calendars = store.calendars(for: .event).sorted { $0.title < $1.title }
    }

    private func isValidURL(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return false }
        // http:// は macOS が通信を止めるので、受け付けても黙って何も出ない
        return ["https", "webcal"].contains(scheme) && url.host != nil && !icsURLs.contains(trimmed)
    }

    private func addURL() {
        guard isValidURL(newURL) else { return }
        icsURLs.append(newURL.trimmingCharacters(in: .whitespaces))
        newURL = ""
    }
}
