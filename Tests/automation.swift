import AppKit
import Foundation

/// `tomado` コマンドと MCP。中身は直接、つなぎ目は本物のコマンドを起こして確かめる
@MainActor func automationTests() {
    UserDefaults.standard.removeObject(forKey: "sortState")
    UserDefaults.standard.removeObject(forKey: AutomationServer.shareTitlesKey)
    let timer = PomodoroTimer(); timer.soundEnabled = false; timer.timetableEnabled = false; timer.resetCycle()
    let list = TaskListViewModel(); list.clearAll()
    let planner = DayPlanner(); planner.attach(taskList: list)
    for block in planner.plan.blocks { planner.remove(blockId: block.id) }
    list.closeUndoGroup()
    var edits = 0
    let commands = AutomationCommands(timer: timer, taskList: list, planner: planner) { edits += 1 }

    func send(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
        let request = try! JSONSerialization.data(withJSONObject: ["method": method, "params": params])
        return try! JSONSerialization.jsonObject(with: commands.handle(request)) as! [String: Any]
    }
    func ok(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
        let reply = send(method, params)
        if reply["ok"] as? Bool != true { check(false, "automation \(method)", reply) }
        return reply["result"] as? [String: Any] ?? [:]
    }
    func code(_ method: String, _ params: [String: Any] = [:]) -> String {
        (send(method, params)["error"] as? [String: Any])?["code"] as? String ?? "ok"
    }
    func titles(_ reply: [String: Any]) -> [String] { (reply["tasks"] as? [[String: Any]] ?? []).map { $0["title"] as! String } }
    func id(_ title: String) -> String { list.taskList.tasks.first { $0.titleWithoutDue == title }!.id }

    // 追加
    let batch: [String: Any] = ["tasks": [
        ["title": "Paper", "key": "gh#1", "due": "2031-02-03", "priority": "high", "notes": "n", "nextStep": "s",
         "children": [["title": "Draft"], ["title": "Figures"]]],
        ["title": "Mail"], ["title": "Call"],
    ]]
    var dry = batch; dry["dryRun"] = true
    check(ok("task.add", dry)["added"] as? Int == 5 && list.taskList.tasks.isEmpty && edits == 0, "automation: dry run changes nothing")
    let first = ok("task.add", batch)
    check(first["added"] as? Int == 5 && edits == 1, "automation: batch added", first)
    check(titles(ok("task.list")) == ["Paper", "Draft", "Figures", "Mail", "Call"], "automation: order kept", titles(ok("task.list")))
    let paper = ok("task.get", ["id": id("Paper")])["task"] as! [String: Any]
    check(paper["due"] as? String == "2031-02-03" && paper["priority"] as? String == "high" && paper["notes"] as? String == "n"
        && paper["nextStep"] as? String == "s" && paper["key"] as? String == "gh#1", "automation: fields", paper)
    let again = ok("task.add", batch)
    check(again["added"] as? Int == 0 && again["skipped"] as? Int == 5 && list.taskList.tasks.count == 5, "automation: import twice adds nothing", again)
    list.undo(); check(list.taskList.tasks.isEmpty, "automation: one undo for the batch", list.taskList.tasks.count); list.redo()

    // 途中の 1 件がだめなら、何も変えない
    check(code("task.add", ["tasks": [["title": "X"], ["title": " "]]]) == "invalid_argument" && list.taskList.tasks.count == 5, "automation: add is all or nothing")
    check(code("task.edit", ["edits": [["id": id("Mail"), "title": "Y"], ["id": "nope", "title": "Z"]]]) == "not_found"
        && list.taskList.tasks.contains { $0.title == "Mail" }, "automation: edit is all or nothing")
    for (name, params) in [
        ("unknown argument", ["tasks": [["title": "X", "prio": "high"]]]), ("bad priority", ["tasks": [["title": "X", "priority": "max"]]]),
        ("bad date", ["tasks": [["title": "X", "due": "2031-02-30"]]]), ("wrong type", ["tasks": [["title": 3]]]),
        ("empty list", ["tasks": [[String: Any]]()]), ("same key twice", ["tasks": [["title": "X", "key": "k"], ["title": "Y", "key": "k"]]]),
    ] as [(String, [String: Any])] { check(code("task.add", params) == "invalid_argument", "automation: refuses \(name)", code("task.add", params)) }
    check(code("task.delete", ["id": id("Mail")]) == "unknown_method", "automation: cannot delete")

    // 編集
    _ = ok("task.edit", ["edits": [["id": id("Paper"), "title": "Paper v2", "appendNotes": "more"]]])
    let edited = ok("task.get", ["id": id("Paper v2")])["task"] as! [String: Any]
    check(edited["due"] as? String == "2031-02-03" && edited["notes"] as? String == "n\nmore", "automation: rename keeps the due date", edited)
    _ = ok("task.edit", ["edits": [["id": String(id("Paper v2").prefix(8)), "due": "", "nextStep": NSNull()]]])
    let cleared = ok("task.get", ["id": id("Paper v2")])["task"] as! [String: Any]
    check(cleared["due"] == nil && cleared["nextStep"] == nil && cleared["title"] as? String == "Paper v2", "automation: clear fields by short ID", cleared)

    // 完了。別のタスクで作業中なら、選択は動かさない
    _ = ok("timer.start", ["id": id("Mail")])
    check(timer.isRunning && timer.currentTask?.title == "Mail", "automation: start a task")
    check(code("task.complete", ["ids": [id("Paper v2")]]) == "conflict", "automation: open subtasks are not closed silently")
    _ = ok("task.complete", ["ids": [id("Draft"), id("Figures")]])
    check(list.currentTask?.title == "Mail", "automation: completing others keeps the current task", list.currentTask?.title ?? "nil")
    _ = ok("task.complete", ["ids": [id("Paper v2")]])
    check(ok("task.add", batch)["added"] as? Int == 0, "automation: a key is not added again after it is done")
    _ = ok("task.reopen", ["ids": [id("Paper v2")]])
    check(list.taskList.tasks.first { $0.title == "Paper v2" }?.isCompleted == false, "automation: reopen")
    _ = ok("task.complete", ["ids": [id("Mail")]])
    check(list.currentTask != nil && timer.currentTask?.id == list.currentTask?.id, "automation: timer follows the next task")
    _ = ok("timer.pause"); check(!timer.isRunning, "automation: pause")
    let left = timer.remainingSeconds; _ = ok("timer.extend")
    check(timer.remainingSeconds == left + 300, "automation: extend"); timer.resetCycle()
    check(code("timer.extend") == "conflict", "automation: nothing to extend")

    // 計画。重ねない、途中で失敗したら全部戻す
    let call = id("Call")
    check(code("plan.add", ["items": [["id": call, "start": "23:00"], ["id": call, "start": "23:15"]]]) == "conflict"
        && planner.plan.blocks.isEmpty, "automation: plan is all or nothing", planner.plan.blocks)
    let planned = ok("plan.add", ["items": [["id": call, "start": "22:00", "minutes": 40], ["id": call, "start": "23:00"]]])["blocks"] as! [[String: Any]]
    check(planned.map { $0["minutes"] as! Int } == [45, 30] && planned[0]["end"] as? String == "22:45", "automation: planned", planned)
    check(code("plan.add", ["items": [["id": call, "start": "22:10"]]]) == "invalid_argument", "automation: quarter hours only")
    check(code("plan.move", ["blockId": planned[0]["id"]!, "start": "22:45"]) == "conflict", "automation: move does not overlap")
    _ = ok("plan.move", ["blockId": planned[0]["id"]!, "start": "21:00", "minutes": 60])
    let plan = ok("plan.get")["blocks"] as! [[String: Any]]
    check(plan.map { $0["start"] as! String } == ["21:00", "23:00"], "automation: moved", plan)
    list.undo(); list.undo(); check(planner.plan.blocks.isEmpty, "automation: one undo per plan change", planner.plan.blocks)

    // 集計。窓のタイトルは、許したときだけ
    let now = Date()
    let start = max(Calendar.current.startOfDay(for: now), now.addingTimeInterval(-600))
    let unsorted = planner.plan.unsortedSeconds  // ほかのテストの分
    planner.upsertSessions([AppSession(appId: "b", appName: "Browser", title: "Secret page", span: TimeSpan(start: start, end: start.addingTimeInterval(300)))])
    func reportText() -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: ok("report")), as: UTF8.self)
    }
    check(ok("report")["unsortedSeconds"] as? Int == unsorted + 300 && !reportText().contains("Secret") && !reportText().contains("Browser"), "automation: titles are private", reportText())
    UserDefaults.standard.set(true, forKey: AutomationServer.shareTitlesKey)
    check(reportText().contains("Secret page"), "automation: titles when allowed")
    UserDefaults.standard.removeObject(forKey: AutomationServer.shareTitlesKey)
    let work = RegularWork.add("Email")
    planner.upsertSessions([AppSession(appId: "m", appName: "Mail", span: TimeSpan(start: start, end: start.addingTimeInterval(120)), taskIds: [work])])
    let regular = ok("report")["regularWork"] as? [[String: Any]] ?? []
    check(regular.contains { $0["name"] as? String == "Email" && $0["seconds"] as? Int == 120 } && !reportText().contains("regular:"), "automation: regular work in the report", regular)
    RegularWork.all = []
    check(code("report", ["from": "2031-01-02", "to": "2031-01-01"]) == "invalid_argument", "automation: backwards range")
    check(String(decoding: commands.handle(Data("junk".utf8)), as: UTF8.self).contains("invalid_request"), "automation: junk request")

    commandLineTests(commands, list)
}

@MainActor private func commandLineTests(_ commands: AutomationCommands, _ list: TaskListViewModel) {
    guard let tool = ProcessInfo.processInfo.environment["TOMADO_CLI"] else { return }
    let path = "/tmp/tomado-test-\(getpid()).sock"
    func run(_ arguments: [String], input: String = "") -> (status: Int32, out: String, error: String) {
        let process = Process(); process.executableURL = URL(fileURLWithPath: tool); process.arguments = arguments
        process.environment = ["TOMADO_SOCKET": path, "HOME": NSTemporaryDirectory()]
        // 長い出力でパイプが詰まらないよう、ファイルで受ける
        let stdin = Pipe(), base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = ["out", "err"].map { base.appendingPathExtension($0) }
        defer { for file in files { try? FileManager.default.removeItem(at: file) } }
        for file in files { FileManager.default.createFile(atPath: file.path, contents: nil) }
        process.standardInput = stdin
        process.standardOutput = try! FileHandle(forWritingTo: files[0]); process.standardError = try! FileHandle(forWritingTo: files[1])
        try! process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8)); try! stdin.fileHandleForWriting.close()
        // コマンドはこのプロセスの返事を待つので、止めずに回しながら待つ
        let limit = Date().addingTimeInterval(20)
        while process.isRunning, Date() < limit { spin(0.01) }
        if process.isRunning { process.terminate(); process.waitUntilExit() }
        func read(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
        return (process.terminationStatus, read(files[0]), read(files[1]))
    }
    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:] }

    check(run(["status"]).status == 3, "cli: exit 3 when it cannot connect")
    check(AutomationServer.shared.start(path: path) { commands.handle($0) }, "cli: server starts")
    defer { AutomationServer.shared.stop() }
    let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? Int
    check(mode == 0o600, "cli: only this user can connect", mode ?? -1)

    let add = run(["add", "From", "the shell", "--due", "2031-05-06", "--priority=high", "--json"])
    check(add.status == 0 && object(add.out)["added"] as? Int == 1 && list.taskList.tasks.contains { $0.titleWithoutDue == "From the shell" && $0.priority == .high }, "cli: add", add)
    check(run(["list"]).out.contains("From the shell  due 2031-05-06"), "cli: list", run(["list"]).out)
    let many = (0..<300).map { ["title": "Bulk \($0) " + String(repeating: "あ", count: 200)] }
    let json = String(decoding: try! JSONSerialization.data(withJSONObject: many), as: UTF8.self)
    let started = Date(); let bulk = run(["import", "-", "--json"], input: json)
    check(object(bulk.out)["added"] as? Int == 300, "cli: import 300 tasks", bulk.error)
    print("     300 tasks in \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    check(object(run(["import", "-", "--json"], input: json).out)["skipped"] as? Int == 300, "cli: import again skips all")
    list.undo(); check(!list.taskList.tasks.contains { $0.title.hasPrefix("Bulk") }, "cli: one undo for 300 tasks")
    let refused = run(["done", "zzzzzz", "--json"])
    check(refused.status == 1 && (object(refused.error)["error"] as? [String: Any])?["code"] as? String == "not_found" && refused.out.isEmpty, "cli: exit 1 with a code", refused)
    check(run(["add", "X", "--dew", "1/2"]).status == 2 && run(["nope"]).status == 2, "cli: exit 2 for wrong usage")

    // MCP
    func mcp(_ messages: [[String: Any]]) -> [[String: Any]] {
        let input = messages.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        return run(["mcp"], input: input).out.split(separator: "\n").map { object(String($0)) }
    }
    func message(_ id: Int, _ method: String, _ params: [String: Any] = [:]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "method": method, "params": params] }
    let old = mcp([
        message(1, "initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](), "clientInfo": ["name": "t", "version": "1"]]),
        ["jsonrpc": "2.0", "method": "notifications/initialized"], message(2, "tools/list"),
        message(3, "tools/call", ["name": "add_tasks", "arguments": ["tasks": [["title": "From MCP"]]]]),
        message(4, "tools/call", ["name": "complete_tasks", "arguments": ["ids": ["zzzzzz"]]]), message(5, "nope"),
    ])
    let results = old.map { $0["result"] as? [String: Any] ?? [:] }
    check(old.count == 5 && results[0]["protocolVersion"] as? String == "2025-06-18", "mcp: initialize, no reply to notifications", old.count)
    let tools = results.count > 1 ? results[1]["tools"] as? [[String: Any]] ?? [] : []
    check(tools.count == 14 && tools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object" }, "mcp: tools", tools.count)
    check(list.taskList.tasks.contains { $0.title == "From MCP" } && results[2]["isError"] as? Bool == false, "mcp: add", results[2])
    check(results[3]["isError"] as? Bool == true, "mcp: failures are tool results", results[3])
    check((old[4]["error"] as? [String: Any])?["code"] as? Int == -32601, "mcp: unknown method")
    func meta(_ version: String) -> [String: Any] {
        ["_meta": ["io.modelcontextprotocol/protocolVersion": version, "io.modelcontextprotocol/clientCapabilities": [String: Any]()]]
    }
    let new = mcp([
        message(1, "server/discover", meta("2026-07-28")), message(2, "tools/list", meta("2026-07-28")),
        message(3, "tools/call", meta("2026-07-28").merging(["name": "get_status"]) { $1 }), message(4, "tools/list", meta("1900-01-01")),
    ])
    let modern = new.map { $0["result"] as? [String: Any] ?? [:] }
    check(modern[0]["supportedVersions"] as? [String] == ["2026-07-28"] && modern[1]["cacheScope"] != nil
        && modern[0...2].allSatisfy { $0["resultType"] as? String == "complete" }, "mcp: 2026-07-28", new)
    check((new[3]["error"] as? [String: Any])?["code"] as? Int == -32022, "mcp: unsupported version")
    // 道具の一覧にある呼び先が、全部アプリ側にある
    for tool in tools {
        let name = tool["name"] as! String
        let reply = mcp([message(1, "tools/call", ["name": name, "arguments": ["zzz": 1]])])
        let text = ((reply.first?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        check(text == "Unknown argument: zzz.", "mcp: \(name) reaches Tomado", text)
    }
}
