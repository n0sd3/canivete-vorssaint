// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// Fork: the decisions behind the monitor extras, kept free of the system.
enum ForkMonitorRules {
    /// Where the pointer should jump when it pushes a left or right edge that
    /// has a neighbour, but none at its own height. The height carries over
    /// in proportion.
    static func crossing(point: CGPoint, deltaX: CGFloat, screens: [CGRect]) -> CGPoint? {
        guard deltaX != 0,
              let here = screens.first(where: { $0.insetBy(dx: -1, dy: -1).contains(point) }) else { return nil }
        let right = deltaX > 0
        guard right ? point.x >= here.maxX - 1.5 : point.x <= here.minX + 0.5 else { return nil }
        let beyond = CGPoint(x: right ? here.maxX + 1 : here.minX - 1, y: point.y)
        guard !screens.contains(where: { $0.contains(beyond) }),
              let next = screens.first(where: {
                  abs(right ? $0.minX - here.maxX : $0.maxX - here.minX) < 1
              }) else { return nil }
        let share = min(max((point.y - here.minY) / here.height, 0), 1)
        return CGPoint(x: right ? next.minX + 2 : next.maxX - 3,
                       y: min(next.minY + share * next.height, next.maxY - 1))
    }

    /// Logical sizes between half and all of the panel, for the override file.
    static func scaledSizes(width: Int, height: Int) -> [(width: Int, height: Int)] {
        guard width >= 1280, height >= 720 else { return [] }
        return stride(from: 50, through: 100, by: 5).map { percent in
            // Even numbers only: odd backing sizes are refused.
            (width * percent / 200 * 2, height * percent / 200 * 2)
        }
    }

    /// One `scale-resolutions` entry: the backing size, big-endian.
    static func entry(width: Int, height: Int) -> [UInt8] {
        [width * 2, height * 2].flatMap { value in
            (0..<4).map { UInt8((value >> (24 - 8 * $0)) & 0xFF) }
        }
    }

    /// Which of `wanted` can go off together and still leave a real screen
    /// lit. A virtual one shows nobody a picture, so it never counts.
    static func mayTurnOff(_ wanted: [UInt32], lit: Set<UInt32>, virtual: Set<UInt32>) -> [UInt32] {
        var left = lit.subtracting(virtual)
        return wanted.filter { left.count > 1 && left.remove($0) != nil }
    }

    /// The override without the sizes this app added: what other apps wrote
    /// stays. Nil when nothing would be left in a file this app created.
    static func withoutSizes(_ added: [Data], in plist: [String: Any], created: Bool) -> [String: Any]? {
        var plist = plist
        guard var left = plist["scale-resolutions"] as? [Data] else { return plist }
        for size in added {
            if let index = left.lastIndex(of: size) { left.remove(at: index) }
        }
        plist["scale-resolutions"] = left.isEmpty ? nil : left
        return plist.isEmpty && created ? nil : plist
    }

    /// Recheck the exact snapshot after authorization. Use only trusted
    /// directories, and keep a unique backup before replacing or deleting.
    static func overrideCommand(file: String, original: Data?, content: Data?) -> String {
        guard file.hasPrefix("/"), !file.contains("'"), !file.contains("/../") else { return "exit 1" }
        if let content {
            guard let parsed = try? PropertyListSerialization.propertyList(from: content, format: nil),
                  parsed is [String: Any] else { return "exit 1" }
        }
        let folder = (file as NSString).deletingLastPathComponent
        var command = """
        set -eu
        umask 022
        file='\(file)'
        """
        var directory = ""
        for part in folder.split(separator: "/") {
            directory += "/" + part
            command += "\n[ ! -L '\(directory)' ] || exit 1"
            if file.hasPrefix("/Library/Displays/") {
                command += """

                if [ -e '\(directory)' ]; then
                    [ -d '\(directory)' ] && [ "$(/usr/bin/stat -f %u '\(directory)')" = 0 ] || exit 1
                    mode=$(/usr/bin/stat -f %Lp '\(directory)')
                    [ $((0$mode & 022)) = 0 ] || exit 1
                else
                    /bin/mkdir '\(directory)'
                fi
                """
            }
        }
        command += """

        /bin/mkdir -p '\(folder)'
        [ ! -L "$file" ] || exit 1
        """
        if let original {
            command += """

            [ -f "$file" ] || exit 1
            /usr/bin/printf '%s' '\(original.base64EncodedString())' | /usr/bin/base64 -D | /usr/bin/cmp -s - "$file"
            """
        } else {
            command += "\n[ ! -e \"$file\" ] || exit 1"
        }
        if let content {
            command += """

            stage=$(/usr/bin/mktemp '\(folder)/.canivete.XXXXXXXX')
            trap '/bin/rm -f "$stage"' EXIT
            /usr/bin/printf '%s' '\(content.base64EncodedString())' | /usr/bin/base64 -D > "$stage"
            /usr/bin/plutil -lint -s "$stage"
            /bin/chmod 644 "$stage"
            """
        }
        if original != nil {
            command += """

            backup=$(/usr/bin/mktemp "$file.canivete-backup.XXXXXXXX")
            /bin/cp "$file" "$backup"
            """
        }
        return command + (content == nil ? "\n/bin/rm \"$file\"" : "\n/bin/mv -f \"$stage\" \"$file\"")
    }
}
