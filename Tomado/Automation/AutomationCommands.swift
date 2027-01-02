import Foundation

/// 頼みごとが受けられないときの理由。code はスクリプトが見分けるため、message は人と AI が読むため
struct AutomationError: Error {
    let code: String
    let message: String

    static func invalid(_ message: String) -> AutomationError { AutomationError(code: "invalid_argument", message: message) }
    static func notFound(_ message: String) -> AutomationError { AutomationError(code: "not_found", message: message) }
    static func conflict(_ message: String) -> AutomationError { AutomationError(code: "conflict", message: message) }
}

/// `tomado` コマンドと MCP からできること。
/// - 1 回の頼みごとは、全部できるか、何も変えないかのどちらか。⌘Z 1 回で戻せる
/// - タスクや記録を消す操作は無い
/// - 窓のタイトルと予定の題名は渡さない（タイトルは設定で許したときだけ）
@MainActor
struct AutomationCommands {
    typealias JSON = [String: Any]

    let timer: PomodoroTimer
    let taskList: TaskListViewModel
    let planner: DayPlanner
    /// 画面に出す知らせ（外から変えられたことが分かるように）
    var onEdit: () -> Void = {}

    // MARK: - Dispatch

    func handle(_ data: Data) -> Data {
        var response: JSON
        do {
            guard let request = try? JSONSerialization.jsonObject(with: data) as? JSON,
                  let method = request["method"] as? String else {
                throw AutomationError(code: "invalid_request", message: "The request must be a JSON object with a method.")
            }
            response = ["ok": true, "result": try run(method, Arguments(request["params"] as? JSON ?? [:]))]
        } catch let error as AutomationError {
            response = ["ok": false, "error": ["code": error.code, "message": error.message]]
        } catch {
            response = ["ok": false, "error": ["code": "internal", "message": error.localizedDescription]]
        }
        return (try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    private func run(_ method: String, _ arguments: Arguments) throws -> JSON {
        switch method {
        case "status": try arguments.allow(); return status()
        case "task.list": return try listTasks(arguments)
        case "task.get": return try getTask(arguments)
        case "task.add": return try edit { try addTasks(arguments) }
        case "task.edit": return try edit { try editTasks(arguments) }
        case "task.move": return try edit { try moveTasks(arguments) }
        case "task.duplicate": return try edit { try duplicateTasks(arguments) }
        case "task.complete": return try edit { try completeTasks(arguments) }
        case "task.reopen": return try edit { try reopenTasks(arguments) }
        case "task.select": return try selectTask(arguments)
        case "plan.get": return try getPlan(arguments)
        case "plan.add": return try edit { try addToPlan(arguments) }
        case "plan.move": return try edit { try movePlanBlock(arguments) }
        case "plan.remove": return try edit { try removeFromPlan(arguments) }
        case "timer.start": return try startTimer(arguments)
        case "timer.pause": try arguments.allow(); timer.pause(); return status()
        case "timer.skip": return try skipPhase(arguments)
        case "timer.extend": return try extendTimer(arguments)
        case "report": return try report(arguments)
        default: throw AutomationError(code: "unknown_method", message: "Unknown method: \(method)")
        }
    }

    /// 変更をまとめて 1 回の取り消し単位にする
    private func edit(_ change: () throws -> (result: JSON, changed: Bool)) throws -> JSON {
        taskList.closeUndoGroup()
        defer { taskList.closeUndoGroup() }
        let (result, changed) = try change()
        if changed {
            keepSorted()
            onEdit()
        }
        return result
    }

    /// 画面で並べ替えを選んでいるなら、その並びを保つ
    private func keepSorted() {
        switch UserDefaults.standard.string(forKey: "sortState").flatMap(FocusedMainView.SortState.init) {
        case .descending: taskList.sort()
        case .ascending: taskList.sort(ascending: true)
        case .due: taskList.sortByDue()
        case .unsorted, nil: break
        }
    }

    /// タイマーの対象を、いま選んでいるタスクに合わせる（画面が出ていないときも動くように、ここでも行う）
    private func syncTimerTask() {
        timer.setCurrentTask(taskList.currentTask)
        if taskList.currentTask == nil, timer.isRunning, timer.currentPhase == .work { timer.pause() }
    }

    // MARK: - Reading

    private func status() -> JSON {
        let phase = switch timer.currentPhase {
        case .work: "work"
        case .break_: "break"
        case .longBreak: "longBreak"
        }
        return [
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            "timer": [
                "phase": phase, "isRunning": timer.isRunning, "isStarted": timer.isPhaseStarted,
                "remainingSeconds": timer.remainingSeconds, "canExtend": timer.canExtend,
                "isTimetable": timer.isTimetableActive, "isWaitingForReturn": timer.isAwaitingReturn,
            ] as JSON,
            "currentTask": taskList.currentTask.map(json) ?? NSNull(),
            "openTasks": taskList.taskList.tasks.filter { !$0.isCompleted }.count,
            "workedTodaySeconds": planner.plan.totalWorkedSeconds,
        ]
    }

    private func listTasks(_ arguments: Arguments) throws -> JSON {
        try arguments.allow("status", "parent", "dueBefore", "search")
        let status = try arguments.string("status") ?? "open"
        guard ["open", "done", "all"].contains(status) else {
            throw AutomationError.invalid("status must be open, done, or all.")
        }
        var tasks = taskList.allTasksInHierarchyOrder()
        if let parent = try arguments.string("parent") {
            let ids = Set(taskList.getSubtaskIds(for: try find(parent).id))
            tasks = tasks.filter { ids.contains($0.id) }
        }
        if let text = try arguments.string("dueBefore") {
            let limit = try date(text)
            tasks = tasks.filter { $0.due.map { $0 <= limit } ?? false }
        }
        if let text = try arguments.string("search"), !text.isEmpty {
            tasks = tasks.filter { $0.title.localizedStandardContains(text) || $0.notes?.localizedStandardContains(text) == true }
        }
        tasks = tasks.filter { status == "all" || $0.isCompleted == (status == "done") }
        return ["tasks": tasks.map(json)]
    }

    private func getTask(_ arguments: Arguments) throws -> JSON {
        try arguments.allow("id")
        return ["task": json(try find(try arguments.required("id")))]
    }

    private func json(_ task: TodoTask) -> JSON {
        var result: JSON = [
            "id": task.id, "title": task.titleWithoutDue, "priority": Self.name(of: task.priority),
            "isDone": task.isCompleted, "isCurrent": task.id == taskList.currentTaskId, "level": task.indentLevel,
            "workedSeconds": task.workedSeconds ?? 0, "pomodoros": task.pomodoros,
            "createdAt": task.createdAt.ISO8601Format(),
        ]
        result["due"] = task.due.map { DayPlan.dayKey(for: $0) }
        result["parentId"] = task.parentId
        result["notes"] = task.notes
        result["nextStep"] = task.nextStep
        result["key"] = task.key
        return result
    }

    // MARK: - Tasks

    private struct NewTask {
        let title: String
        let priority: Priority
        let due: Date?
        let notes: String?
        let nextStep: String?
        let key: String?
        let children: [NewTask]
    }

    private func addTasks(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("tasks", "parent", "skipExisting", "dryRun")
        let items = try arguments.objects("tasks")
        let parent = try arguments.string("parent").map(find)
        if let parent, parent.isCompleted { throw AutomationError.conflict("The parent task is done. Reopen it first.") }
        var keys: Set<String> = []
        let tasks = try items.map { try parse($0, keys: &keys) }
        let skipExisting = try arguments.bool("skipExisting") ?? true
        let dryRun = try arguments.bool("dryRun") ?? false

        var added = 0, skipped = 0
        func add(_ task: NewTask, under parentId: String?, isNewParent: Bool) -> JSON {
            let existing = isNewParent && task.key == nil
                ? nil : match(task, under: parentId, byTitle: skipExisting && !isNewParent)
            var result: JSON = ["title": task.title, "status": existing == nil ? "added" : "skipped"]
            var id = existing?.id
            if existing != nil {
                skipped += 1
            } else {
                added += 1
                if !dryRun { id = create(task, under: parentId) }
            }
            result["id"] = id
            if !task.children.isEmpty {
                // 終わらせた親の下に新しい子を足すと、どこからも見えなくなる
                if existing?.isCompleted == true {
                    skipped += Self.count(task.children)
                } else {
                    result["children"] = task.children.map { add($0, under: id, isNewParent: existing == nil) }
                }
            }
            return result
        }
        // 「新しいものを上に」の設定では 1 件ずつ先頭に入るので、後ろから足して渡された順に並べる
        let reversed = parent == nil && TaskListViewModel.NewTaskPlacement.current == .top
        var results = (reversed ? tasks.reversed() : tasks).map { add($0, under: parent?.id, isNewParent: false) }
        if reversed { results.reverse() }
        return (["tasks": results, "added": added, "skipped": skipped, "dryRun": dryRun], !dryRun && added > 0)
    }

    private static func count(_ tasks: [NewTask]) -> Int { tasks.reduce(0) { $0 + 1 + count($1.children) } }

    private func create(_ task: NewTask, under parentId: String?) -> String {
        let id = taskList.addTask(title: task.title, priority: task.priority, parentId: parentId)
        if let due = task.due { taskList.setDue(due, forTaskId: id) }
        if let notes = task.notes { taskList.setNotes(notes, forTaskId: id) }
        if let nextStep = task.nextStep { taskList.setNextStep(nextStep, forTaskId: id) }
        if let key = task.key { taskList.setKey(key, forTaskId: id) }
        return id
    }

    /// すでにある同じタスク。目印があれば終わったものも含めて目印で、無ければ同じ親の下の未完了の題名で見分ける
    private func match(_ task: NewTask, under parentId: String?, byTitle: Bool) -> TodoTask? {
        if let key = task.key { return taskList.taskList.tasks.first { $0.key == key } }
        guard byTitle else { return nil }
        let title = DueDate.titleWithoutDate(DueDate.normalize(task.title, createdAt: Date()))
        return taskList.taskList.tasks.first {
            !$0.isCompleted && $0.parentId == parentId && $0.titleWithoutDue == title
        }
    }

    private func parse(_ item: Arguments, keys: inout Set<String>) throws -> NewTask {
        try item.allow("title", "priority", "due", "notes", "nextStep", "key", "children")
        let key = try item.string("key")
        if let key {
            guard !key.isEmpty else { throw AutomationError.invalid("key must not be empty.") }
            guard keys.insert(key).inserted else { throw AutomationError.invalid("The key \(key) is used twice.") }
        }
        return NewTask(
            title: try Self.title(try item.required("title")),
            priority: try item.string("priority").map(Self.priority) ?? .medium,
            due: try item.string("due").map(date), notes: try item.string("notes"),
            nextStep: try item.string("nextStep"), key: key,
            children: try item.has("children") ? item.objects("children").map { try parse($0, keys: &keys) } : [])
    }

    private func editTasks(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("edits")
        // 先に全部確かめてから変える
        let changes = try arguments.objects("edits").map { item -> (TodoTask, () -> Void) in
            try item.allow("id", "title", "priority", "due", "notes", "appendNotes", "nextStep")
            let task = try find(try item.required("id"))
            let title = try item.string("title").map(Self.title)
            let priority = try item.string("priority").map(Self.priority)
            let due = try item.string("due", clearable: true).map { $0.isEmpty ? nil : try date($0) }
            let notes = try item.string("notes", clearable: true)
            let extra = try item.string("appendNotes")
            let nextStep = try item.string("nextStep", clearable: true)
            guard title ?? notes ?? extra ?? nextStep != nil || priority != nil || due != nil else {
                throw AutomationError.invalid("Nothing to change for \(task.id).")
            }
            return (task, {
                if let title {
                    // 締切は題名の先頭に入っている。題名だけを直したときに消さない
                    let hasDate = DueDate.date(in: DueDate.normalize(title, createdAt: task.createdAt), base: task.createdAt) != nil
                    let full = hasDate ? title : DueDate.setting(task.due, in: title, createdAt: task.createdAt)
                    taskList.renameTask(id: task.id, title: full)
                }
                if let due { taskList.setDue(due, forTaskId: task.id) }
                if let priority { taskList.setPriority(priority, forTaskId: task.id) }
                if let notes { taskList.setNotes(notes, forTaskId: task.id) }
                if let extra {
                    let current = taskList.taskList.tasks.first { $0.id == task.id }?.notes
                    taskList.setNotes([current, extra].compactMap { $0 }.joined(separator: "\n"), forTaskId: task.id)
                }
                if let nextStep { taskList.setNextStep(nextStep, forTaskId: task.id) }
            })
        }
        let before = taskList.taskList.tasks
        for (_, change) in changes { change() }
        syncTimerTask()
        return (["tasks": try changes.map { json(try find($0.0.id)) }], taskList.taskList.tasks != before)
    }

    private enum Place {
        case before(String), after(String), first(String?), last(String?)
    }

    /// 並べ替えと、親の付け替え。サブタスクは一緒に動く
    private func moveTasks(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("moves")
        let tasks = taskList.taskList.tasks
        // 完了した親の下にある未完了のタスクは、画面では一番上の階層に出る。ここでもそう扱う
        let open = Set(tasks.filter { !$0.isCompleted }.map(\.id))
        var parents: [String: String] = [:]
        for task in tasks { parents[task.id] = task.parentId.flatMap { open.contains($0) ? $0 : nil } }

        func findOpen(_ id: String) throws -> TodoTask {
            let task = try find(id)
            guard !task.isCompleted else { throw AutomationError.conflict("“\(task.title)” is done. Reopen it first.") }
            return task
        }
        // 前の移動が済んだものとして、先に全部確かめてから動かす
        var leavesSort = false
        let moves = try arguments.objects("moves").map { item -> ([String], Place) in
            try item.allow("ids", "parent", "position", "before", "after")
            let moved = try item.strings("ids").map(findOpen)
            guard Set(moved.map(\.id)).count == moved.count else { throw AutomationError.invalid("ids has the same task twice.") }
            let before = try item.string("before"), after = try item.string("after")
            let parent = try item.string("parent", clearable: true), position = try item.string("position")
            guard [before, after, parent].compactMap({ $0 }).count == 1 else {
                throw AutomationError.invalid("Give exactly one of parent, before, or after for each move.")
            }
            guard position == nil || parent != nil && ["first", "last"].contains(position) else {
                throw AutomationError.invalid("position must be first or last, together with parent.")
            }
            let place: Place, newParent: String?
            if let anchor = try (before ?? after).map(findOpen) {
                guard !moved.contains(where: { $0.id == anchor.id }) else {
                    throw AutomationError.invalid("A task cannot be placed next to itself.")
                }
                place = before != nil ? .before(anchor.id) : .after(anchor.id)
                newParent = parents[anchor.id]
            } else {
                newParent = try parent.flatMap { $0.isEmpty ? nil : try findOpen($0).id }
                place = position == "first" ? .first(newParent) : .last(newParent)
            }
            for task in moved {
                var ancestor = newParent
                var visited: Set<String> = []
                while let id = ancestor, visited.insert(id).inserted {
                    guard id != task.id else { throw AutomationError.conflict("“\(task.title)” cannot go under itself.") }
                    ancestor = parents[id]
                }
                parents[task.id] = newParent
            }
            if newParent == nil, parent == nil || position != nil { leavesSort = true }
            return (moved.map(\.id), place)
        }

        // 一覧の先頭を対象に計っているとき、並べ替えただけで記録先が変わらないようにする
        if timer.isPhaseStarted, taskList.currentTaskId == nil, let current = taskList.currentTask {
            taskList.selectTask(id: current.id)
        }
        let old = taskList.taskList.tasks
        for (ids, place) in moves { move(ids, to: place) }
        let changed = taskList.taskList.tasks != old
        // 画面で動かしたときと同じ。一番上の階層に自分で順番を付けたら、自動の並べ替えをやめる
        if changed, leavesSort {
            UserDefaults.standard.set(FocusedMainView.SortState.unsorted.rawValue, forKey: "sortState")
        }
        syncTimerTask()
        return (["tasks": try moves.flatMap(\.0).map { json(try find($0)) }], changed)
    }

    private func move(_ ids: [String], to place: Place) {
        let tasks = taskList.taskList.tasks
        let open = Set(tasks.filter { !$0.isCompleted }.map(\.id))
        func siblings(under parent: String?) -> [String] {
            tasks.filter { task in
                open.contains(task.id) && !ids.contains(task.id) && task.parentId.flatMap { open.contains($0) ? $0 : nil } == parent
            }.map(\.id)
        }
        func parent(of id: String) -> String? {
            tasks.first { $0.id == id }?.parentId.flatMap { open.contains($0) ? $0 : nil }
        }
        let newParent: String?, next: String?
        switch place {
        case .before(let anchor): (newParent, next) = (parent(of: anchor), anchor)
        case .after(let anchor):
            newParent = parent(of: anchor)
            next = siblings(under: newParent).drop { $0 != anchor }.dropFirst().first
        case .first(let parent): (newParent, next) = (parent, siblings(under: parent).first)
        case .last(let parent): (newParent, next) = (parent, nil)
        }
        for id in ids {
            if next == nil, let newParent {
                taskList.makeSubtask(taskId: id, parentId: newParent)
            } else {
                taskList.moveTask(id, before: next, newParentId: newParent)
            }
        }
    }

    private func duplicateTasks(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("ids")
        let copies = try arguments.strings("ids").map(find).compactMap { taskList.duplicateTask(id: $0.id) }
        return (["tasks": try copies.map { json(try find($0)) }], !copies.isEmpty)
    }

    private func completeTasks(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("ids", "includeSubtasks")
        let tasks = try arguments.strings("ids").map(find)
        let ids = Set(tasks.map(\.id))
        if try arguments.bool("includeSubtasks") != true {
            for task in tasks {
                let open = taskList.getSubtaskIds(for: task.id).filter { id in
                    !ids.contains(id) && taskList.taskList.tasks.contains { $0.id == id && !$0.isCompleted }
                }
                guard open.isEmpty else {
                    throw AutomationError.conflict(
                        "“\(task.title)” has \(open.count) open subtasks. Complete them first, or set includeSubtasks.")
                }
            }
        }
        var changed = false
        for task in tasks where taskList.taskList.tasks.contains(where: { $0.id == task.id && !$0.isCompleted }) {
            changed = true
            let current = taskList.currentTaskId
            taskList.completeTask(id: task.id)
            // 画面で完了したときと同じ進み方。ただし、別のタスクで作業中なら選択は動かさない
            guard current != nil, taskList.currentTaskId == nil else { continue }
            if taskList.focusParentIfSubtasksDone(for: task.id) == nil { taskList.advanceToNextTask(after: task.id) }
        }
        syncTimerTask()
        return (["tasks": try tasks.map { json(try find($0.id)) }, "currentTask": taskList.currentTask.map(json) ?? NSNull()], changed)
    }

    private func reopenTasks(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("ids")
        let tasks = try arguments.strings("ids").map(find)
        let done = tasks.filter(\.isCompleted)
        for task in done { taskList.uncompleteTask(id: task.id) }
        return (["tasks": try tasks.map { json(try find($0.id)) }], !done.isEmpty)
    }

    private func selectTask(_ arguments: Arguments) throws -> JSON {
        try arguments.allow("id")
        try select(try arguments.required("id"))
        return status()
    }

    private func select(_ id: String) throws {
        let task = try find(id)
        guard !task.isCompleted else { throw AutomationError.conflict("“\(task.title)” is done. Reopen it first.") }
        taskList.selectTask(id: task.id)
        syncTimerTask()
    }

    // MARK: - Timer

    private func startTimer(_ arguments: Arguments) throws -> JSON {
        try arguments.allow("id")
        if let id = try arguments.string("id") { try select(id) }
        guard timer.currentPhase != .work || taskList.currentTask != nil else {
            throw AutomationError.conflict("There is no task to work on. Add one first.")
        }
        syncTimerTask()
        timer.start()
        return status()
    }

    private func skipPhase(_ arguments: Arguments) throws -> JSON {
        try arguments.allow()
        guard !timer.isTimetableActive else {
            throw AutomationError.conflict("The timetable is running, so the timer cannot skip ahead.")
        }
        timer.skip()
        return status()
    }

    private func extendTimer(_ arguments: Arguments) throws -> JSON {
        try arguments.allow()
        guard timer.canExtend else {
            throw AutomationError.conflict("There is no work session to extend right now.")
        }
        timer.extend()
        return status()
    }

    // MARK: - Plan

    private func getPlan(_ arguments: Arguments) throws -> JSON {
        try arguments.allow("day")
        let today = planner.plan.day
        let day = try arguments.string("day").map { DayPlan.dayKey(for: try date($0)) } ?? today
        let plan = planner.dayPlan(day) ?? DayPlan(day: day)
        var result: JSON = ["day": day, "blocks": plan.blocks.sorted { $0.startSlot < $1.startSlot }.map(json)]
        if day == today {
            result["now"] = DayPlanFormat.time(slot: planner.currentSlot)
            // 予定の題名は渡さない。空いているかどうかだけ分かればよい
            result["busy"] = planner.busy.sorted { $0.startSlot < $1.startSlot }.map {
                ["start": DayPlanFormat.time(slot: $0.startSlot), "end": DayPlanFormat.time(slot: $0.endSlot)]
            }
        }
        return result
    }

    private func json(_ block: TimeBlock) -> JSON {
        [
            "id": block.id, "taskId": block.taskId, "title": block.title.map(DueDate.titleWithoutDate) ?? "",
            "start": DayPlanFormat.time(slot: block.startSlot), "end": DayPlanFormat.time(slot: block.endSlot),
            "minutes": block.length * DayPlan.slotMinutes, "isDone": block.isDone ?? false,
        ]
    }

    private func addToPlan(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("items")
        let items = try arguments.objects("items").map { item -> (TodoTask, Int?, Int) in
            try item.allow("id", "start", "minutes")
            let task = try find(try item.required("id"))
            guard !task.isCompleted else { throw AutomationError.conflict("“\(task.title)” is done.") }
            return (task, try item.string("start").map(Self.slot), try Self.length(try item.int("minutes") ?? 30))
        }
        let blocks = try planner.arrange {
            try items.map { task, slot, length in
                guard let block = planner.insert(taskId: task.id, title: task.title, at: slot, length: length) else {
                    let place = slot.map { "at \(DayPlanFormat.time(slot: $0))" } ?? "left today"
                    throw AutomationError.conflict(
                        "No free \(length * DayPlan.slotMinutes) minutes \(place) for “\(task.title)”. Nothing was planned.")
                }
                return block
            }
        }
        return (["blocks": blocks.map(json)], !blocks.isEmpty)
    }

    private func movePlanBlock(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("blockId", "start", "minutes")
        let block = try findBlock(try arguments.required("blockId"))
        let slot = try arguments.string("start").map(Self.slot) ?? block.startSlot
        let length = try arguments.int("minutes").map(Self.length) ?? block.length
        guard planner.rearrange(blockId: block.id, to: slot, length: length) else {
            throw AutomationError.conflict("That time is not free. Nothing was moved.")
        }
        let moved = planner.plan.blocks.first { $0.id == block.id } ?? block
        return (["block": json(moved)], moved != block)
    }

    /// 計画から外す。タスクは残る
    private func removeFromPlan(_ arguments: Arguments) throws -> (JSON, Bool) {
        try arguments.allow("blockIds")
        let blocks = try arguments.strings("blockIds").map(findBlock)
        // やり終えたブロックは今日の記録
        if let done = blocks.first(where: { $0.isDone == true }) {
            throw AutomationError.conflict("The block for “\(done.title ?? "")” is done and stays as a record. Nothing was removed.")
        }
        try planner.arrange { for block in blocks { planner.remove(blockId: block.id) } }
        return (["blocks": blocks.map(json)], !blocks.isEmpty)
    }

    private func findBlock(_ id: String) throws -> TimeBlock {
        let matches = planner.plan.blocks.filter { $0.id == id || id.count >= Self.shortestId && $0.id.lowercased().hasPrefix(id.lowercased()) }
        guard matches.count == 1, let block = matches.first else {
            throw AutomationError.notFound("No block \(id) in today’s plan.")
        }
        return block
    }

    // MARK: - Report

    private func report(_ arguments: Arguments) throws -> JSON {
        try arguments.allow("from", "to")
        let calendar = Calendar.current
        let to = try arguments.string("to").map(date) ?? calendar.startOfDay(for: Date())
        let from = try arguments.string("from").map(date) ?? to
        guard from <= to else { throw AutomationError.invalid("from must not be after to.") }
        guard (calendar.dateComponents([.day], from: from, to: to).day ?? 0) < 366 else {
            throw AutomationError.invalid("The range must be at most one year. Tomado keeps about 30 days.")
        }
        let sharesTitles = UserDefaults.standard.bool(forKey: AutomationServer.shareTitlesKey)
        let tasks = taskList.taskList.tasks

        func summary(_ plans: [DayPlan]) -> JSON {
            let items = ReviewItem.items(in: plans, tasks: tasks)
            var result: JSON = [
                "workedSeconds": plans.reduce(0) { $0 + $1.totalWorkedSeconds },
                // どのタスクにも入れていない自動記録。中身は、設定で許したときだけ渡す
                "unsortedSeconds": plans.reduce(0) { $0 + $1.unsortedSeconds },
                "tasks": items.filter { !$0.isUnsorted && !$0.isRegular }.map {
                    ["id": $0.id, "title": DueDate.titleWithoutDate($0.title), "seconds": $0.seconds] as JSON
                },
                // いつもの作業（メールなど）。タスクではないので、ID は渡さない
                "regularWork": items.filter(\.isRegular).map { ["name": $0.title, "seconds": $0.seconds] as JSON },
            ]
            if sharesTitles {
                result["unsorted"] = items.filter(\.isUnsorted).map {
                    ["app": $0.sessions[0].appName, "title": $0.sessions[0].title ?? "", "seconds": $0.seconds] as JSON
                }
            }
            return result
        }

        var plans: [DayPlan] = []
        var day = from
        while day <= to {
            if let plan = planner.dayPlan(DayPlan.dayKey(for: day)), !plan.isEmpty { plans.append(plan) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return summary(plans).merging([
            "from": DayPlan.dayKey(for: from), "to": DayPlan.dayKey(for: to),
            "days": plans.map { summary([$0]).merging(["day": $0.day]) { $1 } },
        ]) { $1 }
    }

    // MARK: - Values

    private static let shortestId = 4

    /// ID の全体か、1 つに決まる先頭の数文字
    private func find(_ id: String) throws -> TodoTask {
        let tasks = taskList.taskList.tasks
        if let exact = tasks.first(where: { $0.id == id }) { return exact }
        let matches = id.count >= Self.shortestId ? tasks.filter { $0.id.lowercased().hasPrefix(id.lowercased()) } : []
        if matches.count > 1 { throw AutomationError.conflict("\(id) matches \(matches.count) tasks. Use more characters.") }
        guard let task = matches.first else { throw AutomationError.notFound("No task with the ID \(id).") }
        return task
    }

    /// YYYY-MM-DD のほか、画面の入力欄と同じ 1/15・today・明日 も読む
    private func date(_ text: String) throws -> Date {
        let calendar = Calendar.current
        if let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})/) {
            let parts = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
            if let date = calendar.date(from: parts), calendar.dateComponents([.year, .month, .day], from: date) == parts { return date }
        } else {
            let now = Date()
            if let date = DueDate.date(in: DueDate.normalize(text + " x", createdAt: now), base: now) { return date }
        }
        throw AutomationError.invalid("“\(text)” is not a date. Use YYYY-MM-DD.")
    }

    private static func title(_ text: String) throws -> String {
        let title = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw AutomationError.invalid("title must not be empty.") }
        return title
    }

    private static func name(of priority: Priority) -> String {
        switch priority {
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        }
    }

    private static func priority(_ text: String) throws -> Priority {
        guard let match = Priority.allCases.first(where: { name(of: $0) == text || $0.symbol == text }) else {
            throw AutomationError.invalid("priority must be low, medium, or high.")
        }
        return match
    }

    private static func slot(_ text: String) throws -> Int {
        guard let match = text.wholeMatch(of: /(\d{1,2}):(\d{2})/), let hour = Int(match.1), let minute = Int(match.2),
              hour < 24, minute < 60, minute % DayPlan.slotMinutes == 0 else {
            throw AutomationError.invalid("“\(text)” is not a start time. Use HH:MM on a quarter hour, such as 14:15.")
        }
        return hour * 4 + minute / DayPlan.slotMinutes
    }

    private static func length(_ minutes: Int) throws -> Int {
        guard (1...24 * 60).contains(minutes) else { throw AutomationError.invalid("minutes must be between 1 and 1440.") }
        return (minutes + DayPlan.slotMinutes - 1) / DayPlan.slotMinutes
    }
}

/// 受け取った引数。型違いと知らない名前は、黙って無視せずに断る（打ち間違いに気づけるように）
struct Arguments {
    private let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }

    func allow(_ names: String...) throws {
        let unknown = values.keys.filter { !names.contains($0) }.sorted()
        guard unknown.isEmpty else {
            throw AutomationError.invalid("Unknown argument: \(unknown.joined(separator: ", ")).")
        }
    }

    func has(_ name: String) -> Bool { values[name] != nil && !(values[name] is NSNull) }

    /// - Parameter clearable: true なら null を「空にする」と読む（空文字を返す）
    func string(_ name: String, clearable: Bool = false) throws -> String? {
        guard let value = values[name] else { return nil }
        if value is NSNull { return clearable ? "" : nil }
        guard let text = value as? String else { throw AutomationError.invalid("\(name) must be a string.") }
        return text
    }

    func required(_ name: String) throws -> String {
        guard let text = try string(name) else { throw AutomationError.invalid("\(name) is required.") }
        return text
    }

    func bool(_ name: String) throws -> Bool? {
        guard has(name) else { return nil }
        guard let number = values[name] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw AutomationError.invalid("\(name) must be true or false.")
        }
        return number.boolValue
    }

    func int(_ name: String) throws -> Int? {
        guard has(name) else { return nil }
        guard let number = values[name] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let value = Int(exactly: number.doubleValue) else {
            throw AutomationError.invalid("\(name) must be a whole number.")
        }
        return value
    }

    func strings(_ name: String) throws -> [String] {
        guard let list = values[name] as? [String], !list.isEmpty else {
            throw AutomationError.invalid("\(name) must be a list of strings with at least one item.")
        }
        return list
    }

    func objects(_ name: String) throws -> [Arguments] {
        guard let list = values[name] as? [[String: Any]], !list.isEmpty else {
            throw AutomationError.invalid("\(name) must be a list of objects with at least one item.")
        }
        return list.map(Arguments.init)
    }
}
