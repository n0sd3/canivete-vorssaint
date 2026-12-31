// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

enum ForkMonitorTests {
    static func run(_ suite: TestSuite) {
    let left = CGRect(x: 0, y: 0, width: 1000, height: 1000)
    let right = CGRect(x: 1000, y: 0, width: 500, height: 500)
    let jump = ForkMonitorRules.crossing(point: CGPoint(x: 999, y: 800), deltaX: 5, screens: [left, right])
    suite.expect(jump == CGPoint(x: 1002, y: 400), "the pointer crosses an uneven edge in proportion")
    suite.expect(ForkMonitorRules.crossing(point: CGPoint(x: 999, y: 200), deltaX: 5, screens: [left, right]) == nil,
           "a shared edge is left to macOS")
    suite.expect(ForkMonitorRules.crossing(point: CGPoint(x: 0, y: 800), deltaX: -5, screens: [left, right]) == nil,
           "an edge with no neighbour stays")
    suite.expect(ForkMonitorRules.entry(width: 1280, height: 720) == [0, 0, 10, 0, 0, 0, 5, 160],
           "an override entry holds the backing size")
    suite.expect(ForkMonitorRules.scaledSizes(width: 2560, height: 1440).allSatisfy {
        $0.width % 2 == 0 && $0.height % 2 == 0 && $0.width <= 2560
    }, "scaled sizes stay even and within the panel")

    suite.expect(ForkMonitorRules.mayTurnOff([1, 2], lit: [1, 2], virtual: []) == [1],
           "one screen stays lit")
    suite.expect(ForkMonitorRules.mayTurnOff([1], lit: [1, 9], virtual: [9]).isEmpty,
           "a virtual screen does not count as the one left")
    suite.expect(ForkMonitorRules.mayTurnOff([3], lit: [1, 2], virtual: []).isEmpty,
           "a screen that is not lit cannot go off")

    let theirs = [Data([1]), Data([2])], ours = [Data([3])]
    let kept = ForkMonitorRules.withoutSizes(ours, in: ["scale-resolutions": theirs + ours], created: false)
    suite.expect(kept?["scale-resolutions"] as? [Data] == theirs, "another app's sizes survive the removal")
    suite.expect(ForkMonitorRules.withoutSizes(ours, in: ["scale-resolutions": ours], created: true) == nil,
           "a file this app created goes when it is empty")
    suite.expect(ForkMonitorRules.withoutSizes(ours, in: ["scale-resolutions": ours], created: false)?.isEmpty == true,
           "a file that was there stays")

    let duplicate = ForkMonitorRules.withoutSizes(ours, in: ["scale-resolutions": ours + ours], created: true)
    suite.expect(duplicate?["scale-resolutions"] as? [Data] == ours, "only one copy belongs to this app")

    // The real command, against a folder of its own.
    let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("DisplayVendorID-1/DisplayProductID-2").path
    func run(_ content: Data?, original: Data? = nil) -> Bool {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", ForkMonitorRules.overrideCommand(file: file, original: original, content: content)]
        shell.standardError = FileHandle.nullDevice
        guard (try? shell.run()) != nil else { return false }
        shell.waitUntilExit()
        return shell.terminationStatus == 0
    }
    let content = try? PropertyListSerialization.data(fromPropertyList: ["scale-resolutions": theirs + ours],
                                                      format: .xml, options: 0)
    suite.expect(run(content) && FileManager.default.contents(atPath: file) == content,
           "the override command writes the file whole")
    suite.expect(!run(Data("broken".utf8), original: content) && FileManager.default.contents(atPath: file) == content,
           "content that is no property list changes nothing")
    let folder = (file as NSString).deletingLastPathComponent
    suite.expect((try? FileManager.default.contentsOfDirectory(atPath: folder))?.count == 1,
           "no temporary file stays behind")
    suite.expect(!run(nil, original: Data([0])), "a stale snapshot cannot delete another app's changes")
    suite.expect(run(nil, original: content) && !FileManager.default.fileExists(atPath: file), "the override command deletes the file")
    let backups = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    suite.expect(backups.count == 1 && FileManager.default.contents(atPath: folder + "/" + backups[0]) == content,
                 "deletion backs up the exact original")
}
}
