import Foundation

enum Commands {
    static let help = """
        Use Tomado from the command line. Tomado must be open, with
        Settings → General → Other Tools and AI turned on.

        Usage: tomado <command> [options]

        See
          status                       Timer, current task, and time worked today
          list [--done | --all]        Tasks (open ones by default)
               [--parent ID] [--due DATE] [--search TEXT]
          show ID                      One task with its notes
          plan [DATE]                  The day plan
          report [--days N]            Time worked per task (today by default)
                 [--from DATE] [--to DATE]

        Change
          add TITLE [--priority low|medium|high] [--due DATE] [--note TEXT]
              [--next TEXT] [--parent ID] [--key KEY]
          edit ID [--title TEXT] [--priority P] [--due DATE|none] [--note TEXT]
               [--append-note TEXT] [--next TEXT]
          note ID TEXT                 Add a line to the notes
          move ID... --before ID | --after ID | --parent ID|none [--first]
                                       Reorder, or change the parent
          duplicate ID...              Copy with subtasks
          next ID TEXT                 Write down what to do first next time
          done ID... [--with-subtasks]
          reopen ID...
          import FILE|- [--parent ID] [--dry-run] [--allow-duplicates]
          plan add ID [--at HH:MM] [--for MINUTES]
          plan move BLOCK [--at HH:MM] [--for MINUTES]
          plan remove BLOCK...         The task stays

        Timer
          select ID                    Make a task the current one
          start [ID]                   Start or resume
          pause
          skip                         Go to the next break or work session
          extend                       Work 5 more minutes

        Connect
          mcp                          Run as an MCP server (stdio)
          skill [--install]            Print or install the Claude Code skill
          call METHOD [JSON|-]         Send a raw request

        Add --json to any command for machine-readable output. IDs can be shortened
        to their first characters. Dates: 2027-01-15, 1/15, today, tomorrow.
        "import" reads a JSON list of tasks: [{"title": "...", "due": "2027-01-15",
        "priority": "high", "notes": "...", "key": "...", "children": [...]}].
        Tasks that already exist are skipped, so it is safe to run again.
        Nothing here deletes tasks. ⌘Z in Tomado undoes a whole command.

        Exit codes: 0 done, 1 Tomado refused, 2 wrong usage, 3 could not reach Tomado.
        """

    static func run(_ arguments: [String]) throws {
        let rest = Array(arguments.dropFirst())
        switch arguments.first {
        case nil, "help", "--help", "-h": print(help)
        case "version", "--version": print(Client.version)
        case "mcp": MCPServer.run()
        case "skill": try skill(rest)
        case "status": try simple("status", rest, "status", Output.status)
        case "pause": try simple("timer.pause", rest, "pause", Output.status)
        case "skip": try simple("timer.skip", rest, "skip", Output.status)
        case "extend": try simple("timer.extend", rest, "extend", Output.status)
        case "list": try list(rest)
        case "show": try show(rest)
        case "add": try add(rest)
        case "edit": try edit(rest)
        case "note": try note(rest)
        case "move": try move(rest)
        case "duplicate": try duplicate(rest)
        case "next": try next(rest)
        case "done": try done(rest)
        case "reopen": try reopen(rest)
        case "import": try importTasks(rest)
        case "select": try select(rest)
        case "start": try start(rest)
        case "plan": try plan(rest)
        case "report": try report(rest)
        case "call": try call(rest)
        case let name?: throw Failure.usage("Unknown command: \(name). See: tomado help")
        }
    }

    /// 頼んで、結果を JSON か読みやすい形で出す
    private static func send(_ method: String, _ params: JSON, _ options: Options, _ describe: (JSON) -> String) throws {
        let result = try Client.call(method, params)
        print(options.has("--json") ? Output.json(result) : describe(result))
    }

    private static func simple(_ method: String, _ arguments: [String], _ usage: String, _ describe: (JSON) -> String) throws {
        let options = try Options(arguments)
        try options.expect(0...0, usage)
        try send(method, [:], options, describe)
    }

    // MARK: - Tasks

    private static func list(_ arguments: [String]) throws {
        let options = try Options(arguments, values: ["--parent", "--due", "--search"], flags: ["--done", "--all"])
        try options.expect(0...0, "list [--done | --all] [--parent ID] [--due DATE] [--search TEXT]")
        var params = options.params(["--parent": "parent", "--due": "dueBefore", "--search": "search"])
        params["status"] = options.has("--all") ? "all" : options.has("--done") ? "done" : "open"
        try send("task.list", params, options, Output.tasks)
    }

    private static func show(_ arguments: [String]) throws {
        let options = try Options(arguments)
        try options.expect(1...1, "show ID")
        try send("task.get", ["id": options.words[0]], options) { Output.detail($0["task"] as? JSON ?? [:]) }
    }

    private static func add(_ arguments: [String]) throws {
        let options = try Options(arguments, values: ["--priority", "--due", "--note", "--next", "--parent", "--key"])
        guard !options.words.isEmpty else { throw Failure.usage("Usage: tomado add TITLE [options]") }
        var task = options.params([
            "--priority": "priority", "--due": "due", "--note": "notes", "--next": "nextStep", "--key": "key",
        ])
        task["title"] = options.words.joined(separator: " ")
        var params = options.params(["--parent": "parent"])
        params["tasks"] = [task]
        params["skipExisting"] = false
        try send("task.add", params, options, Output.added)
    }

    private static func importTasks(_ arguments: [String]) throws {
        let options = try Options(arguments, values: ["--parent"], flags: ["--dry-run", "--allow-duplicates"])
        try options.expect(1...1, "import FILE|- [--parent ID] [--dry-run] [--allow-duplicates]")
        let value = try readJSON(options.words[0])
        guard let tasks = value as? [JSON] ?? (value as? JSON)?["tasks"] as? [JSON] else {
            throw Failure.usage("The file must hold a JSON list of tasks.")
        }
        guard !tasks.isEmpty else {
            return print(options.has("--json") ? #"{"added":0,"skipped":0,"tasks":[]}"# : "Nothing to add.")
        }
        var params = options.params(["--parent": "parent"])
        params["tasks"] = tasks
        params["dryRun"] = options.has("--dry-run")
        params["skipExisting"] = !options.has("--allow-duplicates")
        try send("task.add", params, options, Output.added)
    }

    private static func edit(_ arguments: [String]) throws {
        let options = try Options(
            arguments, values: ["--title", "--priority", "--due", "--note", "--append-note", "--next"])
        try options.expect(1...1, "edit ID [options]")
        var change = options.params([
            "--title": "title", "--priority": "priority", "--due": "due", "--note": "notes",
            "--append-note": "appendNotes", "--next": "nextStep",
        ])
        if options["--due"] == "none" { change["due"] = "" }
        guard !change.isEmpty else { throw Failure.usage("Say what to change, such as --title or --due.") }
        change["id"] = options.words[0]
        try send("task.edit", ["edits": [change]], options, Output.tasks)
    }

    private static func note(_ arguments: [String]) throws {
        let options = try Options(arguments)
        guard options.words.count >= 2 else { throw Failure.usage("Usage: tomado note ID TEXT") }
        let change = ["id": options.words[0], "appendNotes": options.words.dropFirst().joined(separator: " ")]
        try send("task.edit", ["edits": [change]], options) { Output.detail(($0["tasks"] as? [JSON])?.first ?? [:]) }
    }

    private static func move(_ arguments: [String]) throws {
        let options = try Options(arguments, values: ["--before", "--after", "--parent"], flags: ["--first"])
        var change = options.params(["--before": "before", "--after": "after", "--parent": "parent"])
        guard !options.words.isEmpty, change.count == 1, !options.has("--first") || change["parent"] != nil else {
            throw Failure.usage("Usage: tomado move ID... --before ID | --after ID | --parent ID|none [--first]")
        }
        if options["--parent"] == "none" { change["parent"] = "" }
        if options.has("--first") { change["position"] = "first" }
        change["ids"] = options.words
        try send("task.move", ["moves": [change]], options, Output.tasks)
    }

    private static func duplicate(_ arguments: [String]) throws {
        let options = try Options(arguments)
        guard !options.words.isEmpty else { throw Failure.usage("Usage: tomado duplicate ID...") }
        try send("task.duplicate", ["ids": options.words], options, Output.tasks)
    }

    private static func next(_ arguments: [String]) throws {
        let options = try Options(arguments)
        guard options.words.count >= 2 else { throw Failure.usage("Usage: tomado next ID TEXT") }
        let change = ["id": options.words[0], "nextStep": options.words.dropFirst().joined(separator: " ")]
        try send("task.edit", ["edits": [change]], options, Output.tasks)
    }

    private static func done(_ arguments: [String]) throws {
        let options = try Options(arguments, flags: ["--with-subtasks"])
        guard !options.words.isEmpty else { throw Failure.usage("Usage: tomado done ID... [--with-subtasks]") }
        try send(
            "task.complete", ["ids": options.words, "includeSubtasks": options.has("--with-subtasks")], options, Output.tasks)
    }

    private static func reopen(_ arguments: [String]) throws {
        let options = try Options(arguments)
        guard !options.words.isEmpty else { throw Failure.usage("Usage: tomado reopen ID...") }
        try send("task.reopen", ["ids": options.words], options, Output.tasks)
    }

    // MARK: - Timer

    private static func select(_ arguments: [String]) throws {
        let options = try Options(arguments)
        try options.expect(1...1, "select ID")
        try send("task.select", ["id": options.words[0]], options, Output.status)
    }

    private static func start(_ arguments: [String]) throws {
        let options = try Options(arguments)
        try options.expect(0...1, "start [ID]")
        try send("timer.start", options.words.first.map { ["id": $0] } ?? [:], options, Output.status)
    }

    // MARK: - Plan and report

    private static func plan(_ arguments: [String]) throws {
        switch arguments.first {
        case "add":
            let options = try Options(Array(arguments.dropFirst()), values: ["--at", "--for"])
            try options.expect(1...1, "plan add ID [--at HH:MM] [--for MINUTES]")
            var item = try times(options)
            item["id"] = options.words[0]
            try send("plan.add", ["items": [item]], options) { Output.blocks($0["blocks"] as? [JSON] ?? []) }
        case "move":
            let options = try Options(Array(arguments.dropFirst()), values: ["--at", "--for"])
            try options.expect(1...1, "plan move BLOCK [--at HH:MM] [--for MINUTES]")
            var params = try times(options)
            guard !params.isEmpty else { throw Failure.usage("Say where to move it with --at, or how long with --for.") }
            params["blockId"] = options.words[0]
            try send("plan.move", params, options) { Output.blocks([$0["block"] as? JSON ?? [:]]) }
        case "remove":
            let options = try Options(Array(arguments.dropFirst()))
            guard !options.words.isEmpty else { throw Failure.usage("Usage: tomado plan remove BLOCK...") }
            try send("plan.remove", ["blockIds": options.words], options) {
                "Removed from the plan:\n" + Output.blocks($0["blocks"] as? [JSON] ?? [])
            }
        default:
            let options = try Options(arguments)
            try options.expect(0...1, "plan [DATE]")
            try send("plan.get", options.words.first.map { ["day": $0] } ?? [:], options, Output.plan)
        }
    }

    private static func times(_ options: Options) throws -> JSON {
        var result = options.params(["--at": "start"])
        if let text = options["--for"] {
            guard let minutes = Int(text) else { throw Failure.usage("--for needs a number of minutes.") }
            result["minutes"] = minutes
        }
        return result
    }

    private static func report(_ arguments: [String]) throws {
        let options = try Options(arguments, values: ["--days", "--from", "--to"])
        try options.expect(0...0, "report [--days N | --from DATE --to DATE]")
        var params = options.params(["--from": "from", "--to": "to"])
        if let text = options["--days"] {
            guard let days = Int(text), days > 0, options["--from"] == nil, options["--to"] == nil,
                  let from = Calendar.current.date(byAdding: .day, value: 1 - days, to: Date()) else {
                throw Failure.usage("--days needs a number above 0, without --from or --to.")
            }
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: from)
            params["from"] = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        try send("report", params, options, Output.report)
    }

    // MARK: - Connecting

    private static func call(_ arguments: [String]) throws {
        let options = try Options(arguments)
        try options.expect(1...2, "call METHOD [JSON|-]")
        var params: JSON = [:]
        if options.words.count == 2 {
            let text = options.words[1]
            let value: Any? = text == "-" ? try readJSON("-") : try? JSONSerialization.jsonObject(with: Data(text.utf8))
            guard let object = value as? JSON else { throw Failure.usage("The parameters must be a JSON object.") }
            params = object
        }
        print(Output.json(try Client.call(options.words[0], params)))
    }

    private static func skill(_ arguments: [String]) throws {
        let options = try Options(arguments, flags: ["--install"])
        try options.expect(0...0, "skill [--install]")
        guard options.has("--install") else { return print(Skill.text, terminator: "") }
        print("Installed \(try Skill.install())")
    }

    private static func readJSON(_ path: String) throws -> Any {
        let data: Data
        if path == "-" {
            data = FileHandle.standardInput.readDataToEndOfFile()
        } else {
            do { data = try Data(contentsOf: URL(fileURLWithPath: path)) } catch {
                throw Failure.usage("Could not read \(path): \(error.localizedDescription)")
            }
        }
        do { return try JSONSerialization.jsonObject(with: data) } catch {
            throw Failure.usage("\(path == "-" ? "The input" : path) is not valid JSON.")
        }
    }
}
