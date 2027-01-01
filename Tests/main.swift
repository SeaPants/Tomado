import AppKit
import SwiftUI
var fails = 0
func check(_ ok: Bool, _ n: String, _ d: Any = "") {
    print(ok ? "PASS" : "FAIL", n, ok ? "" : "\(d)"); if !ok { fails += 1 }
}
@MainActor func spin(_ s: Double = 0.05) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
final class Fake {
    var t = Date(timeIntervalSince1970: 1_800_000_000); var up: TimeInterval = 1000; var idle: TimeInterval = 0
}
@MainActor func rig(_ work: Int = 10, _ brk: Int = 5) -> (PomodoroTimer, TaskListViewModel, Fake) {
    let f = Fake(); let t = PomodoroTimer(); t.soundEnabled = false; t.timetableEnabled = false
    t.clock.now = { f.t }; t.clock.uptime = { f.up }; t.clock.idleSeconds = { f.idle }
    t.updateSettings(workMinutes: work, breakMinutes: brk, longBreakMinutes: 20, pomodorosUntilLongBreak: 4)
    let v = TaskListViewModel(); v.clearAll(); v.addTask(title: "A"); v.closeUndoGroup()
    t.setCurrentTask(v.taskList.tasks[0]); return (t, v, f)
}
@MainActor func adv(_ t: PomodoroTimer, _ f: Fake, _ secs: Int, step: Int = 1) {
    for _ in 0..<(secs / step) { f.t += Double(step); f.up += Double(step); t.handleTick() }
}
@MainActor func sleepFor(_ f: Fake, _ s: Double) { f.t += s }
@MainActor func secs(_ v: TaskListViewModel) -> Int {
    spin(); return v.taskList.tasks.first { $0.title == "A" }?.workedSeconds ?? -1
}
@MainActor func run() {
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 600);
        check(
            t.currentPhase == .break_ && secs(v) == 600 && v.taskList.tasks[0].pomodoros == 1, "full session = 10m, 1x",
            (t.currentPhase, secs(v)));
        t.pause()
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 60); sleepFor(f, 120); f.up += 1; f.t += 1; t.handleTick()
        check(
            t.isRunning && t.remainingSeconds == 539, "short sleep excluded, keeps running",
            (t.isRunning, t.remainingSeconds));
        t.pause(); check(secs(v) == 61, "short sleep not worked", secs(v))
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 60); sleepFor(f, 8 * 3600); f.up += 1; f.t += 1; t.handleTick()
        check(!t.isRunning && t.currentPhase == .work, "overnight sleep pauses");
        check(secs(v) == 60, "overnight not worked", secs(v)); t.start(); f.t += 1; f.up += 1; t.handleTick();
        check(t.remainingSeconds >= 538 && t.remainingSeconds <= 540, "resumes where left", t.remainingSeconds);
        t.pause()
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 595); f.t += 300; f.up += 300; t.handleTick();
        check(secs(v) == 600, "late tick capped at session length", secs(v)); t.pause()
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 600); f.idle = 200; adv(t, f, 300)
        check(t.isAwaitingReturn && !t.isRunning && t.currentPhase == .work, "away at break end -> waits");
        check(TomadoFormat.phase(t).contains("awaiting"), "label"); adv(t, f, 900); t.checkReturn();
        check(!t.isRunning, "still waiting"); f.idle = 0; t.checkReturn();
        check(t.isRunning && !t.isAwaitingReturn, "back -> starts"); adv(t, f, 60); t.pause();
        check(secs(v) == 660, "away time not worked", secs(v))
    }
    do {
        let (t, _, f) = rig(); t.start(); adv(t, f, 900);
        check(t.isRunning && t.currentPhase == .work, "present -> auto start"); t.pause()
    }
    do {
        let (t, _, f) = rig(); t.start(); adv(t, f, 610); sleepFor(f, 7200); f.t += 1; f.up += 1; t.handleTick();
        check(
            !t.isRunning && t.currentPhase == .work && !t.isPhaseStarted, "slept through break -> ready",
            (t.isRunning, t.currentPhase))
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 100);
        let ok = t.applyDurations(workMinutes: 35, breakMinutes: 10, longBreakMinutes: 30, pomodorosUntilLongBreak: 4);
        f.t += 1; f.up += 1; t.handleTick()
        check(
            !ok && t.isRunning && t.remainingSeconds == 499 && t.phaseTotalSeconds == 600,
            "preset mid-session keeps session", (t.remainingSeconds, t.phaseTotalSeconds));
        adv(t, f, 499);
        check(t.currentPhase == .break_ && t.remainingSeconds == 600, "next phase uses new length", t.remainingSeconds);
        _ = v; t.pause()
    }
    do {
        let (t, _, _) = rig();
        check(
            t.applyDurations(workMinutes: 35, breakMinutes: 10, longBreakMinutes: 30, pomodorosUntilLongBreak: 4)
                && t.remainingSeconds == 2100, "idle preset immediate")
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 100); let s = t.snapshot(); t.resetCycle();
        v.registerUndo { t.restore(s) }; check(t.remainingSeconds == 600 && !t.isRunning, "reset"); v.undo();
        check(t.isRunning && t.remainingSeconds == 500, "undo reset", (t.isRunning, t.remainingSeconds)); adv(t, f, 10);
        check(t.remainingSeconds == 490, "continues after undo", t.remainingSeconds); t.pause()
    }
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 100); t.pause(); f.t += 50; f.up += 50; let t2 = PomodoroTimer();
        check(t2.isPhaseStarted && t2.remainingSeconds == 500, "restart keeps paused session", t2.remainingSeconds);
        _ = v
    }
    // timetable + sleep
    do {
        let (t, v, f) = rig(); let c = Calendar.current; f.t = c.date(bySettingHour: 9, minute: 0, second: 1, of: f.t)!;
        t.timetable = .standard; t.timetableEnabled = true; t.start(); adv(t, f, 60); let gap = 4 * 60.0; f.t += gap;
        f.t += 1; f.up += 1; t.handleTick(); t.pause();
        check((60...62).contains(secs(v)), "timetable: sleep not worked", secs(v)); t.timetableEnabled = false
    }
    // tasks
    let v = TaskListViewModel(); v.clearAll()
    for n in ["C", "B", "A"] { v.addTask(title: n) }
    func id(_ n: String) -> String { v.taskList.tasks.first { $0.title == n }!.id }
    func order() -> String { v.tasksInHierarchyOrder().map(\.title).joined() }
    v.closeUndoGroup(); check(order() == "ABC", "setup", order())
    v.selectTask(id: id("A")); spin(); v.postponeCurrentTask();
    check(
        order() == "BCA" && v.currentTask?.title == "B", "postpone moves to end", (order(), v.currentTask?.title ?? ""));
    spin()
    v.undo();
    check(order() == "ABC" && v.currentTask?.title == "A", "undo postpone", (order(), v.currentTask?.title ?? ""));
    v.redo(); check(order() == "BCA" && v.currentTask?.title == "B", "redo"); v.undo()
    v.addTask(title: "x", parentId: id("A")); v.addTask(title: "y", parentId: id("A")); v.closeUndoGroup();
    check(order() == "AxyBC", "sub", order())
    v.selectTask(id: id("x")); spin(); v.postponeCurrentTask();
    check(order() == "AyxBC" && v.currentTask?.title == "y", "postpone within siblings", order()); spin()
    v.completeTask(id: id("y")); spin(); v.selectTask(id: id("x")); spin(); v.postponeCurrentTask();
    check(
        v.currentTask?.title == "B" && order() == "BCAx", "only child -> parent goes back",
        (order(), v.currentTask?.title ?? ""));
    spin()
    v.selectTask(id: id("A")); v.selectNeighbor(offset: 1); check(v.currentTask?.title == "x", "arrow down");
    v.selectNeighbor(offset: 1); check(v.currentTask?.title == "x", "stops at end")
    spin(); let before = v.taskList.tasks; v.clearAll(); spin();
    v.addPomodoroProgress(0.5, seconds: 30, toTaskId: "none"); v.undo();
    check(v.taskList.tasks == before, "undo clear all"); spin()
    v.addPomodoroProgress(0.5, seconds: 300, toTaskId: id("B")); v.renameTask(id: id("C"), title: "C2"); spin();
    v.addPomodoroProgress(0.5, seconds: 300, toTaskId: id("B")); v.undo();
    check(
        v.taskList.tasks.contains { $0.title == "C" }
            && v.taskList.tasks.first { $0.title == "B" }?.workedSeconds == 600, "undo keeps worked time");
    spin()
    v.setNotes(" memo\nline2 ", forTaskId: id("B"));
    check(v.taskList.tasks.first { $0.title == "B" }?.notes == "memo\nline2", "notes"); spin()
    // export round trip（クリップボードは元に戻す）
    let pb = NSPasteboard.general; let saved = pb.string(forType: .string)
    v.exportToClipboard(); let text = pb.string(forType: .string)!;
    check(text.contains("B !! (0:10)"), "export time", text); v.clearAll(); _ = v.importFromClipboard();
    check(v.taskList.tasks.first { $0.title == "B" }?.workedSeconds == 600, "import time")
    pb.clearContents(); pb.setString("- [ ] 会議 (10:30)", forType: .string); _ = v.importFromClipboard();
    check(
        v.taskList.tasks.contains { $0.title == "会議 (10:30)" && $0.workedSeconds == nil },
        "title with clock time untouched")
    pb.clearContents(); if let saved { pb.setString(saved, forType: .string) }
    // old JSON
    let old =
        #"{"tasks":[{"id":"o","title":"old","priority":2,"isCompleted":false,"pomodoros":3,"createdAt":0,"indentLevel":0}],"lastModified":0}"#
    let dec = try? JSONDecoder().decode(TaskList.self, from: Data(old.utf8));
    check(dec?.tasks[0].effortLabel == "3×", "old tasks.json reads", dec as Any)
    let oldPlan =
        #"{"2026-12-01":{"day":"2026-12-01","blocks":[{"id":"b","taskId":"o","startSlot":40,"length":2}],"worked":{"40":{"o":600}}}}"#
    check(
        (try? JSONDecoder().decode([String: DayPlan].self, from: Data(oldPlan.utf8))) != nil, "old dayplans.json reads")
    // planner
    v.clearAll(); for n in ["C", "B", "A"] { v.addTask(title: n) }; spin()
    let dir = FileManager.default.appStorageURL(); let y = DayPlan.dayKey(for: Date().addingTimeInterval(-86400))
    var past = DayPlan(
        day: y,
        blocks: [
            TimeBlock(taskId: id("A"), startSlot: 40, length: 4), TimeBlock(taskId: id("B"), startSlot: 44, length: 2),
        ]);
    past.worked = [40: [id("A"): 900]]
    try! JSONEncoder().encode([y: past]).write(to: dir.appendingPathComponent("dayplans.json"))
    let p = DayPlanner(); p.attach(taskList: v)
    let left = p.leftovers(tasks: v.taskList.tasks);
    check(left.map(\.length) == [3, 2], "leftovers minus worked", left)
    check(p.workedSecondsByTask[id("A")] == 900, "history seconds")
    let n = p.placeLeftovers(tasks: v.taskList.tasks);
    check(
        n == 2 && p.plan.blocks.count == 2 && p.leftovers(tasks: v.taskList.tasks).isEmpty, "place leftovers",
        p.plan.blocks)
    p.showEarlierDay(); check(p.shownPlan.day == y && !p.hasEarlierDay, "earlier day"); p.showLaterDay();
    check(p.viewingDay == nil, "back to today")
    v.completeTask(id: id("A")); spin(); v.clearCompleted(); spin();
    check(
        p.plan.blocks.count == 2 && p.plan.blocks.contains { $0.title == "A" && $0.isDone == true },
        "done block survives clearing", p.plan.blocks)
    v.deleteTask(id: id("B")); spin(); check(p.plan.blocks.count == 1, "deleted open task leaves plan"); v.undo();
    spin(); check(p.plan.blocks.count == 2, "undo delete restores block")
    var day = DayPlan(day: "x", blocks: (0..<8).map { TimeBlock(taskId: "task\($0)", startSlot: $0, length: 1) });
    day.assignTints(paletteSize: 8); check(Set(day.tints!.values).count == 8, "8 tasks 8 colors", day.tints!)
    // tracker + guides tests // recorder tests
    check(
        TreeGuides.continuations(levels: [0, 1, 2, 1, 2, 2, 0, 1]) == [
            [], [true], [true, false], [false], [false, true], [false, false], [], [false],
        ], "tree guides", TreeGuides.continuations(levels: [0, 1, 2, 1, 2, 2, 0, 1]))
    do {
        let (t, v, f) = rig(); let p = DayPlanner(); let c = Calendar.current;
        for k in ["appTrackingRules", "appTrackingExcluded"] { UserDefaults.standard.removeObject(forKey: k) }
        UserDefaults.standard.set(false, forKey: AppTracker.enabledKey)
        p.onCredit = { v.adjustWork(seconds: $1, taskId: $0) }; p.attach(taskList: v)
        for n in ["P", "Q"] { v.addTask(title: n) };
        func id(_ n: String) -> String { v.taskList.tasks.first { $0.title == n }!.id };
        func ws(_ n: String) -> Int { v.taskList.tasks.first { $0.title == n }?.workedSeconds ?? 0 }
        let tr = AppTracker(); tr.clock = t.clock; var front: AppTracker.App? = nil; tr.frontmost = { front };
        tr.attach(planner: p, taskList: v)
        func app(_ n: String) -> AppTracker.App { .init(id: "x." + n, name: n) }
        // 前面をその場で切り替え（本物では activate 通知が advance を呼ぶ）
        func use(_ n: String?, _ secs: Int, active: Bool = true) {
            front = n.map(app); tr.advance(); var left = secs;
            while left > 0 {
                let d = min(15, left); f.t += Double(d); f.up += Double(d); f.idle = active ? 0 : f.idle + Double(d);
                left -= d; tr.advance()
            }
        }
        func ses(_ n: String) -> [AppSession] {
            (p.plan.sessions ?? []).filter { $0.appName == n }.sorted { $0.span.start < $1.span.start }
        }
        f.t = c.date(bySettingHour: 13, minute: 0, second: 0, of: Date())!; let base = p.plan.totalWorkedSeconds
        use("A", 600); use("B", 600); use("C", 300); use("A", 300); use("B", 300); use("Z", 20); use("A", 280)
        check(
            ses("A").map(\.seconds) == [2400] && ses("B").map(\.seconds) == [1500] && ses("C").map(\.seconds) == [300],
            "parallel spans overlap", p.plan.sessions as Any)
        check(ses("Z").isEmpty, "glance ignored");
        check(p.plan.totalWorkedSeconds == base, "unsorted time is not work yet")
        check(p.workLog.map(\.first.name) == ["A", "B", "C"], "waiting list", p.workLog.map(\.first.name))
        AppSessionActions.assign(ses("A"), to: [id("P")], planner: p, taskListVM: v);
        AppSessionActions.assign(ses("B"), to: [id("Q")], planner: p, taskListVM: v)
        check(
            ws("P") == 2400 && ws("Q") == 1500 && p.plan.totalWorkedSeconds == base + 3900,
            "overlap counted for each task", (ws("P"), ws("Q"), p.plan.totalWorkedSeconds - base))
        AppSessionActions.assign(ses("C"), to: [id("P")], planner: p, taskListVM: v);
        check(ws("P") == 2400, "two apps, same task: once", ws("P"))
        use("A", 120); check(ws("P") == 2520, "keeps growing automatically", ws("P"))
        use(nil, 1000); use("A", 300);
        check(
            ses("A").count == 2 && ses("A")[1].taskIds == [id("P")] && ses("A")[0].seconds == 2520,
            "away >15m = new session, auto sorted", ses("A"))
        use("A", 1200, active: false);
        check(ses("A")[1].seconds == 300, "idle trimmed to last input", ses("A").last!.seconds); f.idle = 0
        use("A", 90); f.t += 7200; f.t += 1; f.up += 1; tr.advance();
        check(ses("A").count == 3 && ses("A")[2].seconds == 90, "sleep not counted", ses("A").map(\.seconds))
        use("A", 120); let n0 = ses("A").count; v.completeTask(id: id("P")); spin(); use("A", 120);
        check(
            ses("A").count == n0 + 1 && ses("A").last!.taskIds.isEmpty, "finished task stops collecting",
            ses("A").last as Any)
        let q0 = ws("Q"); let sB = ses("B")[0];
        AppSessionActions.toggle([sB], taskId: id("A"), planner: p, taskListVM: v);
        check(Set(p.session(id: sB.id)!.taskIds) == Set([id("Q"), id("A")]) && ws("A") >= 1500, "one app, two tasks");
        v.undo();
        check(
            p.session(id: sB.id)!.taskIds == [id("Q")] && ws("Q") == q0 && ws("A") <= 30 + 1, "undo", (ws("Q"), ws("A"))
        )
        use("B", 120); AppSessionActions.switchFromNow(ses("B").last!, to: id("A"), taskListVM: v); tr.split("x.B");
        use("B", 120);
        check(
            ses("B").last!.taskIds == [id("A")] && ses("B")[ses("B").count - 2].taskIds == [id("Q")], "switch from now",
            ses("B").map(\.taskIds))
        use("D", 400); AppSessionActions.exclude("x.D", name: "D", planner: p, taskListVM: v); use("D", 400);
        check(ses("D").isEmpty, "excluded"); v.undo(); check(ses("D").count == 1, "undo exclude")
        // タイトルごとの記録
        func win(_ t: String, _ secs: Int) {
            front = .init(id: "x.W", name: "Web", title: t); tr.advance(); var left = secs;
            while left > 0 { let d = min(15, left); f.t += Double(d); f.up += Double(d); left -= d; tr.advance() }
        }
        win("Repo Tomado", 300); win("Paper", 120); for n in 0..<6 { win("page \(n)", 20) }; win("Repo Tomado", 300)
        check(
            ses("W").isEmpty && ses("Web").filter { $0.title != nil }.map(\.name).sorted() == ["Paper", "Repo Tomado"],
            "titles are separate works", ses("Web"))
        check(ses("Web").first { $0.title == "Repo Tomado" }?.seconds == 840, "title work spans the detour", ses("Web"))
        use(nil, 1000);
        check(
            ses("Web").filter { $0.title == nil }.map(\.seconds) == [120], "short pages folded into the app", ses("Web")
        )
        AppSessionActions.assign(
            ses("Web").filter { $0.title == "Repo Tomado" }, to: [id("Q")], planner: p, taskListVM: v);
        win("Repo Tomado", 90);
        check(ses("Web").last { $0.title == "Repo Tomado" }!.taskIds == [id("Q")], "same title goes by itself")
        tr.setRule([id("A")], for: "x.W\ntomado"); tr.setRule([id("Q")], for: "x.W"); win("Tomado issues", 90);
        win("Other", 90)
        check(
            ses("Web").last { $0.title == "Tomado issues" }!.taskIds == [id("A")]
                && ses("Web").last { $0.title == "Other" }!.taskIds == [id("Q")], "contains rule, then app rule")
        do {
            p.deliverCredits(force: true); let q = ws("Q"), n = ses("Web").count;
            let gone = ses("Web").filter { $0.title == "Repo Tomado" };
            AppSessionActions.delete(gone, planner: p, taskListVM: v); let mid = ws("Q"); v.undo();
            check(ses("Web").count == n && mid < q && ws("Q") == q, "delete and undo", (q, mid, ws("Q")))
        }
        do {  // いつもの作業
            RegularWork.all = []; AppTracker.rules = [:]; p.deliverCredits(force: true)
            use(nil, 1000); use("M", 300)
            let mail = RegularWork.add("メール"), total = p.plan.totalWorkedSeconds, tasks = v.taskList.tasks
            AppSessionActions.toggle(ses("M"), taskId: mail, planner: p, taskListVM: v)
            check(
                RegularWork.id(forApp: "x.M") == mail && p.plan.totalWorkedSeconds == total + 300 && v.taskList.tasks == tasks,
                "regular work counts, without a task")
            use(nil, 1000); use("M", 120)
            check(ses("M").count == 2 && ses("M").last!.taskIds == [mail], "its app goes there by itself", ses("M"))
            // タスクに入れている間はそちらへ。終わったら戻る
            let reply = v.addTask(title: "返信"); spin(); use("M", 60)
            AppSessionActions.toggle([ses("M").last!], taskId: reply, planner: p, taskListVM: v)
            check(ses("M").last!.taskIds == [reply] && RegularWork.id(forApp: "x.M") == mail, "a task replaces it, not both", ses("M").last!.taskIds)
            use(nil, 1000); use("M", 120)
            check(ses("M").last!.taskIds == [reply], "follows the task for now")
            v.completeTask(id: reply); spin(); use("M", 120)
            check(ses("M").last!.taskIds == [mail], "back to regular work when the task is done", ses("M").last!.taskIds)
            v.uncompleteTask(id: reply); spin(); use(nil, 1000); use("M", 120)
            check(ses("M").last!.taskIds == [reply], "reopened task is followed again", ses("M").last!.taskIds)
            v.completeTask(id: reply); spin()
        }
        do {  // 窓ごとに中身が違うアプリは、いつもの作業でも窓だけ
            WindowTitles.apps = ["x.W": "Web"]; win("Inbox", 300)
            let mail = RegularWork.add("メール")
            func web(_ t: String) -> AppSession { ((p.plan.sessions ?? []).filter { $0.title == t }.max { $0.span.end < $1.span.end })! }
            AppSessionActions.toggle([web("Inbox")], taskId: mail, planner: p, taskListVM: v)
            win("Article", 120); use(nil, 1000); win("Inbox", 90)
            check(RegularWork.id(forApp: "x.W") == nil && web("Article").taskIds.isEmpty && web("Inbox").taskIds == [mail], "a window does not claim the whole app")
            v.undo(); check((p.plan.sessions ?? []).first { $0.title == "Inbox" }!.taskIds.isEmpty && AppTracker.rules["x.W\nInbox"] == nil, "undo regular work", AppTracker.rules)
            AppSessionActions.assign([web("Inbox")], to: [mail], planner: p, taskListVM: v)
            WindowTitles.apps = [:]
            // 外しても、これまでの記録の名前は残る。同じ名前で足せば、同じものに戻る
            RegularWork.rename(mail, to: "メール処理"); RegularWork.remove(mail)
            let items = ReviewItem.items(in: [p.plan], tasks: v.taskList.tasks)
            check(items.contains { $0.isRegular && $0.title == "メール処理" } && RegularWork.active.isEmpty && RegularWork.id(forApp: "x.M") == nil, "removed work keeps its history", items.map(\.title))
            check(RegularWork.add("メール処理") == mail && RegularWork.all.count == 1, "same name, same work")
            _ = v.addTask(title: "後から足す"); spin()
            check(web("Inbox").taskIds == [mail], "task changes do not detach it")
            // 終わったタスクとの対応は翌日に忘れる。続いているタスクのものは残す
            let done = v.addTask(title: "済んだ"), going = v.addTask(title: "続き"); v.completeTask(id: done); spin()
            tr.setRule([done], for: "x.1"); tr.setRule([going], for: "x.2"); tr.setRule([mail], for: "x.W\nInbox")
            use(nil, 86_400)
            check(AppTracker.rules == ["x.2": [going]], "finished matches are forgotten the next day", AppTracker.rules)
            _ = p.removeSessions { $0.taskIds.contains(where: RegularWork.isId) }
            RegularWork.all = []; AppTracker.rules = [:]
        }
        for (raw, app, want) in [
            ("host.local: Tomado", "Ghostty", "Tomado"), ("⠂ Fix bug", "Ghostty", "Fix bug"),
            ("✳ Fix bug", "Ghostty", "Fix bug"), ("(3) Inbox - Brave", "Brave Browser", "Inbox"),
            ("進路 | サンプル大学", "Brave Browser", "進路 | サンプル大学"), ("Secret - Brave (Private)", "Brave Browser", nil),
            ("Ghostty", "Ghostty", nil), ("~/src: a - b", "Ghostty", "~/src: a - b"),
        ] as [(String, String, String?)] {
            check(
                WindowTitles.clean(raw, appName: app) == want, "clean \(raw)",
                WindowTitles.clean(raw, appName: app) as Any)
        }
        tr.finish(); let again = DayPlanner();
        check(again.plan.sessions == p.plan.sessions && again.plan.credited == p.plan.credited, "persisted")
        let was = ws("Q"); again.onCredit = { _, _ in fails += 1 }; again.deliverCredits(force: true);
        check(ws("Q") == was, "no re-delivery after restart")
        do {
            let w = TaskListViewModel(); w.clearAll();
            for (n, q) in [("L", Priority.low), ("M", .medium), ("H3", .high), ("H2", .high), ("H1", .high)] {
                w.addTask(title: n, priority: q)
            }
            func o() -> String { w.tasksInHierarchyOrder().map(\.title).joined(separator: " ") };
            func i(_ n: String) -> String { w.taskList.tasks.first { $0.title == n }!.id }
            check(o() == "H1 H2 H3 M L", "prio setup", o()); w.selectTask(id: i("H1"));
            check(
                w.postponeCurrentTask() && o() == "H2 H3 H1 M L" && w.currentTask?.title == "H2",
                "postpone stays in priority", (o(), w.currentTask?.title ?? ""))
            w.selectTask(id: i("H1"));
            check(
                !w.postponeCurrentTask() && o() == "H2 H3 H1 M L" && w.currentTask?.title == "M",
                "last of priority: go on, no move", (o(), w.currentTask?.title ?? ""))
            w.sort(ascending: true); let a = o(); w.selectTask(id: i("H2")); w.postponeCurrentTask();
            check(a.hasPrefix("L M") && o() == "L M H3 H1 H2" && w.hasManualOrder, "ascending kept", (a, o()))
        }
        do {
            let c = Calendar.current;
            func d(_ y: Int, _ m: Int, _ d: Int) -> Date { c.date(from: DateComponents(year: y, month: m, day: d))! }
            let b = d(2026, 12, 31)
            for (x, want) in [
                ("1/12 ALST", d(2027, 1, 12)), ("12/20 済", d(2026, 12, 20)), ("1/15(金) レポート", d(2027, 1, 15)),
                ("1月5日まで 提出", d(2027, 1, 5)), ("2028/2/3 遠い", d(2028, 2, 3)), ("prog-i-14", nil), ("13/40 x", nil),
                ("2/30 x", nil), ("1/12", nil), ("3/4カップ", nil),
            ] as [(String, Date?)] {
                check(DueDate.date(in: x, base: b) == want, "due \(x)", DueDate.date(in: x, base: b) as Any)
            }
            check(DueDate.normalize("明日 レポート", createdAt: b, now: b) == "1/1 レポート", "tomorrow");
            check(DueDate.normalize("今日の予定", createdAt: b, now: b) == "今日の予定", "not a date")
            check(
                DueDate.normalize("1/10 x", createdAt: d(2027, 1, 2), replacing: "x", now: d(2027, 12, 20))
                    == "2028/1/10 x", "year added when ambiguous");
            check(
                DueDate.normalize("1/10 y", createdAt: d(2027, 1, 2), replacing: "1/10 x", now: d(2027, 12, 20))
                    == "1/10 y", "untouched date keeps year")
            let w = TaskListViewModel(); w.clearAll();
            for n in ["none", "far", "near", "parent"] { w.addTask(title: n) };
            func i(_ n: String) -> String { w.taskList.tasks.first { $0.titleWithoutDue == n }!.id }
            let now = Date(); w.setDue(c.date(byAdding: .day, value: 9, to: now), forTaskId: i("far"));
            w.setDue(c.date(byAdding: .day, value: 2, to: now), forTaskId: i("near"));
            w.addTask(title: "明日 kid", parentId: i("parent"))
            let before = w.tasksInHierarchyOrder().map(\.titleWithoutDue); w.sortByDue();
            check(
                w.tasksInHierarchyOrder().map(\.titleWithoutDue) == ["parent", "kid", "near", "far", "none"],
                "due sort incl. subtasks", w.tasksInHierarchyOrder().map(\.titleWithoutDue))
            UserDefaults.standard.set("due", forKey: "sortState"); w.selectTask(id: i("near"));
            check(!w.postponeCurrentTask() && w.currentTask?.titleWithoutDue == "far", "postpone keeps due order");
            UserDefaults.standard.removeObject(forKey: "sortState")
            w.restoreManualOrder();
            check(w.tasksInHierarchyOrder().map(\.titleWithoutDue) == before, "manual order back");
            w.setDue(nil, forTaskId: i("far")); check(w.taskList.tasks.contains { $0.title == "far" }, "due removed")
            check(
                TaskPicker.matches(w.tasksInHierarchyOrder(), query: "KID").map(\.titleWithoutDue) == ["kid"],
                "picker search")
            let gone = w.addTask(title: "消える"); let pl = DayPlanner();
            pl.onCredit = { w.adjustWork(seconds: $1, taskId: $0) }; pl.attach(taskList: w);
            pl.upsertSessions([
                AppSession(
                    appId: "zz", appName: "ZZ",
                    span: TimeSpan(start: c.startOfDay(for: now), end: c.startOfDay(for: now) + 600), taskIds: [gone]),
                AppSession(
                    appId: "yy", appName: "YY",
                    span: TimeSpan(start: c.startOfDay(for: now), end: c.startOfDay(for: now) + 300)),
            ])
            pl.deliverCredits(force: true); spin()
            func zz() -> AppSession { pl.plan.sessions!.first { $0.appId == "zz" }! };
            func wk(_ id: String) -> Int? { w.taskList.tasks.first { $0.id == id }?.workedSeconds }
            check(wk(gone) == 600, "delivered", wk(gone) as Any)
            w.deleteTask(id: gone); spin(); pl.deliverCredits(force: true);
            var its = ReviewItem.items(in: [pl.plan], tasks: w.taskList.tasks)
            check(
                zz().taskIds.isEmpty && its.contains { $0.isUnsorted && $0.title == "ZZ" }
                    && !its.contains { $0.title.contains("消える") } && pl.plan.totalWorkedSeconds == 0,
                "deleted task: back to unsorted everywhere", its)
            w.undo(); spin(); pl.deliverCredits(force: true);
            check(zz().taskIds == [gone] && wk(gone) == 600, "undo delete relinks, no double", (zz(), wk(gone) as Any))
            w.completeTask(id: gone); spin(); w.clearCompleted(); spin();
            its = ReviewItem.items(in: [pl.plan], tasks: w.taskList.tasks);
            check(
                zz().taskIds == [gone] && its.contains { $0.title == "消える" && !$0.isUnsorted }
                    && AppSessionText.titles(zz().taskIds, tasks: w.taskList.tasks, remembered: pl.plan.titles)
                        == "消える",
                "cleared completed keeps its record", its)
            let re = DayPlanner(); re.attach(taskList: w);
            check(re.plan.sessions!.first { $0.appId == "zz" }!.taskIds == [gone], "still kept after restart")
            w.undo(); spin(); let n = w.taskList.tasks.count
            AppSessionActions.createTask(
                named: "名付け", for: pl.plan.sessions!.filter { $0.appId == "yy" }, planner: pl, taskListVM: w);
            spin(); let made = w.taskList.tasks.first { $0.title == "名付け" }!.id
            func yy() -> AppSession { pl.plan.sessions!.first { $0.appId == "yy" }! }
            check(yy().taskIds == [made] && wk(made) == 300, "made from log"); w.undo(); spin();
            check(
                w.taskList.tasks.count == n && yy().taskIds.isEmpty, "one undo removes it",
                w.taskList.tasks.map(\.title))
            w.redo(); spin(); pl.deliverCredits(force: true);
            check(
                yy().taskIds == [made] && wk(made) == 300 && w.taskList.tasks.contains { $0.title == "名付け" },
                "redo relinks", wk(made) as Any)
            w.clearAll(); spin(); its = ReviewItem.items(in: [pl.plan], tasks: []);
            check(
                yy().taskIds.isEmpty && zz().taskIds.isEmpty == !(pl.plan.finished ?? []).contains(gone)
                    && pl.plan.unsortedSeconds == its.filter(\.isUnsorted).reduce(0) { $0 + $1.seconds },
                "clear all: log and review agree", its)
        }
        t.soundEnabled = true; t.isInCall = { true }; check(!t.canPlaySound, "silent in call");
        UserDefaults.standard.set(false, forKey: MicrophoneMonitor.quietKey);
        check(t.canPlaySound, "setting off plays");
        UserDefaults.standard.removeObject(forKey: MicrophoneMonitor.quietKey); t.isInCall = { false };
        check(t.canPlaySound, "plays outside calls"); t.soundEnabled = false
        // タイマーと重なったぶん
        var d1 = DayPlan(day: DayPlan.dayKey(for: f.t)); let z = c.startOfDay(for: f.t).addingTimeInterval(36000);
        d1.sessions = [
            AppSession(appId: "a", appName: "a", span: TimeSpan(start: z, end: z + 3600), taskIds: ["T", "U"])
        ]; d1.timed = ["T": [TimeSpan(start: z + 600, end: z + 2100)]]; d1.recredit();
        check(d1.creditTotals == ["T": 2100, "U": 3600], "timer overlap not doubled", d1.creditTotals)
        // redraw isolation
        var hits = 0; let sub = t.objectWillChange.sink { hits += 1 }; t.start(); spin(); hits = 0; adv(t, f, 20);
        check(hits == 0, "no whole-screen redraw per second", hits); t.pause()
        f.t = c.date(bySettingHour: 9, minute: 5, second: 1, of: f.t)!; t.timetableEnabled = true; spin(); hits = 0;
        adv(t, f, 20); check(hits == 0, "same in timetable", hits); t.timetableEnabled = false; sub.cancel()
        p.attach(timer: t); _ = MenuTracking.shared; t.start(); let now = Date(); p.sample(now: now);
        let b2 = p.plan.totalWorkedSeconds; var ph = 0; let sub2 = p.objectWillChange.sink { ph += 1 }
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: nil);
        p.sample(now: now.addingTimeInterval(10)); p.sample(now: now.addingTimeInterval(20));
        check(ph == 0, "menu open: planner quiet", ph)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: nil);
        p.sample(now: now.addingTimeInterval(30));
        check(p.plan.totalWorkedSeconds == b2 + 30, "held work kept", p.plan.totalWorkedSeconds - b2); sub2.cancel();
        t.pause()
    }
    do {
        let w = TaskListViewModel(); w.clearAll(); let task = w.addTask(title: "plan me"); let planner = DayPlanner()
        for block in planner.plan.blocks { planner.remove(blockId: block.id) }
        let first = planner.placeNext(taskId: task), second = planner.placeNext(taskId: task)
        let now = planner.currentSlot
        check(first == now && (second == nil || second! >= now + 1), "plan without dragging", (now, first, second) as Any)
        check(Set(planner.plan.blocks.map(\.startSlot)).count == planner.plan.blocks.count, "planned blocks do not overlap")
        // 計画の操作も ⌘Z で戻り、直前のタスク操作を巻き込まない
        planner.attach(taskList: w); spin()
        for block in planner.plan.blocks { planner.remove(blockId: block.id) }
        let other = w.addTask(title: "keep me"); spin()
        planner.place(taskId: other, title: "keep me", at: 40); let placed = planner.plan.blocks
        planner.resize(blockId: placed[0].id, to: 4); planner.move(blockId: placed[0].id, to: 50)
        planner.remove(blockId: placed[0].id)
        check(planner.plan.blocks.isEmpty, "plan: removed")
        w.undo(); check(planner.plan.blocks.first?.startSlot == 50, "undo plan remove", planner.plan.blocks)
        w.undo(); check(planner.plan.blocks.first?.startSlot == 40, "undo plan move", planner.plan.blocks)
        w.undo(); check(planner.plan.blocks == placed, "undo plan resize", planner.plan.blocks)
        w.renameTask(id: other, title: "renamed"); spin(); w.undo(); spin()
        w.undo(); check(planner.plan.blocks.isEmpty, "undo plan place", planner.plan.blocks)
        check(w.taskList.tasks.contains { $0.id == other }, "undo plan keeps the task")
        w.undo(); check(!w.taskList.tasks.contains { $0.id == other }, "then undo the task")
    }
    // 作業を延ばす
    do {
        let (t, v, f) = rig(); t.start(); adv(t, f, 590); t.extend()
        check(t.remainingSeconds == 310 && t.phaseTotalSeconds == 900, "extend while working", t.remainingSeconds)
        adv(t, f, 309); check(t.currentPhase == .work, "extended work still on"); adv(t, f, 1)
        check(
            t.currentPhase == .break_ && secs(v) == 900 && t.sessionPomodoros == 1, "extended work ends once",
            (t.currentPhase, secs(v), t.sessionPomodoros))
        adv(t, f, 20); t.extend()
        check(
            t.currentPhase == .work && t.remainingSeconds == 300 && t.sessionPomodoros == 0, "extend from break",
            (t.currentPhase, t.remainingSeconds, t.sessionPomodoros))
        adv(t, f, 300)
        check(
            t.currentPhase == .break_ && secs(v) == 1200 && t.sessionPomodoros == 1, "break time not worked",
            (t.currentPhase, secs(v), t.sessionPomodoros))
        check(t.remainingSeconds == 300, "full break after extension", t.remainingSeconds)
        adv(t, f, 300); check(t.phaseTotalSeconds == 600, "next work is the usual length", t.phaseTotalSeconds)
        t.skip(); check(!t.canExtend, "skipped work cannot be extended from break"); t.pause()
    }
    do {
        let (t, _, f) = rig(); check(!t.canExtend, "not started -> cannot extend"); t.start()
        for _ in 0..<3 { adv(t, f, 900) }
        adv(t, f, 600); check(t.currentPhase == .longBreak && t.sessionPomodoros == 0, "long break")
        t.pause(); t.extend()
        check(t.isRunning && t.currentPhase == .work && t.sessionPomodoros == 3, "extend from paused long break",
            (t.isRunning, t.currentPhase, t.sessionPomodoros))
        adv(t, f, 300); check(t.currentPhase == .longBreak, "back to the long break", t.currentPhase)
        t.extend(); let before = t.snapshot(); t.resetCycle(); t.restore(before)
        check(t.remainingSeconds == 300 && t.workSegmentSeconds == 600, "undo reset keeps extension",
            (t.remainingSeconds, t.workSegmentSeconds))
        t.pause(); t.resetCycle()
    }
    // 戻ったら最初にすること
    do {
        let v = TaskListViewModel(); v.clearAll(); let id = v.addTask(title: "Write"); v.setNotes("n1\nn2", forTaskId: id)
        v.setNextStep("  fix\nfigure 2 ", forTaskId: id)
        check(v.taskList.tasks[0].nextStep == "fix figure 2", "next step is one line", v.taskList.tasks[0].nextStep ?? "nil")
        let old = try! JSONDecoder().decode(TodoTask.self, from: JSONEncoder().encode(TodoTask(title: "old")))
        check(old.nextStep == nil, "tasks without a next step still load")
        v.undo(); check(v.taskList.tasks[0].nextStep == nil, "undo next step"); v.redo()
        let pb = NSPasteboard.general; let saved = pb.string(forType: .string)
        v.exportToClipboard(); v.clearAll(); _ = v.importFromClipboard()
        pb.clearContents(); if let saved { pb.setString(saved, forType: .string) }
        let back = v.taskList.tasks.first
        check(back?.nextStep == "fix figure 2" && back?.notes == "n1\nn2", "next step survives export",
            (back?.nextStep ?? "nil", back?.notes ?? "nil"))
    }
    // 2.0 までの識別子からの引き継ぎ
    do {
        let fm = FileManager.default; let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString);
        let old = root.appendingPathComponent("old"), to = root.appendingPathComponent("new");
        let suite = "legacy-test"; let into = UserDefaults(suiteName: suite)!;
        into.removePersistentDomain(forName: suite)
        try! fm.createDirectory(at: to, withIntermediateDirectories: true)
        check(LegacyData.migrate(from: old, to: to, defaults: into) == .nothing, "legacy: nothing to copy")
        let from = old.appendingPathComponent("Application Support/com.tomado.app");
        for d in [from, old.appendingPathComponent("Preferences")] {
            try! fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        try! Data("tasks".utf8).write(to: from.appendingPathComponent("tasks.json"));
        try! Data("plans".utf8).write(to: from.appendingPathComponent("dayplans.json"))
        try! PropertyListSerialization.data(
            fromPropertyList: ["timerPreset": "deepFocus", "deepFocusWork": 40], format: .binary, options: 0
        ).write(to: old.appendingPathComponent("Preferences/com.example.Tomado.plist"))
        check(LegacyData.migrate(from: old, to: to, defaults: into) == .copied, "legacy: copied")
        check(
            (try? String(contentsOf: to.appendingPathComponent("tasks.json"), encoding: .utf8)) == "tasks"
                && fm.fileExists(atPath: to.appendingPathComponent("dayplans.json").path)
                && fm.fileExists(atPath: from.appendingPathComponent("tasks.json").path),
            "legacy: files copied, originals kept")
        check(
            into.string(forKey: "timerPreset") == "deepFocus" && into.integer(forKey: "deepFocusWork") == 40,
            "legacy: settings copied")
        try! fm.removeItem(at: to.appendingPathComponent("tasks.json"));
        try! fm.setAttributes([.posixPermissions: 0], ofItemAtPath: from.appendingPathComponent("tasks.json").path)
        check(
            LegacyData.migrate(from: old, to: to, defaults: into) == .unreadable
                && !fm.fileExists(atPath: to.appendingPathComponent("tasks.json").path),
            "legacy: unreadable is reported")
        try? fm.removeItem(at: root); into.removePersistentDomain(forName: suite)
    }
    check(
        UpdateChecker.isNewer("2.10.0", than: "2.9.1") && !UpdateChecker.isNewer("2.0.0", than: "2.0.0")
            && !UpdateChecker.isNewer("1.9.0", than: "2.0.0"), "version order")
    check(
        UpdateChecker.versionToAnnounce(latest: "2.1.0", current: "2.0.0", dismissed: nil) == "2.1.0"
            && UpdateChecker.versionToAnnounce(latest: "2.1.0", current: "2.0.0", dismissed: "2.1.0") == nil
            && UpdateChecker.versionToAnnounce(latest: "2.1.0", current: "2.1.0", dismissed: nil) == nil,
        "update announced once")
    automationTests()
    print("fails:", fails)
}
NSApplication.shared.setActivationPolicy(.prohibited)
MainActor.assumeIsolated { run() }
exit(fails == 0 ? 0 : 1)
