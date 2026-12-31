// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Fork: the line between the running app and whoever drives it from outside,
/// the command line and the Shortcuts actions. A Unix socket only this user
/// can open. Foundation only, so both sides compile it on its own.
enum ControlSocket {
    struct Reply: Codable { let ok: Bool; let text: String }

    static var path: String {
        NSHomeDirectory() + "/Library/Application Support/io.github.n0sd3.canivete/control.sock"
    }

    private static func address() -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func withAddress(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        guard var address = address() else { return -1 }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private static func readAll(_ descriptor: Int32) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 1 << 16 {
            let count = read(descriptor, &buffer, buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }

    private static func write(_ data: Data, to descriptor: Int32) {
        _ = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }

    static func send(_ arguments: [String]) -> Reply {
        let failure = Reply(ok: false, text: "Canivete is not running.")
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return failure }
        defer { close(descriptor) }
        guard withAddress({ connect(descriptor, $0, $1) }) == 0,
              let request = try? JSONEncoder().encode(arguments) else { return failure }
        write(request, to: descriptor)
        shutdown(descriptor, SHUT_WR)
        return (try? JSONDecoder().decode(Reply.self, from: readAll(descriptor))) ?? failure
    }

    /// `handle` runs on the main thread.
    static func serve(_ handle: @escaping @Sendable ([String]) -> Reply) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return }
        let mask = umask(0o177)
        let bound = withAddress { bind(descriptor, $0, $1) }
        umask(mask)
        guard bound == 0, listen(descriptor, 8) == 0 else { close(descriptor); return }
        Thread.detachNewThread {
            while true {
                let client = accept(descriptor, nil, nil)
                guard client >= 0 else { usleep(100_000); continue }
                defer { close(client) }
                var user = uid_t(), group = gid_t()
                var timeout = timeval(tv_sec: 2, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                var one: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                guard getpeereid(client, &user, &group) == 0, user == getuid(),
                      let arguments = try? JSONDecoder().decode([String].self, from: readAll(client))
                else { continue }
                let reply = DispatchQueue.main.sync { handle(arguments) }
                if let data = try? JSONEncoder().encode(reply) { write(data, to: client) }
            }
        }
    }
}
