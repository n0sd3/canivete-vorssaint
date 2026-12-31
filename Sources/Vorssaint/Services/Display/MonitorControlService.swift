// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ColorSync

/// Fork addition: the display controls Crisp offers and Vorssaint lacked.
/// The private interfaces used here were learnt from Crisp (MIT, Copyright (c)
/// Crisp contributors and FreeDisplay); the code is written for this app.
/// Every symbol is looked up at run time, so a macOS that drops one only
/// hides its control.
enum MonitorControl {
    struct Screen: Identifiable {
        let id: CGDirectDisplayID
        let name: String
        let uuid: String
    }

    struct Mode: Codable, Hashable {
        let width, height, pixelWidth: Int
        let refresh: Double
        /// The private mode number, for modes CoreGraphics does not list.
        var hidden: Int32?
        var key: String { "\(width)x\(height)x\(pixelWidth)@\(Int(refresh.rounded()))" }
        var isHiDPI: Bool { pixelWidth > width }
        var size: String { "\(width) × \(height)" + (isHiDPI ? " HiDPI" : "") }
    }

    static func screens() -> [Screen] {
        NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                            as? NSNumber)?.uint32Value else { return nil }
            return Screen(id: id, name: screen.localizedName, uuid: uuid(of: id))
        }
    }

    static func uuid(of id: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "\(id)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    // MARK: - Resolution

    static func rawModes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode] ?? [])
            .filter { $0.isUsableForDesktopGUI() }
    }

    private static func describe(_ mode: CGDisplayMode) -> Mode {
        Mode(width: mode.width, height: mode.height, pixelWidth: mode.pixelWidth,
             refresh: (mode.refreshRate * 100).rounded() / 100)
    }

    /// Largest first, HiDPI before plain at the same size.
    static func modes(_ id: CGDirectDisplayID) -> [Mode] {
        let listed = Array(Set(rawModes(id).map(describe)))
        return (listed + hiddenModes(id, known: listed)).sorted {
            ($0.width, $0.height, $0.pixelWidth, $0.refresh) > ($1.width, $1.height, $1.pixelWidth, $1.refresh)
        }
    }

    static func currentMode(_ id: CGDirectDisplayID) -> Mode? {
        guard let raw = CGDisplayCopyDisplayMode(id) else { return nil }
        var mode = describe(raw)
        // Without its number a hidden mode could not be put back later.
        if !rawModes(id).contains(where: { describe($0) == mode }) { mode.hidden = raw.ioDisplayModeID }
        return mode
    }

    @discardableResult
    static func apply(_ mode: Mode, to id: CGDirectDisplayID) -> Bool {
        var plain = mode
        plain.hidden = nil
        guard let raw = rawModes(id).first(where: { describe($0) == plain }) else {
            guard let number = hiddenNumber(for: mode, on: id) else { return false }
            return applyHidden(number, to: id)
        }
        return configure { CGConfigureDisplayWithDisplayMode($0, id, raw, nil) == .success }
    }

    // MARK: - Arrangement

    enum Side: CaseIterable { case left, right, above, below }

    static func makeMain(_ id: CGDirectDisplayID) -> Bool {
        let origin = CGDisplayBounds(id).origin
        return arrange(screens().map {
            let bounds = CGDisplayBounds($0.id)
            return ($0.id, CGPoint(x: bounds.minX - origin.x, y: bounds.minY - origin.y))
        })
    }

    static func place(_ id: CGDirectDisplayID, _ side: Side) -> Bool {
        let main = CGDisplayBounds(CGMainDisplayID())
        let own = CGDisplayBounds(id)
        let origin: CGPoint
        switch side {
        case .left: origin = CGPoint(x: main.minX - own.width, y: main.midY - own.height / 2)
        case .right: origin = CGPoint(x: main.maxX, y: main.midY - own.height / 2)
        case .above: origin = CGPoint(x: main.midX - own.width / 2, y: main.minY - own.height)
        case .below: origin = CGPoint(x: main.midX - own.width / 2, y: main.maxY)
        }
        return arrange([(id, origin)])
    }

    /// All at once: moved one by one, screens overlap on the way and macOS
    /// pushes the others somewhere else.
    @discardableResult
    static func arrange(_ origins: [(id: CGDirectDisplayID, origin: CGPoint)]) -> Bool {
        configure { config in
            origins.allSatisfy {
                CGConfigureDisplayOrigin(config, $0.id, Int32($0.origin.x), Int32($0.origin.y)) == .success
            }
        }
    }

    /// Screens showing another one's picture. They leave `screens()`.
    static func mirrored() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay }
    }

    static func mirror(_ id: CGDirectDisplayID, of source: CGDirectDisplayID) -> Bool {
        configure { CGConfigureDisplayMirrorOfDisplay($0, id, source) == .success }
    }

    private static func configure(_ change: (CGDisplayConfigRef) -> Bool) -> Bool {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success, let config else { return false }
        guard change(config) else {
            CGCancelDisplayConfiguration(config)
            return false
        }
        return CGCompleteDisplayConfiguration(config, .permanently) == .success
    }

    // MARK: - Rotation

    private typealias RotateFn = @convention(c) (CGDirectDisplayID, Int32) -> Int32
    private static let rotateFn: RotateFn? = symbol(
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", "SLSSetDisplayRotation")

    static var canRotate: Bool { rotateFn != nil }

    static func rotate(_ id: CGDirectDisplayID, degrees: Int) -> Bool {
        rotateFn?(id, Int32(degrees)) == 0
    }

    // MARK: - Input source (DDC VCP 0x60)

    static let inputs: [(name: String, value: UInt16)] = [
        ("HDMI 1", 0x11), ("HDMI 2", 0x12), ("DisplayPort 1", 0x0F), ("DisplayPort 2", 0x10), ("USB-C", 0x1B),
    ]

    // MARK: - Colour profile

    static func profiles() -> [URL] {
        let roots = ["/System/Library/ColorSync/Profiles", "/Library/ColorSync/Profiles",
                     NSHomeDirectory() + "/Library/ColorSync/Profiles"]
        return roots.flatMap {
            (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: $0),
                                                          includingPropertiesForKeys: nil)) ?? []
        }
        .filter { ["icc", "icm"].contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Nil goes back to the display's factory profile.
    static func setProfile(_ url: URL?, for id: CGDirectDisplayID) -> Bool {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
        let value: Any = url.map { $0 as CFURL } ?? kCFNull as Any
        let profiles = [kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String: value]
        return ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass.takeUnretainedValue(),
                                                uuid, profiles as CFDictionary)
    }

    // MARK: - Night Shift and True Tone

    private static let coreBrightness: Bool =
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil

    private static func client(_ name: String) -> NSObject? {
        guard coreBrightness, let type = NSClassFromString(name) as? NSObject.Type else { return nil }
        return type.init()
    }

    static var nightShift: Bool? {
        // The status record begins with two BOOLs: active, then enabled.
        guard let client = client("CBBlueLightClient") else { return nil }
        let selector = NSSelectorFromString("getBlueLightStatus:")
        guard let method = client.method(for: selector), client.responds(to: selector) else { return nil }
        typealias Get = @convention(c) (NSObject, Selector, UnsafeMutableRawPointer) -> Bool
        var status = [UInt8](repeating: 0, count: 64)
        let read = status.withUnsafeMutableBytes {
            unsafeBitCast(method, to: Get.self)(client, selector, $0.baseAddress!)
        }
        return read ? status[1] != 0 : nil
    }

    static func setNightShift(_ on: Bool) { setFlag(client("CBBlueLightClient"), "setEnabled:", on) }

    static var trueTone: Bool? {
        guard let client = client("CBTrueToneClient"), flag(client, "supported"), flag(client, "available")
        else { return nil }
        return flag(client, "enabled")
    }

    static func setTrueTone(_ on: Bool) { setFlag(client("CBTrueToneClient"), "setEnabled:", on) }

    private static func flag(_ object: NSObject, _ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector), let method = object.method(for: selector) else { return false }
        typealias Get = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(method, to: Get.self)(object, selector)
    }

    private static func setFlag(_ object: NSObject?, _ name: String, _ value: Bool) {
        let selector = NSSelectorFromString(name)
        guard let object, object.responds(to: selector), let method = object.method(for: selector) else { return }
        typealias Set = @convention(c) (NSObject, Selector, Bool) -> Bool
        _ = unsafeBitCast(method, to: Set.self)(object, selector, value)
    }

    private static func symbol<T>(_ path: String, _ name: String) -> T? {
        guard let handle = dlopen(path, RTLD_LAZY), let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }
}

/// Screens that exist only in software, for screen sharing or a headless
/// desktop. Each lives while this object is kept, and never outlasts the app.
final class VirtualScreens: ObservableObject {
    static let shared = VirtualScreens()

    struct Item: Identifiable {
        let id: CGDirectDisplayID
        let name: String
        let object: NSObject
        let serial: Int
    }

    @Published private(set) var items: [Item] = []

    var available: Bool { NSClassFromString("CGVirtualDisplay") != nil }

    /// A HiDPI screen of `width` × `height` points.
    func add(width: Int, height: Int, refresh: Double = 60) -> Bool {
        guard let descriptorType = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settingsType = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let modeType: AnyClass = NSClassFromString("CGVirtualDisplayMode"),
              let displayType: AnyClass = NSClassFromString("CGVirtualDisplay") else { return false }
        let name = "Vorssaint \(width)×\(height)"
        // Two live screens must never share a serial number.
        let serial = (1...).first { number in !items.contains { $0.serial == number } } ?? 1
        let descriptor = descriptorType.init()
        descriptor.setValue(name, forKey: "name")
        descriptor.setValue(width * 2, forKey: "maxPixelsWide")
        descriptor.setValue(height * 2, forKey: "maxPixelsHigh")
        descriptor.setValue(NSValue(size: CGSize(width: Double(width) * 0.25, height: Double(height) * 0.25)),
                            forKey: "sizeInMillimeters")
        descriptor.setValue(0x5655, forKey: "vendorID")
        descriptor.setValue(width, forKey: "productID")
        descriptor.setValue(serial, forKey: "serialNum")
        descriptor.setValue(DispatchQueue.main, forKey: "queue")

        typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<NSObject>
        typealias InitMode = @convention(c) (Unmanaged<NSObject>, Selector, UInt32, UInt32, Double) -> Unmanaged<NSObject>?
        typealias InitDisplay = @convention(c) (Unmanaged<NSObject>, Selector, NSObject) -> Unmanaged<NSObject>?
        typealias Apply = @convention(c) (NSObject, Selector, NSObject) -> Bool
        let alloc = NSSelectorFromString("alloc")
        let initMode = NSSelectorFromString("initWithWidth:height:refreshRate:")
        let initDisplay = NSSelectorFromString("initWithDescriptor:")
        let applySettings = NSSelectorFromString("applySettings:")
        guard let allocMode = class_getClassMethod(modeType, alloc),
              let allocDisplay = class_getClassMethod(displayType, alloc),
              let modeInit = class_getInstanceMethod(modeType, initMode),
              let displayInit = class_getInstanceMethod(displayType, initDisplay),
              let apply = class_getInstanceMethod(displayType, applySettings) else { return false }
        func allocate(_ type: AnyClass, _ method: Method) -> Unmanaged<NSObject> {
            unsafeBitCast(method_getImplementation(method), to: Alloc.self)(type, alloc)
        }
        guard let mode = unsafeBitCast(method_getImplementation(modeInit), to: InitMode.self)(
                  allocate(modeType, allocMode), initMode, UInt32(width), UInt32(height), refresh)?.takeRetainedValue(),
              let display = unsafeBitCast(method_getImplementation(displayInit), to: InitDisplay.self)(
                  allocate(displayType, allocDisplay), initDisplay, descriptor)?.takeRetainedValue()
        else { return false }
        let settings = settingsType.init()
        settings.setValue(1, forKey: "hiDPI")
        settings.setValue([mode], forKey: "modes")
        guard unsafeBitCast(method_getImplementation(apply), to: Apply.self)(display, applySettings, settings),
              let id = (display.value(forKey: "displayID") as? NSNumber)?.uint32Value else { return false }
        items.append(Item(id: id, name: name, object: display, serial: serial))
        return true
    }

    func remove(_ id: CGDirectDisplayID) {
        items.removeAll { $0.id == id }
    }
}

/// A named arrangement: resolution, rotation, position and brightness of each
/// screen, matched by the screen's own identifier.
struct MonitorPreset: Codable, Identifiable {
    struct Entry: Codable {
        let uuid: String
        let mode: MonitorControl.Mode?
        let x, y: Double
        let rotation: Int
        let brightness: Double?
    }

    var id = UUID()
    var name: String
    var entries: [Entry]

    static func all() -> [MonitorPreset] {
        UserDefaults.standard.data(forKey: DefaultsKey.monitorPresets)
            .flatMap { try? JSONDecoder().decode([MonitorPreset].self, from: $0) } ?? []
    }

    static func store(_ presets: [MonitorPreset]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: DefaultsKey.monitorPresets)
    }

    @MainActor
    static func capture(name: String) -> MonitorPreset {
        MonitorPreset(name: name, entries: MonitorControl.screens().map { screen in
            let origin = CGDisplayBounds(screen.id).origin
            return Entry(uuid: screen.uuid, mode: MonitorControl.currentMode(screen.id),
                         x: origin.x, y: origin.y, rotation: Int(CGDisplayRotation(screen.id)),
                         brightness: BrightnessService.shared.displays.first { $0.id == screen.id }?.brightness)
        })
    }

    @MainActor
    func apply() {
        var origins: [(id: CGDirectDisplayID, origin: CGPoint)] = []
        for screen in MonitorControl.screens() {
            guard let entry = entries.first(where: { $0.uuid == screen.uuid }) else { continue }
            if Int(CGDisplayRotation(screen.id)) != entry.rotation {
                _ = MonitorControl.rotate(screen.id, degrees: entry.rotation)
            }
            if let mode = entry.mode, mode.key != MonitorControl.currentMode(screen.id)?.key {
                MonitorControl.apply(mode, to: screen.id)
            }
            origins.append((screen.id, CGPoint(x: entry.x, y: entry.y)))
            if let brightness = entry.brightness {
                BrightnessService.shared.setBrightness(brightness, for: screen.id)
            }
        }
        MonitorControl.arrange(origins)
    }
}
