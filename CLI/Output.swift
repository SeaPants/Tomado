import Foundation

/// 人が読むための表示
enum Output {
    static func json(_ value: JSON, pretty: Bool = true) -> String {
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { options.insert(.prettyPrinted) }
        return (try? JSONSerialization.data(withJSONObject: value, options: options)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func status(_ result: JSON) -> String {
        let timer = result["timer"] as? JSON ?? [:]
        let seconds = timer["remainingSeconds"] as? Int ?? 0
        let phase = ["work": "Work", "break": "Break", "longBreak": "Long break"][timer["phase"] as? String ?? ""] ?? ""
        let state = timer["isRunning"] as? Bool == true ? "running"
            : timer["isWaitingForReturn"] as? Bool == true ? "waiting for you to return"
            : timer["isStarted"] as? Bool == true ? "paused" : "not started"
        var lines = ["\(phase), \(state), \(String(format: "%d:%02d", seconds / 60, seconds % 60)) left"]
        if let task = result["currentTask"] as? JSON {
            lines.append("Current: \(line(task))")
            if let next = task["nextStep"] as? String { lines.append("First next time: \(clean(next))") }
        }
        lines.append("Open tasks: \(result["openTasks"] as? Int ?? 0). Worked today: \(duration(result["workedTodaySeconds"]))")
        return lines.joined(separator: "\n")
    }

    static func tasks(_ result: JSON) -> String {
        let tasks = result["tasks"] as? [JSON] ?? []
        return tasks.isEmpty ? "No tasks." : tasks.map(line).joined(separator: "\n")
    }

    static func detail(_ task: JSON) -> String {
        var lines = [line(task), "ID: \(task["id"] as? String ?? "")"]
        if let next = task["nextStep"] as? String { lines.append("First next time: \(clean(next))") }
        if let key = task["key"] as? String { lines.append("Key: \(clean(key))") }
        if let notes = task["notes"] as? String { lines.append("\n" + clean(notes)) }
        return lines.joined(separator: "\n")
    }

    static func added(_ result: JSON) -> String {
        func lines(_ items: [JSON], _ level: Int) -> [String] {
            items.flatMap { item in
                [[short(item["id"]), item["status"] as? String ?? "", String(repeating: "  ", count: level) + clean(item["title"] as? String ?? "")]
                    .joined(separator: "  ")] + lines(item["children"] as? [JSON] ?? [], level + 1)
            }
        }
        let prefix = result["dryRun"] as? Bool == true ? "Nothing changed (dry run). Would add" : "Added"
        let summary = "\(prefix) \(result["added"] as? Int ?? 0), skipped \(result["skipped"] as? Int ?? 0) that already exist."
        return (lines(result["tasks"] as? [JSON] ?? [], 0) + [summary]).joined(separator: "\n")
    }

    static func plan(_ result: JSON) -> String {
        let blocks = result["blocks"] as? [JSON] ?? []
        var text = blocks.isEmpty ? "Nothing planned for \(result["day"] as? String ?? "")." : self.blocks(blocks)
        let busy = (result["busy"] as? [JSON] ?? []).map { "\($0["start"] as? String ?? "")–\($0["end"] as? String ?? "")" }
        if !busy.isEmpty { text += "\nBusy (calendar): " + busy.joined(separator: ", ") }
        return text
    }

    static func blocks(_ blocks: [JSON]) -> String {
        blocks.map { block in
            [short(block["id"]), "\(block["start"] as? String ?? "")–\(block["end"] as? String ?? "")",
             clean(block["title"] as? String ?? "") + (block["isDone"] as? Bool == true ? "  (done)" : "")].joined(separator: "  ")
        }.joined(separator: "\n")
    }

    static func report(_ result: JSON) -> String {
        let from = result["from"] as? String ?? "", to = result["to"] as? String ?? ""
        var lines = ["\(from == to ? from : "\(from) – \(to)"): \(duration(result["workedSeconds"]))"]
        for task in result["tasks"] as? [JSON] ?? [] {
            lines.append("  \(duration(task["seconds"]))  \(clean(task["title"] as? String ?? ""))")
        }
        for work in result["regularWork"] as? [JSON] ?? [] {
            lines.append("  \(duration(work["seconds"]))  \(clean(work["name"] as? String ?? ""))  (regular work)")
        }
        if let seconds = result["unsortedSeconds"] as? Int, seconds > 0 { lines.append("  \(duration(seconds))  (unsorted)") }
        return lines.joined(separator: "\n")
    }

    private static func line(_ task: JSON) -> String {
        let mark = ["low": "!  ", "medium": "!! ", "high": "!!!"][task["priority"] as? String ?? ""] ?? "   "
        var parts = [
            short(task["id"]), mark,
            String(repeating: "  ", count: max(0, task["level"] as? Int ?? 0)) + clean(task["title"] as? String ?? ""),
        ]
        if let due = task["due"] as? String { parts.append("due \(due)") }
        if let seconds = task["workedSeconds"] as? Int, seconds >= 60 { parts.append(duration(seconds)) }
        if task["isDone"] as? Bool == true { parts.append("(done)") }
        if task["isCurrent"] as? Bool == true { parts.append("← current") }
        return parts.joined(separator: "  ")
    }

    private static func short(_ id: Any?) -> String { String((id as? String ?? "").prefix(8)).padding(toLength: 8, withPad: " ", startingAt: 0) }

    private static func duration(_ value: Any?) -> String {
        let minutes = (value as? Int ?? 0) / 60
        return minutes >= 60 ? String(format: "%d:%02d", minutes / 60, minutes % 60) : "\(minutes)m"
    }

    /// 題名に混ざった制御文字で、端末の表示を崩されないようにする
    private static func clean(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control }.map(Character.init))
    }
}
