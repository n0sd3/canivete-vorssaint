// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Fork: the line between the running app and whoever drives it from outside,
/// the command line and the Shortcuts actions. A Unix socket only this user
/// can open. Foundation only, so both sides compile it on its own.
enum ControlSocket {
    struct Reply: Codable { let ok: Bool; let text: String }

    static var path: String {
        // The Developer build has its own, or it would take over this one.
        NSHomeDirectory() + "/Library/Application Support/"
            + (Bundle.main.bundleIdentifier ?? "io.github.n0sd3.canivete") + "/control.sock"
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
        while data.count <= 1 << 16 {
            let count = read(descriptor, &buffer, buffer.count)
            if count == 0 { return data }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return Data() }
            data.append(contentsOf: buffer.prefix(count))
        }
        return Data()
    }

    private static func write(_ data: Data, to descriptor: Int32) {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return }
                sent += count
            }
        }
    }

    /// A peer that left must not end this process with SIGPIPE, and one that
    /// stopped answering must not hold it forever.
    private static func protect(_ descriptor: Int32, seconds: Int) {
        var one: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(descriptor, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout<timeval>.size))
        }
    }

    /// `patience` is how many seconds to wait for an app still starting.
    static func send(_ arguments: [String], patience: Int = 0) -> Reply {
        let failure = Reply(ok: false, text: "Canivete is not running.")
        guard let request = try? JSONEncoder().encode(arguments) else { return failure }
        var descriptor: Int32 = -1
        for attempt in 0...(patience * 4) {
            if attempt > 0 { usleep(250_000) }
            descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return failure }
            if withAddress({ connect(descriptor, $0, $1) }) == 0 { break }
            close(descriptor)
            descriptor = -1
        }
        guard descriptor >= 0 else { return failure }
        defer { close(descriptor) }
        var user = uid_t(), group = gid_t()
        guard getpeereid(descriptor, &user, &group) == 0, user == getuid() else { return failure }
        protect(descriptor, seconds: 20)
        write(request, to: descriptor)
        shutdown(descriptor, SHUT_WR)
        return (try? JSONDecoder().decode(Reply.self, from: readAll(descriptor)))
            ?? Reply(ok: false, text: "Canivete did not answer.")
    }

    /// `handle` runs on the main thread.
    static func serve(_ handle: @escaping @Sendable ([String]) -> Reply) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        var info = stat()
        let directory = (path as NSString).deletingLastPathComponent
        guard lstat(directory, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o022 == 0 else { return }
        if lstat(path, &info) == 0 {
            guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK,
                  unlink(path) == 0 else { return }
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return }
        // Nobody can connect before `listen`, so the mode is set in time.
        guard withAddress({ bind(descriptor, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              listen(descriptor, 8) == 0 else { close(descriptor); return }
        Thread.detachNewThread {
            while true {
                let client = accept(descriptor, nil, nil)
                guard client >= 0 else { usleep(100_000); continue }
                defer { close(client) }
                var user = uid_t(), group = gid_t()
                protect(client, seconds: 2)
                guard getpeereid(client, &user, &group) == 0, user == getuid(),
                      let arguments = try? JSONDecoder().decode([String].self, from: readAll(client))
                else { continue }
                let reply = DispatchQueue.main.sync { handle(arguments) }
                if let data = try? JSONEncoder().encode(reply) { write(data, to: client) }
            }
        }
    }
}
