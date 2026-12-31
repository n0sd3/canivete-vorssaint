// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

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
}
}
