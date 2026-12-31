// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics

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
}
