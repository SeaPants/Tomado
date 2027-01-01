import Foundation

/// `--name value`・`--name=value`・`--flag` と、それ以外の並びを読む
struct Options {
    private(set) var words: [String] = []
    private var values: [String: String] = [:]
    private var flags: Set<String> = []

    init(_ arguments: [String], values valueNames: Set<String> = [], flags flagNames: Set<String> = []) throws {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            if argument == "--" {
                words += rest
                break
            }
            guard argument.hasPrefix("-"), argument != "-" else {
                words.append(argument)
                continue
            }
            let parts = argument.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let name = parts[0] == "-p" ? "--priority" : parts[0]
            if valueNames.contains(name) {
                guard let value = parts.count > 1 ? parts[1] : rest.popFirst() else {
                    throw Failure.usage("\(name) needs a value.")
                }
                guard values.updateValue(value, forKey: name) == nil else { throw Failure.usage("\(name) is given twice.") }
            } else if parts.count == 1, flagNames.contains(name) || name == "--json" {
                flags.insert(name)
            } else {
                throw Failure.usage("Unknown option: \(argument)")
            }
        }
    }

    subscript(_ name: String) -> String? { values[name] }
    func has(_ flag: String) -> Bool { flags.contains(flag) }

    /// 余分な言葉は、黙って無視せずに断る
    func expect(_ range: ClosedRange<Int>, _ usage: String) throws {
        guard range.contains(words.count) else { throw Failure.usage("Usage: tomado \(usage)") }
    }

    /// 与えられた値だけを、送る名前に置き換えて集める
    func params(_ names: KeyValuePairs<String, String>) -> JSON {
        names.reduce(into: [:]) { result, pair in result[pair.value] = values[pair.key] }
    }
}
