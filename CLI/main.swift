import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
setvbuf(stdout, nil, _IOLBF, 0)
do {
    try Commands.run(arguments)
} catch let failure as Failure {
    let text = arguments.contains("--json") || arguments.first == "call"
        ? Output.json(["error": ["code": failure.code, "message": failure.message]], pretty: false)
        : "tomado: \(failure.message)"
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(failure.status.rawValue)
} catch {
    FileHandle.standardError.write(Data("tomado: \(error.localizedDescription)\n".utf8))
    exit(Failure.Status.failed.rawValue)
}
