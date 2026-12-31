// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine
import IOKit.graphics

/// Fork addition: hidden HiDPI modes, HDR, output colour format and picture
/// adjustment. The private interfaces were learnt from Crisp (MIT, Copyright
/// (c) Crisp contributors and FreeDisplay); the code is written for this app
/// and looks every symbol up at run time.
extension MonitorControl {
    // MARK: - HiDPI modes CoreGraphics leaves out

    private typealias CountFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Int32>) -> Int32
    private typealias DescribeFn = @convention(c) (CGDirectDisplayID, Int32, UnsafeMutableRawPointer, Int32) -> Int32
    private typealias SelectFn = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Int32) -> Int32

    private static func skyLight<T>(_ name: String) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    /// Every mode the window server knows, with its number and flags.
    private static func records(_ id: CGDirectDisplayID) -> [(mode: Mode, flags: UInt32)] {
        guard let count: CountFn = skyLight("CGSGetNumberOfDisplayModes"),
              let describe: DescribeFn = skyLight("CGSGetDisplayModeDescriptionOfLength") else { return [] }
        var total: Int32 = 0
        guard count(id, &total) == 0, total > 0 else { return [] }
        // The record is 212 bytes: number, flags, width and height as UInt32 at
        // 0, the refresh as UInt16 at 190 and the backing scale as Float at 208.
        var record = [UInt8](repeating: 0, count: 212)
        return (0..<total).compactMap { index in
            record.withUnsafeMutableBytes { buffer in
                guard describe(id, index, buffer.baseAddress!, 212) == 0 else { return nil }
                let width = Int(buffer.load(fromByteOffset: 8, as: UInt32.self))
                let height = Int(buffer.load(fromByteOffset: 12, as: UInt32.self))
                let scale = buffer.load(fromByteOffset: 208, as: Float.self)
                // Also turns away garbage, should the layout ever change.
                guard (1...32_768).contains(width), (1...32_768).contains(height),
                      scale >= 1, scale <= 4 else { return nil }
                return (Mode(width: width, height: height, pixelWidth: Int((Float(width) * scale).rounded()),
                             refresh: Double(buffer.load(fromByteOffset: 190, as: UInt16.self)),
                             hidden: buffer.load(fromByteOffset: 0, as: Int32.self)),
                        buffer.load(fromByteOffset: 4, as: UInt32.self))
            }
        }
    }

    /// Usable 2x modes of the panel's own shape that `known` does not already list.
    static func hiddenModes(_ id: CGDirectDisplayID, known: [Mode]) -> [Mode] {
        // A TV can list 4096 pixels beside its own 3840, so ask for the native one.
        let native = rawModes(id).first { $0.ioFlags & UInt32(kDisplayModeNativeFlag) != 0 }
        guard let widest = known.max(by: { $0.pixelWidth < $1.pixelWidth }) else { return [] }
        let shape = native.map { Double($0.width) / Double($0.height) }
            ?? Double(widest.width) / Double(widest.height)
        var seen = Set(known.map(\.key))
        return records(id).filter { mode, flags in
            flags & 0x4000_0000 == 0 && Double(mode.pixelWidth) >= Double(mode.width) * 1.5
                && abs(Double(mode.width) / Double(mode.height) - shape) / shape < 0.02
                && seen.insert(mode.key).inserted
        }.map(\.mode)
    }

    /// The number of this mode today: macOS may renumber its list after a
    /// reconnection, so a saved number only counts while it still means the same.
    static func hiddenNumber(for mode: Mode, on id: CGDirectDisplayID) -> Int32? {
        let same = records(id).filter { $0.mode.key == mode.key }
        return (same.first { $0.mode.hidden == mode.hidden }
            ?? same.first { $0.flags & 0x4000_0000 == 0 })?.mode.hidden
    }

    static func applyHidden(_ number: Int32, to id: CGDirectDisplayID) -> Bool {
        guard let select: SelectFn = skyLight("CGSConfigureDisplayMode") else { return false }
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        guard select(config, id, number) == 0 else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, .permanently) == .success
    }

    // MARK: - HDR

    private static let displayManager: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY) != nil,
              let type = NSClassFromString("MPDisplayMgr") as? NSObject.Type else { return nil }
        // Building it leaves tens of megabytes of autoreleased strings.
        return autoreleasepool { type.init() }
    }()

    private static func panelDisplay(_ id: CGDirectDisplayID) -> NSObject? {
        guard let manager = displayManager, manager.responds(to: NSSelectorFromString("displays")),
              let displays = manager.value(forKey: "displays") as? [NSObject] else { return nil }
        return displays.first {
            $0.responds(to: NSSelectorFromString("displayID"))
                && ($0.value(forKey: "displayID") as? NSNumber)?.uint32Value == id
        }
    }

    private static func number(_ object: NSObject, _ key: String) -> NSNumber? {
        let capitalised = "is" + key.prefix(1).uppercased() + key.dropFirst()
        guard object.responds(to: NSSelectorFromString(key))
                || object.responds(to: NSSelectorFromString(capitalised)) else { return nil }
        return object.value(forKey: key) as? NSNumber
    }

    /// Nil when the screen offers no HDR.
    static func hdr(_ id: CGDirectDisplayID) -> Bool? {
        guard CGDisplayIsBuiltin(id) == 0, let display = panelDisplay(id),
              number(display, "hasHDRModes")?.boolValue == true else { return nil }
        return number(display, "preferHDRModes")?.boolValue
    }

    static func setHDR(_ on: Bool, for id: CGDirectDisplayID) -> Bool {
        guard let display = panelDisplay(id),
              display.responds(to: NSSelectorFromString("setPreferHDRModes:")) else { return false }
        display.setValue(on, forKey: "preferHDRModes")
        return true
    }

    // MARK: - Reference presets (XDR panels) and the profile in use

    struct Reference: Identifiable {
        let id: Int
        let name: String
    }

    static func references(_ id: CGDirectDisplayID) -> (current: Int?, all: [Reference])? {
        guard let display = panelDisplay(id), number(display, "hasPresets")?.boolValue == true,
              display.responds(to: NSSelectorFromString("presets")),
              let list = display.value(forKey: "presets") as? [NSObject] else { return nil }
        let all = list.compactMap { preset -> Reference? in
            guard number(preset, "isValid")?.boolValue == true,
                  preset.responds(to: NSSelectorFromString("presetName")),
                  let name = preset.value(forKey: "presetName") as? String,
                  let index = number(preset, "presetIndex")?.intValue else { return nil }
            return Reference(id: index, name: name)
        }
        let active = display.responds(to: NSSelectorFromString("activePreset"))
            ? display.value(forKey: "activePreset") as? NSObject : nil
        return all.isEmpty ? nil : (active.flatMap { number($0, "presetIndex")?.intValue }, all)
    }

    static func setReference(_ index: Int, for id: CGDirectDisplayID) -> Bool {
        let selector = NSSelectorFromString("setActivePreset:")
        guard let display = panelDisplay(id), display.responds(to: selector),
              let list = display.value(forKey: "presets") as? [NSObject],
              let preset = list.first(where: { number($0, "presetIndex")?.intValue == index }) else { return false }
        _ = display.perform(selector, with: preset)
        return true
    }

    static func profile(_ id: CGDirectDisplayID) -> URL? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let info = ColorSyncDeviceCopyDeviceInfo(kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid)?
                  .takeRetainedValue() as? [String: Any],
              let custom = info[kColorSyncCustomProfiles.takeUnretainedValue() as String] as? [String: Any]
        else { return nil }
        return custom.values.compactMap { $0 as? URL }.first
    }

    // MARK: - Output colour format

    struct ColorFormat: Identifiable {
        let id: UInt64
        let title: String
        fileprivate let display: NSObject
        fileprivate let object: NSObject
    }

    private static func framebufferDisplay(_ id: CGDirectDisplayID) -> NSObject? {
        guard CGDisplayIsBuiltin(id) == 0,
              let type = NSClassFromString("CADisplay") as AnyObject as? NSObject,
              type.responds(to: NSSelectorFromString("displays")),
              let all = type.perform(NSSelectorFromString("displays"))?.takeUnretainedValue() as? [NSObject]
        else { return nil }
        return all.first { number($0, "displayId")?.uint32Value == id }
    }

    /// The formats offered at the current resolution, refresh and HDR state,
    /// with the one in use.
    static func colorFormats(_ id: CGDirectDisplayID) -> (current: UInt64, all: [ColorFormat])? {
        guard let display = framebufferDisplay(id),
              display.responds(to: NSSelectorFromString("currentMode")),
              display.responds(to: NSSelectorFromString("availableModes")),
              let current = display.value(forKey: "currentMode") as? NSObject,
              let modes = display.value(forKey: "availableModes") as? [NSObject] else { return nil }
        func text(_ object: NSObject, _ key: String) -> String {
            guard object.responds(to: NSSelectorFromString(key)) else { return "" }
            return object.value(forKey: key).map { "\($0)" } ?? ""
        }
        func timing(_ object: NSObject) -> String {
            ["width", "height", "refreshRate", "hdrMode", "isVRR"].map { text(object, $0) }.joined(separator: "|")
        }
        guard let currentID = number(current, "internalRepresentation")?.uint64Value else { return nil }
        let wanted = timing(current)
        let formats = modes.filter { timing($0) == wanted }.compactMap { mode -> ColorFormat? in
            guard let key = number(mode, "internalRepresentation")?.uint64Value else { return nil }
            return ColorFormat(id: key, title: "\(text(mode, "colorMode")) · \(text(mode, "bitDepth")) bits",
                               display: display, object: mode)
        }.sorted { $0.title < $1.title }
        return formats.isEmpty ? nil : (currentID, formats)
    }

    /// The mode list can be rebuilt after a change, so the way back is looked
    /// up again by what it is.
    static func restoreColorFormat(_ format: ColorFormat, for id: CGDirectDisplayID) {
        let now = colorFormats(id)
        if let now, now.all.first(where: { $0.id == now.current })?.title == format.title { return }
        _ = setColorFormat(now?.all.first { $0.title == format.title } ?? format)
    }

    static func setColorFormat(_ format: ColorFormat) -> Bool {
        let selector = NSSelectorFromString("setCurrentMode:")
        guard format.display.responds(to: selector),
              let method = format.display.method(for: selector) else { return false }
        typealias Set = @convention(c) (NSObject, Selector, NSObject) -> Void
        unsafeBitCast(method, to: Set.self)(format.display, selector, format.object)
        return true
    }
}

/// Contrast, gamma, brightness of the picture, warmth and inversion, drawn
/// with the gamma table. Lasts until the app quits or macOS resets the table.
/// The ranges stop well short of an unreadable screen.
struct PictureAdjustment: Equatable {
    var contrast = 0.0
    var gamma = 0.0
    var gain = 0.0
    var warmth = 0.0
    var inverted = false

    var isNeutral: Bool { self == PictureAdjustment() }

    /// Red, green and blue curves of `count` entries.
    func tables(count: Int = 256) -> (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue]) {
        func clamp(_ value: Double, _ limit: Double) -> Double { min(max(value, -limit), limit) }
        let exponent = pow(2, -clamp(gamma, 50) / 100)
        let ceiling = 1 + clamp(gain, 40) / 100
        let shift = clamp(contrast, 50) / 250
        let warm = min(max(warmth, 0), 100) / 100
        func curve(_ channel: Double) -> [CGGammaValue] {
            (0..<count).map { index in
                let input = Double(index) / Double(count - 1)
                var low = -shift, high = ceiling * channel + shift
                if inverted { swap(&low, &high) }
                return CGGammaValue(min(max(low + (high - low) * pow(input, exponent), 0), 1))
            }
        }
        return (curve(1), curve(1 - 0.18 * warm), curve(1 - 0.45 * warm))
    }

    /// Main thread only.
    func apply(to id: CGDirectDisplayID) { PictureAdjuster.shared.apply(self, to: id) }
}

/// Draws the adjustments over each screen's own table, which is kept so that
/// undoing one touches neither the calibration nor any other screen.
final class PictureAdjuster {
    static let shared = PictureAdjuster()

    private typealias Table = (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])
    private struct Entry {
        var adjustment: PictureAdjustment
        let base: Table
        /// Read back after writing, to tell our table from one macOS reset.
        var shown: Table
        let fingerprint: String
    }

    private var entries: [CGDirectDisplayID: Entry] = [:]
    private var displays: AnyCancellable?

    func adjustment(for id: CGDirectDisplayID) -> PictureAdjustment {
        guard let entry = entries[id], entry.fingerprint == Self.fingerprint(id) else { return PictureAdjustment() }
        return entry.adjustment
    }

    func apply(_ adjustment: PictureAdjustment, to id: CGDirectDisplayID) {
        guard !BrightnessService.shared.forkDimsWithGamma(id),
              !adjustment.isNeutral || entries[id] != nil else { return }
        ScreenBlackout.shared.restoreAll()
        let fingerprint = Self.fingerprint(id)
        guard let live = Self.read(id) else { return }
        // After a wake, a mode or a profile change the table is the screen's
        // own again, and becomes what the adjustment is drawn over.
        var base = live
        if let entry = entries[id], entry.fingerprint == fingerprint, Self.same(live, entry.shown) {
            base = entry.base
        }
        if adjustment.isNeutral {
            Self.write(base, to: id)
            entries[id] = nil
            if entries.isEmpty { displays = nil }
            return
        }
        let curves = adjustment.tables(count: base.red.count)
        let drawn = (red: Self.compose(curves.red, over: base.red),
                     green: Self.compose(curves.green, over: base.green),
                     blue: Self.compose(curves.blue, over: base.blue))
        guard Self.write(drawn, to: id) else { return }
        entries[id] = Entry(adjustment: adjustment, base: base, shown: Self.read(id) ?? drawn,
                            fingerprint: fingerprint)
        if displays == nil {
            displays = BrightnessService.shared.$displays.sink { [weak self] _ in self?.yieldToBrightness() }
        }
    }

    /// A screen that brightness starts dimming with gamma leaves here, with
    /// its own table handed over as the one to dim from.
    private func yieldToBrightness() {
        for (id, entry) in entries where BrightnessService.shared.forkDimsWithGamma(id) {
            ScreenBlackout.shared.restoreAll()
            entries[id] = nil
            BrightnessService.shared.forkReplaceGammaBaseline(
                id, red: entry.base.red, green: entry.base.green, blue: entry.base.blue,
                fingerprint: entry.fingerprint)
        }
    }

    private static func compose(_ curve: [CGGammaValue], over base: [CGGammaValue]) -> [CGGammaValue] {
        curve.map { value in
            let position = value * Float(base.count - 1)
            let low = min(max(Int(position), 0), base.count - 1), high = min(low + 1, base.count - 1)
            return base[low] + (base[high] - base[low]) * (position - Float(low))
        }
    }

    private static func same(_ one: Table, _ other: Table) -> Bool {
        func close(_ a: [CGGammaValue], _ b: [CGGammaValue]) -> Bool {
            a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 1.0 / 1023 }
        }
        return close(one.red, other.red) && close(one.green, other.green) && close(one.blue, other.blue)
    }

    private static func fingerprint(_ id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):\(CGDisplaySerialNumber(id))"
    }

    private static func read(_ id: CGDirectDisplayID) -> Table? {
        let capacity = CGDisplayGammaTableCapacity(id)
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red, blue = red
        var count: UInt32 = 0
        guard capacity > 1, CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success,
              count > 1 else { return nil }
        return (Array(red.prefix(Int(count))), Array(green.prefix(Int(count))), Array(blue.prefix(Int(count))))
    }

    @discardableResult
    private static func write(_ table: Table, to id: CGDirectDisplayID) -> Bool {
        CGSetDisplayTransferByTable(id, UInt32(table.red.count), table.red, table.green, table.blue) == .success
    }
}
