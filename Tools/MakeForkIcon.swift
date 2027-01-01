// SPDX-License-Identifier: GPL-3.0-or-later
// Canivete's own artwork: a Swiss army knife. Overwrites the upstream brand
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

// A Swiss army knife drawn on a 100 x 100 grid: handle, blade and screwdriver.
func knife(_ size: CGFloat, color: NSColor) {
    func around(_ x: CGFloat, _ y: CGFloat, _ degrees: CGFloat, _ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: x, yBy: y)
        turn.rotate(byDegrees: degrees)
        turn.translateX(by: -x, yBy: -y)
        turn.concat()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }
    func pill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }
    NSGraphicsContext.saveGraphicsState()
    let grid = NSAffineTransform()
    grid.scale(by: size / 100)
    grid.concat()
    color.setFill()
    around(26, 36, 118) {
        let blade = NSBezierPath()
        blade.move(to: NSPoint(x: 35, y: 31))
        blade.line(to: NSPoint(x: 66, y: 31))
        blade.curve(to: NSPoint(x: 52, y: 42), controlPoint1: NSPoint(x: 65, y: 38),
                    controlPoint2: NSPoint(x: 59, y: 42))
        blade.line(to: NSPoint(x: 35, y: 42))
        blade.close()
        blade.fill()
    }
    around(74, 36, 62) {
        pill(82, 32.5, 20, 7, 2).fill()
        pill(99, 30.5, 9, 11, 2).fill()
    }
    let handle = pill(16, 22, 68, 24, 12)
    handle.append(NSBezierPath(ovalIn: NSRect(x: 24, y: 30, width: 8, height: 8)))
    handle.append(NSBezierPath(ovalIn: NSRect(x: 68, y: 30, width: 8, height: 8)))
    handle.windingRule = .evenOdd
    handle.fill()
    NSGraphicsContext.restoreGraphicsState()
}

// The drawing sits low on its grid; this lifts it to the middle of a tile.
func centred(_ size: CGFloat, scale: CGFloat, color: NSColor) {
    NSGraphicsContext.saveGraphicsState()
    let move = NSAffineTransform()
    move.translateX(by: size / 2, yBy: size / 2)
    move.scale(by: scale)
    move.translateX(by: -size * 0.505, yBy: -size * 0.47)
    move.concat()
    knife(size, color: color)
    NSGraphicsContext.restoreGraphicsState()
}

func appIcon(_ px: Int) -> Data {
    image(px) { size in
        let tile = NSRect(x: size * 0.1, y: size * 0.1, width: size * 0.8, height: size * 0.8)
        NSGradient(starting: NSColor(red: 0.12, green: 0.13, blue: 0.15, alpha: 1),
                   ending: NSColor(red: 0.24, green: 0.26, blue: 0.30, alpha: 1))!
            .draw(in: NSBezierPath(roundedRect: tile, xRadius: size * 0.18, yRadius: size * 0.18), angle: 90)
        // The pink of macOS's accent, the same the app is tinted with.
        centred(size, scale: 0.72, color: NSColor(red: 0.969, green: 0.310, blue: 0.620, alpha: 1))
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
// The panel tints this as a template, so it is the glyph alone: a filled tile
// would come out as a solid white square.
let mark = image(512) { size in centred(size, scale: 1.05, color: .black) }
try mark.write(to: URL(fileURLWithPath: out + "/BrandMark.png"))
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
    centred(20, scale: 1.05, color: .black)
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + file))
}
