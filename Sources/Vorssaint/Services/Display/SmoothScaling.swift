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

    /// Empty when there is no file, nil when there is one this app cannot read.
    private static func current(_ id: CGDirectDisplayID) -> [String: Any]? {
        guard FileManager.default.fileExists(atPath: path(id)) else { return [:] }
        guard let data = FileManager.default.contents(atPath: path(id)) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    private static func entries(_ id: CGDirectDisplayID) -> [Data] {
        let widest = MonitorControl.rawModes(id).filter { $0.pixelWidth == $0.width }
            .max { $0.width < $1.width }
        return ForkMonitorRules.scaledSizes(width: widest?.width ?? 0, height: widest?.height ?? 0)
            .map { Data(ForkMonitorRules.entry(width: $0.width, height: $0.height)) }
    }

    enum State {
        case available
        /// Added by this app, which can take them out again.
        case added
        /// Another app, such as Crisp, already wrote every size.
        case alreadyThere
    }

    /// What this app added to each file, and whether it created the file.
    private static let recordKey = "forkScalingAdded"

    private static func records() -> [String: Any] {
        UserDefaults.standard.dictionary(forKey: recordKey) ?? [:]
    }

    private static func record(_ id: CGDirectDisplayID) -> (added: [Data], created: Bool)? {
        guard let stored = records()[path(id)] as? [String: Any],
              let added = stored["added"] as? [Data] else { return nil }
        return (added, stored["created"] as? Bool ?? false)
    }

    private static func store(_ record: (added: [Data], created: Bool)?, for id: CGDirectDisplayID) {
        var all = records()
        all[path(id)] = record.map { ["added": $0.added, "created": $0.created] as [String: Any] }
        UserDefaults.standard.set(all, forKey: recordKey)
    }

    static func state(_ id: CGDirectDisplayID) -> State {
        let present = Set(current(id)?["scale-resolutions"] as? [Data] ?? [])
        if let record = record(id), !present.isDisjoint(with: record.added) { return .added }
        let wanted = entries(id)
        return !wanted.isEmpty && wanted.allSatisfy(present.contains) ? .alreadyThere : .available
    }

    /// Adds to what the file already holds.
    static func install(_ id: CGDirectDisplayID) async -> Bool {
        guard CGDisplayIsBuiltin(id) == 0, state(id) != .added else { return false }
        let original = FileManager.default.contents(atPath: path(id))
        guard var plist = snapshot(original) else { return false }
        let present = plist["scale-resolutions"] as? [Data] ?? []
        let added = entries(id).filter { !present.contains($0) }
        guard !added.isEmpty else { return false }
        let created = original == nil
        plist["scale-resolutions"] = present + added
        guard await write(plist, original: original, for: id) else { return false }
        store((added, created), for: id)
        return true
    }

    /// Takes out only what `install` added.
    static func remove(_ id: CGDirectDisplayID) async -> Bool {
        guard let record = record(id), let original = FileManager.default.contents(atPath: path(id)),
              let plist = snapshot(original), let present = plist["scale-resolutions"] as? [Data],
              !Set(present).isDisjoint(with: record.added) else { return false }
        guard await write(ForkMonitorRules.withoutSizes(record.added, in: plist, created: record.created),
                          original: original, for: id) else { return false }
        store(nil, for: id)
        return true
    }

    private static func snapshot(_ data: Data?) -> [String: Any]? {
        guard let data else { return [:] }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["scale-resolutions"] == nil || plist["scale-resolutions"] is [Data] else { return nil }
        return plist
    }

    private static func write(_ plist: [String: Any]?, original: Data?, for id: CGDirectDisplayID) async -> Bool {
        var content: Data?
        if let plist {
            content = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            guard content != nil else { return false }
        }
        let command = ForkMonitorRules.overrideCommand(file: path(id), original: original, content: content)
        let prompt = ForkText.pick("O Canivete vai mudar os tamanhos HiDPI deste monitor.",
                                   "Canivete will change this monitor's HiDPI sizes.")
        // Off the main thread: the event taps must keep answering meanwhile.
        return await withCheckedContinuation { done in
            AdminShell.run(command, prompt: prompt) { done.resume(returning: $0) }
        }
    }
}
