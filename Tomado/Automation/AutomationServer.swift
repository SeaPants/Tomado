import Foundation

/// 同じ Mac の `tomado` コマンドからの頼みごとを受ける口。
/// Unix ソケットなので外からはつながらず、自分のユーザーのプロセスからしか開けない。
/// 1 つの接続で、JSON を 1 行受け取り、1 行返して閉じる
@MainActor
final class AutomationServer {
    static let shared = AutomationServer()
    nonisolated static let enabledKey = "automationEnabled"
    nonisolated static let shareTitlesKey = "automationShareWindowTitles"

    typealias Handler = @MainActor (Data) -> Data

    private var descriptor: Int32 = -1
    private var source: DispatchSourceRead?
    private var path = ""

    /// サンドボックスの中のホーム（~/Library/Containers/…/Data）の直下。
    /// ソケットのパスは 103 文字までなので、深い場所には置けない
    nonisolated static var defaultPath: String { NSHomeDirectory() + "/tomado.sock" }

    /// 設定に合わせて開け閉めする
    func apply(handler: @escaping Handler) {
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return stop() }
        if source == nil { start(path: Self.defaultPath, handler: handler) }
    }

    @discardableResult
    func start(path: String, handler: @escaping Handler) -> Bool {
        stop()
        guard var address = Self.address(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        unlink(path)  // 前回の終わり方によっては残っている
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
            close(fd)
            return false
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        source.setEventHandler { Self.acceptConnection(on: fd, handler: handler) }
        source.setCancelHandler { close(fd) }
        source.resume()
        (self.source, self.descriptor, self.path) = (source, fd, path)
        return true
    }

    func stop() {
        guard let source else { return }
        source.cancel()
        unlink(path)
        (self.source, self.descriptor, self.path) = (nil, -1, "")
    }

    // MARK: - Connection

    nonisolated private static let maxRequestBytes = 8 * 1024 * 1024

    nonisolated private static func acceptConnection(on fd: Int32, handler: @escaping Handler) {
        let connection = accept(fd, nil, nil)
        guard connection >= 0 else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            defer { close(connection) }
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(connection, &uid, &gid) == 0, uid == getuid() else { return }
            _ = fcntl(connection, F_SETFL, 0)
            var on: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // 黙ったままの相手を待ち続けない
            var limit = timeval(tv_sec: 10, tv_usec: 0)
            setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            guard let request = readLine(from: connection) else { return }
            var response = DispatchQueue.main.sync { MainActor.assumeIsolated { handler(request) } }
            response.append(0x0A)
            write(response, to: connection)
        }
    }

    nonisolated private static func readLine(from fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= maxRequestBytes {
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let end = buffer[..<count].firstIndex(of: 0x0A) {
                data.append(contentsOf: buffer[..<end])
                return data
            }
            data.append(contentsOf: buffer[..<count])
        }
        return nil
    }

    nonisolated private static func write(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return }
                sent += count
            }
        }
    }

    nonisolated private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { target.copyMemory(from: $0) }
        }
        return address
    }
}
