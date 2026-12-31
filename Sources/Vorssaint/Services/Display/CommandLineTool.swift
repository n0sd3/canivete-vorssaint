// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Fork: `canivetectl`, a two line script that hands its words to the app.
enum CommandLineTool {
    static var link: String { NSHomeDirectory() + "/.local/bin/canivetectl" }
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: link) }

    /// In the user's own folder, so no administrator is needed.
    static func install() -> Bool {
        guard let binary = Bundle.main.executablePath else { return false }
        let quoted = "'" + binary.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let folder = (link as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try "#!/bin/sh\nexec \(quoted) --ctl \"$@\"\n".write(toFile: link, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: link)
            return true
        } catch {
            return false
        }
    }

    static func runAndExit(_ words: [String]) -> Never {
        let reply = ControlSocket.send(words.isEmpty ? ["help"] : words)
        let out = reply.ok ? FileHandle.standardOutput : FileHandle.standardError
        out.write(Data((reply.text + "\n").utf8))
        exit(reply.ok ? 0 : 1)
    }
}
