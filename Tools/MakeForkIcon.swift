// SPDX-License-Identifier: GPL-3.0-or-later
// Canivete's own artwork: an open pocket knife. Overwrites the upstream brand
// images that MakeIcon.swift produced, which a fork may not ship.
import AppKit

let out = CommandLine.arguments[1]

func image(_ px: Int, _ draw: (CGFloat) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(CGFloat(px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func knife(_ size: CGFloat, color: NSColor) {
    let move = NSAffineTransform()
    move.translateX(by: size / 2, yBy: size / 2)
    move.rotate(byDegrees: 35)
    move.translateX(by: -size / 2, yBy: -size / 2)
    move.concat()
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: size * 0.14, y: size * 0.36, width: size * 0.44, height: size * 0.18),
                 xRadius: size * 0.09, yRadius: size * 0.09).fill()
    let blade = NSBezierPath()
    blade.move(to: NSPoint(x: size * 0.56, y: size * 0.50))
    blade.line(to: NSPoint(x: size * 0.88, y: size * 0.50))
    blade.curve(to: NSPoint(x: size * 0.56, y: size * 0.66),
                controlPoint1: NSPoint(x: size * 0.82, y: size * 0.62),
                controlPoint2: NSPoint(x: size * 0.70, y: size * 0.66))
    blade.close()
    blade.fill()
}

func appIcon(_ px: Int) -> Data {
    image(px) { size in
        let tile = NSRect(x: size * 0.1, y: size * 0.1, width: size * 0.8, height: size * 0.8)
        NSGradient(starting: NSColor(red: 0.80, green: 0.16, blue: 0.14, alpha: 1),
                   ending: NSColor(red: 0.95, green: 0.36, blue: 0.24, alpha: 1))!
            .draw(in: NSBezierPath(roundedRect: tile, xRadius: size * 0.18, yRadius: size * 0.18), angle: 90)
        knife(size, color: .white)
    }
}

let slots: [(String, Int)] = [("ic04", 16), ("ic05", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512),
                              ("ic10", 1024)]
func word(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
var body = Data()
for (type, px) in slots {
    let png = appIcon(px)
    body += Data(type.utf8) + word(png.count + 8) + png
}
try (Data("icns".utf8) + word(body.count + 8) + body).write(to: URL(fileURLWithPath: out + "/AppIcon.icns"))
try appIcon(512).write(to: URL(fileURLWithPath: out + "/BrandMark.png"))
for (file, px) in [("MenuBarIcon.png", 20), ("MenuBarIcon@2x.png", 40)] {
    // The canvas is 26 x 20 points; see BlackHoleGlyph.pointSize.
    let scale = px / 20
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 26 * scale, pixelsHigh: 20 * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 26, height: 20)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let move = NSAffineTransform()
    move.translateX(by: 3, yBy: 0)
    move.concat()
    knife(20, color: .black)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + file))
}
