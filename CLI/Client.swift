import AppKit
import Foundation

typealias JSON = [String: Any]

/// 画面に出して終わる失敗。status はコマンドの終了コード
struct Failure: Error {
    enum Status: Int32 { case failed = 1, usage = 2, unavailable = 3 }
    let status: Status
    let code: String
    let message: String

    static func usage(_ message: String) -> Failure { Failure(status: .usage, code: "usage", message: message) }
}

/// 起動中の Tomado に 1 つ頼んで、答えを受け取る
enum Client {
    private static let appId = "app.koike.tomado"

    /// テストのときだけ、環境変数で別の口につなぐ
    private static var path: String {
        ProcessInfo.processInfo.environment["TOMADO_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Containers/\(appId)/Data/tomado.sock"
    }

    static func call(_ method: String, _ params: JSON = [:]) throws -> JSON {
        var request = try JSONSerialization.data(withJSONObject: ["method": method, "params": params])
        request.append(0x0A)
        let reply = try send(request)
        guard let object = try? JSONSerialization.jsonObject(with: reply) as? JSON else {
            throw unavailable("Tomado closed the connection without an answer.")
        }
        if object["ok"] as? Bool == true { return object["result"] as? JSON ?? [:] }
        let error = object["error"] as? JSON
        throw Failure(
            status: .failed, code: error?["code"] as? String ?? "internal",
            message: error?["message"] as? String ?? "Tomado could not do this.")
    }

    private static func send(_ request: Data) throws -> Data {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw unavailable("Could not open a socket.") }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        // 確認ダイアログなどで Tomado が止まっていても、待ち続けない
        var limit = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw unavailable("The path to Tomado’s socket is too long: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { target.copyMemory(from: $0) }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw notListening() }

        try request.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = write(fd, buffer.baseAddress! + sent, buffer.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw unavailable("Lost the connection to Tomado.") }
                sent += count
            }
        }
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else {
                throw unavailable("Tomado did not answer in time. The change may still have been made, so check before you try again.")
            }
            if count == 0 { return reply }
            reply.append(contentsOf: buffer[..<count])
        }
    }

    private static func notListening() -> Failure {
        NSRunningApplication.runningApplications(withBundleIdentifier: appId).isEmpty
            ? unavailable("Tomado is not running. Open it with: open -a Tomado")
            : unavailable(
                "Tomado is running, but other tools are not allowed to use it. "
                    + "Turn on Settings → General → Other Tools and AI.")
    }

    private static func unavailable(_ message: String) -> Failure {
        Failure(status: .unavailable, code: "unavailable", message: message)
    }

    /// 同梱しているアプリの版
    static var version: String {
        let tool = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let info = tool?.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
        return info.flatMap { NSDictionary(contentsOf: $0)?["CFBundleShortVersionString"] as? String } ?? "dev"
    }
}
