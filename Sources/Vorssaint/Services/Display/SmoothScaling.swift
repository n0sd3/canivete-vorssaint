// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Fork: asks macOS to offer more HiDPI sizes for a monitor by adding them to
/// its override file, the technique Crisp (MIT) and others use. The write
/// needs an administrator, whose password macOS asks for itself.
@MainActor
enum SmoothScaling {
    private static func path(_ id: CGDirectDisplayID) -> String {
        String(format: "/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-%x/DisplayProductID-%x",
               CGDisplayVendorNumber(id), CGDisplayModelNumber(id))
    }

    private static func current(_ id: CGDirectDisplayID) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: path(id)),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return [:] }
        return plist as? [String: Any] ?? [:]
    }

    private static func entries(_ id: CGDirectDisplayID) -> [Data] {
        let widest = MonitorControl.rawModes(id).filter { $0.pixelWidth == $0.width }
            .max { $0.width < $1.width }
        return ForkMonitorRules.scaledSizes(width: widest?.width ?? 0, height: widest?.height ?? 0)
            .map { Data(ForkMonitorRules.entry(width: $0.width, height: $0.height)) }
    }

    static func isInstalled(_ id: CGDirectDisplayID) -> Bool {
        let present = Set(current(id)["scale-resolutions"] as? [Data] ?? [])
        let wanted = entries(id)
        return !wanted.isEmpty && wanted.allSatisfy(present.contains)
    }

    /// Adds to what the file already holds and keeps one copy of the original.
    static func install(_ id: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsBuiltin(id) == 0 else { return false }
        var plist = current(id)
        var all = plist["scale-resolutions"] as? [Data] ?? []
        for entry in entries(id) where !all.contains(entry) { all.append(entry) }
        guard !all.isEmpty else { return false }
        plist["scale-resolutions"] = all
        plist["DisplayVendorID"] = Int(CGDisplayVendorNumber(id))
        plist["DisplayProductID"] = Int(CGDisplayModelNumber(id))
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        else { return false }
        let file = path(id)
        let folder = (file as NSString).deletingLastPathComponent
        // The content travels inside the command, so nothing on disk can be
        // swapped before the privileged write. The path holds only numbers.
        return privileged("/bin/mkdir -p \(folder) && { [ ! -f \(file) ] || [ -f \(file).original ] || "
            + "/bin/cp \(file) \(file).original; } && echo \(data.base64EncodedString()) | "
            + "/usr/bin/base64 -D -o \(file)")
    }

    /// Puts back the file as it was before the first install.
    static func remove(_ id: CGDirectDisplayID) -> Bool {
        let file = path(id)
        return privileged("if [ -f \(file).original ]; then /bin/mv -f \(file).original \(file); "
            + "else /bin/rm -f \(file); fi")
    }

    private static func privileged(_ command: String) -> Bool {
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges")?
            .executeAndReturnError(&error)
        return error == nil
    }
}
