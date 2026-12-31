import SwiftUI

enum AppSessionText {
    /// 「Xcode 09:10–11:45 → 論文」
    static func summary(_ session: AppSession, tasks: [TodoTask], remembered: [String: String]? = nil) -> String {
        let span = "\(TomadoFormat.clock(session.span.start))–\(TomadoFormat.clock(session.span.end))"
        let names = titles(session.taskIds, tasks: tasks, remembered: remembered)
        return (session.title.map { "\($0) — " } ?? "") + "\(session.appName) \(span)" + (names.isEmpty ? "" : " → \(names)")
    }

    /// 「10:41–10:45, 11:02–11:30」。今日でなければ日付を添える
    static func times(_ sessions: [AppSession]) -> String {
        let today = DayPlan.dayKey(for: Date())
        return sessions.map { session in
            let start = session.span.start
            let day = DayPlan.dayKey(for: start) == today
                ? "" : start.formatted(.dateTime.month(.defaultDigits).day()) + " "
            return day + "\(TomadoFormat.clock(start))–\(TomadoFormat.clock(session.span.end))"
        }
        .joined(separator: ", ")
    }

    /// - Parameter remembered: 一覧から片付けたタスクの題名
    static func titles(_ ids: [String], tasks: [TodoTask], remembered: [String: String]? = nil) -> String {
        ids.compactMap { id in tasks.first { $0.id == id }?.title ?? remembered?[id] }.joined(separator: ", ")
    }
}

/// 記録をタスクに入れる操作。帯の一覧と計画パネルの両方から使い、どれも ⌘Z で戻せる
@MainActor
enum AppSessionActions {
    private static func change(
        _ changes: [String: [String]], rule: [String], key: String, planner: DayPlanner, taskListVM: TaskListViewModel
    ) {
        let before = changes.keys.reduce(into: [String: [String]]()) { $0[$1] = planner.session(id: $1)?.taskIds ?? [] }
        let oldRule = AppTracker.shared.rule(for: key)
        AppTracker.shared.setRule(rule, for: key)
        planner.setSessionTasks(changes)
        taskListVM.registerUndo {
            AppTracker.shared.setRule(oldRule, for: key)
            planner.setSessionTasks(before)
        }
    }

    /// まとまり（同じ作業・同じ振り分け先）ごと、振り分け先を決める
    static func assign(_ sessions: [AppSession], to taskIds: [String], planner: DayPlanner, taskListVM: TaskListViewModel) {
        guard let key = sessions.first?.key else { return }
        change(
            sessions.reduce(into: [:]) { $0[$1.id] = taskIds }, rule: taskIds, key: key,
            planner: planner, taskListVM: taskListVM)
    }

    /// 新しいタスクを作って入れる。⌘Z で作成ごと戻るよう、振り分けの取り消しは別に積まない
    /// （タスクが消えれば記録は未整理へ戻り、やり直しでタスクが戻ればまたつながる）
    static func createTask(
        named name: String, for sessions: [AppSession], planner: DayPlanner, taskListVM: TaskListViewModel
    ) {
        guard let key = sessions.first?.key else { return }
        let taskId = taskListVM.addTask(title: name)
        AppTracker.shared.setRule([taskId], for: key)
        planner.setSessionTasks(sessions.reduce(into: [:]) { $0[$1.id] = [taskId] })
    }

    /// 振り分け先を足す・外す
    static func toggle(_ sessions: [AppSession], taskId: String, planner: DayPlanner, taskListVM: TaskListViewModel) {
        var ids = sessions.first?.taskIds ?? []
        if ids.contains(taskId) { ids.removeAll { $0 == taskId } } else { ids.append(taskId) }
        assign(sessions, to: ids, planner: planner, taskListVM: taskListVM)
    }

    /// ここまでの記録はそのままにして、続きから別のタスクに入れる
    static func switchFromNow(_ key: String, to taskId: String, taskListVM: TaskListViewModel) {
        let oldRule = AppTracker.shared.rule(for: key)
        AppTracker.shared.setRule([taskId], for: key)
        AppTracker.shared.split(key)
        taskListVM.registerUndo {
            AppTracker.shared.setRule(oldRule, for: key)
            AppTracker.shared.split(key)
        }
        CommandHub.shared.toasts.send(String(localized: "toast.trackSwitched"))
    }

    static func delete(_ sessions: [AppSession], planner: DayPlanner, taskListVM: TaskListViewModel) {
        guard let key = sessions.first?.key else { return }
        let ids = Set(sessions.map(\.id))
        AppTracker.shared.split(key)
        remove(planner: planner, taskListVM: taskListVM) { ids.contains($0.id) }
    }

    /// これからは記録しない。タスクに入れた分は残す
    static func exclude(_ appId: String, name: String, planner: DayPlanner, taskListVM: TaskListViewModel) {
        AppTracker.excluded[appId] = name
        AppTracker.shared.splitAll(of: appId)
        remove(planner: planner, taskListVM: taskListVM, onUndo: { AppTracker.excluded[appId] = nil }) {
            $0.appId == appId && $0.taskIds.isEmpty
        }
    }

    private static func remove(
        planner: DayPlanner, taskListVM: TaskListViewModel, onUndo: @escaping () -> Void = {},
        where matches: (AppSession) -> Bool
    ) {
        let removed = planner.removeSessions(where: matches)
        taskListVM.registerUndo {
            onUndo()
            planner.upsertSessions(removed)
            planner.deliverCredits(force: true)
        }
    }
}

/// 記録（同じ作業のまとまり）を押すと、入れるタスクを選ぶ小窓を開く
struct SessionButton<Label: View>: View {
    let sessions: [AppSession]
    let planner: DayPlanner
    let taskListVM: TaskListViewModel
    @ViewBuilder let label: () -> Label
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { label() }
            .popover(isPresented: $isOpen, arrowEdge: .trailing) {
                SessionPopover(sessions: sessions, planner: planner, taskListVM: taskListVM) {
                    isOpen = false
                }
            }
    }
}

struct SessionPopover: View {
    let sessions: [AppSession]
    let planner: DayPlanner
    @ObservedObject var taskListVM: TaskListViewModel
    let onClose: () -> Void
    @State private var isFromNow = false
    @State private var newName: String?  // 新しいタスクの名前を付けている途中
    @FocusState private var isNaming: Bool

    var body: some View {
        if let first = sessions.first {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(first.name).font(.headline).lineLimit(2)
                    Text((first.title == nil ? "" : first.appName + " · ") + AppSessionText.times(sessions))
                        .font(.caption).foregroundColor(.secondary).lineLimit(2)
                }
                TaskPicker(
                    tasks: taskListVM.tasksInHierarchyOrder(), currentId: taskListVM.currentTask?.id,
                    selected: isFromNow ? [] : first.taskIds
                ) { pick($0, first: first) }
                if !first.taskIds.isEmpty {
                    Toggle(String(localized: "track.fromNow"), isOn: $isFromNow)
                }
                Divider()
                if let name = newName {
                    HStack {
                        TextField(
                            String(localized: "track.newTaskTitle"),
                            text: Binding(get: { newName ?? "" }, set: { newName = $0 }))
                            .textFieldStyle(.roundedBorder)
                            .focused($isNaming)
                            .onAppear { isNaming = true }
                            .onSubmit(create)
                            .onExitCommand { newName = nil }
                        Button(String(localized: "track.create"), action: create)
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    HStack {
                        if first.taskIds.isEmpty {
                            Button(String(localized: "track.newTask")) { newName = first.title ?? "" }
                        } else {
                            Button(String(localized: "track.clear")) {
                                AppSessionActions.assign(sessions, to: [], planner: planner, taskListVM: taskListVM)
                            }
                        }
                        Spacer()
                        Menu(String(localized: "track.more")) {
                            Button(String(localized: "track.delete")) {
                                onClose()
                                AppSessionActions.delete(sessions, planner: planner, taskListVM: taskListVM)
                            }
                            Button(String(localized: "track.exclude \(first.appName)")) {
                                onClose()
                                AppSessionActions.exclude(
                                    first.appId, name: first.appName, planner: planner, taskListVM: taskListVM)
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            .font(.system(size: 12))
            .padding(12)
            .frame(width: 300)
        }
    }

    private func create() {
        let name = (newName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        onClose()
        AppSessionActions.createTask(named: name, for: sessions, planner: planner, taskListVM: taskListVM)
    }

    /// 初めて選んだら閉じる。もう入っているときは、複数選べるよう開いたままにする
    private func pick(_ taskId: String, first: AppSession) {
        if isFromNow {
            AppSessionActions.switchFromNow(first.key, to: taskId, taskListVM: taskListVM)
            onClose()
            return
        }
        AppSessionActions.toggle(sessions, taskId: taskId, planner: planner, taskListVM: taskListVM)
        if first.taskIds.isEmpty { onClose() }
    }
}

/// 一覧の上の帯。今日の記録の上位を見せ、押すと一覧が開く
struct AppSessionsBar: View {
    @ObservedObject var planner: DayPlanner
    @ObservedObject var taskListVM: TaskListViewModel
    @AppStorage(AppTracker.enabledKey) private var isEnabled = false
    @State private var isOpen = false

    var body: some View {
        let log = planner.workLog
        if isEnabled || !log.isEmpty || isOpen {
            Button { isOpen = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 10))
                    if log.isEmpty {
                        Text(String(localized: "track.none")).foregroundColor(.secondary)
                    }
                    ForEach(log.prefix(2)) { item in
                        Text(item.first.name).lineLimit(1).truncationMode(.tail)
                        Text(DayPlanFormat.duration(seconds: item.seconds))
                            .monospacedDigit().foregroundColor(.secondary).fixedSize()
                    }
                    Spacer(minLength: 4)
                    if log.count > 2 {
                        Text("+\(log.count - 2)").foregroundColor(.secondary).fixedSize()
                    }
                    Text(String(localized: "track.log")).foregroundColor(.accentColor).fixedSize()
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(Color.primary.opacity(0.04))
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                AppSessionsList(planner: planner, taskListVM: taskListVM)
            }
            Divider()
        }
    }
}

/// 今日の記録の一覧。そのままでも作業の記録として読め、タスクに入れたいものだけ入れる
struct AppSessionsList: View {
    @ObservedObject var planner: DayPlanner
    @ObservedObject var taskListVM: TaskListViewModel

    var body: some View {
        let log = planner.workLog
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(localized: "track.title")).font(.headline)
                Spacer()
                Button(String(localized: "review.open")) { ReviewWindowController.shared.show() }
                    .buttonStyle(.link)
            }
            Text(String(localized: "track.hint"))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TitleAccessNotice()
            if log.isEmpty {
                Text(String(localized: "track.none")).foregroundColor(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) { ForEach(log) { row($0) } }
                }
                .frame(height: min(360, CGFloat(log.count) * 40 - 6))
            }
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(width: 420)
    }

    private func row(_ item: DayPlanner.WorkLog) -> some View {
        let first = item.first
        let detail = (first.title == nil ? "" : first.appName + " · ") + AppSessionText.times(item.sessions)
        return HStack(spacing: 8) {
            AppIconView(appId: first.appId)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(first.name).lineLimit(1)
                Text(detail).font(.system(size: 10)).monospacedDigit().foregroundColor(.secondary).lineLimit(1)
            }
            .help(first.name + "\n" + detail)
            Spacer(minLength: 4)
            Text(DayPlanFormat.duration(seconds: item.seconds)).monospacedDigit().fixedSize()
            SessionButton(sessions: item.sessions, planner: planner, taskListVM: taskListVM) {
                Text(label(first)).lineLimit(1).frame(maxWidth: .infinity)
            }
            .frame(width: 130)
        }
        .frame(height: 34)
    }

    private func label(_ session: AppSession) -> String {
        let titles = AppSessionText.titles(
            session.taskIds, tasks: taskListVM.taskList.tasks, remembered: planner.plan.titles)
        return titles.isEmpty ? String(localized: "track.choose") : titles
    }
}

/// タイトルを読む設定なのに許可が無いときの案内（アプリを入れ替えると、許可が外れることがある）
struct TitleAccessNotice: View {
    var body: some View {
        if !WindowTitles.apps.isEmpty, !WindowTitles.isAllowed {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                Text(String(localized: "track.noAccess")).font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(String(localized: "track.allow")) { WindowTitles.requestAccess() }.fixedSize()
            }
        }
    }
}

/// 設定画面の「作業の自動記録」。アプリとタスクの対応と、記録しないアプリもここで直せる
struct AppTrackingSettings: View {
    @ObservedObject var taskListVM: TaskListViewModel
    @AppStorage(AppTracker.enabledKey) private var isEnabled = false
    @AppStorage(AppTracker.idleMinutesKey) private var idleMinutes = AppTracker.defaultIdleMinutes
    @State private var excluded = AppTracker.excluded
    @State private var rules = AppTracker.rules
    @State private var titled = WindowTitles.apps

    var body: some View {
        Section(String(localized: "settings.track")) {
            Toggle(isOn: $isEnabled) {
                Text(String(localized: "settings.track.enabled"))
                Text(String(localized: "settings.track.help"))
            }
            .onChange(of: isEnabled) { _, _ in AppTracker.shared.apply() }
            if isEnabled {
                Picker(String(localized: "settings.track.idle"), selection: $idleMinutes) {
                    ForEach([5, 10, 20, 30], id: \.self) { Text(String(localized: "settings.track.minutes \($0)")).tag($0) }
                }
            }
        }
        // 窓を開いたまま、ほかの画面で変えたものにも追いつく
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            DispatchQueue.main.async { reload() }
        }

        if isEnabled {
            Section(String(localized: "settings.track.titled")) {
                TitleAccessNotice()
                ForEach(titled.sorted { $0.value < $1.value }, id: \.key) { id, name in
                    HStack {
                        appLabel(id, name: name)
                        Spacer()
                        removeButton { WindowTitles.apps[id] = nil; reload() }
                    }
                }
                addMenu(except: titled) { app in
                    WindowTitles.apps[app.id] = app.name
                    if !WindowTitles.isAllowed { WindowTitles.requestAccess() }
                }
                note(String(localized: "settings.track.titled.help"))
            }

            Section(String(localized: "settings.track.rules")) {
                let rows = ruleRows
                if rows.isEmpty { note(String(localized: "settings.track.rules.empty")) }
                ForEach(rows, id: \.key) { row in
                    HStack {
                        let (appId, match) = AppTracker.parts(of: row.key)
                        if let match {
                            appLabel(appId, name: "")
                            RuleMatchField(match: match) { rename(row.key, to: $0) }
                        } else {
                            appLabel(appId)
                            Spacer()
                        }
                        RuleTaskButton(taskIds: row.taskIds, taskListVM: taskListVM) { toggle($0, in: row) }
                        .frame(maxWidth: 170)
                        removeButton { setRule([], for: row.key) }
                    }
                }
                if !rows.isEmpty { note(String(localized: "settings.track.rules.help")) }
            }

            Section(String(localized: "settings.track.excluded")) {
                if excluded.isEmpty { note(String(localized: "settings.track.excluded.empty")) }
                ForEach(excluded.sorted { $0.value < $1.value }, id: \.key) { id, name in
                    HStack {
                        appLabel(id, name: name)
                        Spacer()
                        removeButton { AppTracker.excluded[id] = nil; reload() }
                    }
                }
                addMenu(except: excluded) { app in
                    AppTracker.excluded[app.id] = app.name
                    AppTracker.shared.splitAll(of: app.id)
                }
            }
        }
    }

    private func addMenu(except: [String: String], onPick: @escaping (AppTracker.App) -> Void) -> some View {
        Menu(String(localized: "settings.track.excluded.add")) {
            ForEach(runningApps.filter { except[$0.id] == nil }, id: \.id) { app in
                Button(app.name) {
                    onPick(app)
                    reload()
                }
            }
        }
        .fixedSize()
    }

    /// 終わったタスクだけの対応は、もう働かないので出さない
    private var ruleRows: [(key: String, taskIds: [String])] {
        let live = Set(taskListVM.taskList.tasks.filter { !$0.isCompleted }.map(\.id))
        return rules.map { (key: $0.key, taskIds: $0.value.filter(live.contains)) }
            .filter { !$0.taskIds.isEmpty }
            .sorted { sortName($0.key) < sortName($1.key) }
    }

    private func sortName(_ key: String) -> String {
        let (appId, match) = AppTracker.parts(of: key)
        return AppIcons.name(for: appId) + "\n" + (match ?? "")
    }

    /// 決まりの言葉を変える。短くすれば、ほかの窓にも当てはまるようになる
    private func rename(_ key: String, to match: String) {
        let appId = AppTracker.parts(of: key).appId
        let ids = AppTracker.shared.rule(for: key)
        AppTracker.shared.setRule([], for: key)
        setRule(ids, for: AppSession.key(appId: appId, title: match))
    }

    private var runningApps: [AppTracker.App] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier else { return nil }
            return AppTracker.App(id: id, name: app.localizedName ?? id)
        }
        .sorted { $0.name < $1.name }
    }

    private func toggle(_ taskId: String, in row: (key: String, taskIds: [String])) {
        var ids = row.taskIds
        if ids.contains(taskId) { ids.removeAll { $0 == taskId } } else { ids.append(taskId) }
        setRule(ids, for: row.key)
    }

    /// これからの分だけに効かせる（済んだ記録は計画パネルや一覧で直す）
    private func setRule(_ ids: [String], for key: String) {
        AppTracker.shared.setRule(ids, for: key)
        AppTracker.shared.splitAll(of: AppTracker.parts(of: key).appId)
        reload()
    }

    private func reload() {
        if AppTracker.excluded != excluded { excluded = AppTracker.excluded }
        if AppTracker.rules != rules { rules = AppTracker.rules }
        if WindowTitles.apps != titled { titled = WindowTitles.apps }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundColor(.secondary)
    }

    private func appLabel(_ id: String, name: String? = nil) -> some View {
        HStack(spacing: 6) {
            if let icon = AppIcons.icon(for: id) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
            Text(name ?? AppIcons.name(for: id)).lineLimit(1)
        }
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "minus.circle") }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .help(String(localized: "settings.track.remove"))
            .accessibilityLabel(String(localized: "settings.track.remove"))
    }
}

/// タイトルに含む言葉の入力欄。Return か、ほかへ移ったときに決まる
private struct RuleMatchField: View {
    let match: String
    let onCommit: (String) -> Void
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(match: String, onCommit: @escaping (String) -> Void) {
        self.match = match
        self.onCommit = onCommit
        _text = State(initialValue: match)
    }

    var body: some View {
        TextField("", text: $text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .onSubmit(commit)
            .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            .help(String(localized: "settings.track.match"))
            .accessibilityLabel(String(localized: "settings.track.match"))
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { text = match; return }
        if trimmed != match { onCommit(trimmed) }
    }
}

private struct RuleTaskButton: View {
    let taskIds: [String]
    let taskListVM: TaskListViewModel
    let onPick: (String) -> Void
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            Text(AppSessionText.titles(taskIds, tasks: taskListVM.taskList.tasks)).lineLimit(1)
        }
        .popover(isPresented: $isOpen) {
            TaskPicker(
                tasks: taskListVM.tasksInHierarchyOrder(), currentId: taskListVM.currentTask?.id, selected: taskIds,
                onPick: onPick)
                .padding(12)
                .frame(width: 280)
        }
    }
}
