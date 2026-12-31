// SPDX-License-Identifier: GPL-3.0-or-later
// Delux M900 PRO 8K vendor protocol and local profiles, ported from the
// author's delux-mouse (MIT). No I/O here.

import Foundation

/// One button entry of the firmware map: three bytes on the wire.
struct DeluxAction: Codable, Equatable, Hashable {
    var code: UInt8
    var b1: UInt8 = 0
    var b2: UInt8 = 0

    static let disabled = DeluxAction(code: 0x01)
    static let left = DeluxAction(code: 0x02)
    static let right = DeluxAction(code: 0x03)
    static let middle = DeluxAction(code: 0x04)
    static let back = DeluxAction(code: 0x05)
    static let forward = DeluxAction(code: 0x06)
    static let dpiCycle = DeluxAction(code: 0x0D)
    static let scrollUp = DeluxAction(code: 0x09)
    static let scrollDown = DeluxAction(code: 0x0A)
    /// Plays the macro stored for the button; the slot is filled in on encode.
    static let macro = DeluxAction(code: 0x12)
    static func key(_ modifiers: UInt8, _ usage: UInt8) -> DeluxAction { .init(code: 0x11, b1: modifiers, b2: usage) }
    static func media(_ code: UInt8) -> DeluxAction { .init(code: code) }
}

struct DeluxStage: Codable, Equatable {
    var enabled: Bool
    var dpi: Int
    var color: [UInt8]
}

struct DeluxMacroStep: Codable, Equatable {
    var down: Bool
    /// HID keyboard usage, or 0xF1...0xF5 for a mouse button.
    var code: UInt8
    var delayMs: Int
}

enum DeluxRepeat: Codable, Equatable, Hashable {
    case times(Int), untilKeyPressed, whileHeld
}

struct DeluxMacro: Codable, Equatable {
    var slot: Int
    var name: String
    var steps: [DeluxMacroStep]
    var mode: DeluxRepeat
}

struct DeluxScript: Codable, Equatable {
    var slot: Int
    var label: String
    var command: String
    var previous: DeluxAction?
}

enum DeluxSection: String, Codable, CaseIterable {
    case sensor, polling, powerLight, buttons, macros
}

struct DeluxProfile: Codable, Equatable {
    var name: String
    var polling = 1000
    var stages: [DeluxStage]
    /// 1-based; must name an enabled stage.
    var currentStage = 3
    var lod = 0
    var ripple = false
    var angleSnap = false
    var motionSync = false
    var lightMode = 1
    var breathSpeed = 6
    var brightness = 8
    var color: [UInt8] = [255, 0, 0]
    var sleepMinutes = 10
    var debounceMs = 6
    var buttons = DeluxProfile.factoryButtons
    var scripts: [DeluxScript] = []
    var macros: [DeluxMacro] = []
    var lightFollowsDPI = false

    static let pollingRates = [125, 250, 500, 1000, 2000, 4000, 8000]
    static let slotCount = 18
    /// Physical buttons a script or a macro may take on this mouse.
    static let assignableSlots = [3, 6, 7]

    static var factoryButtons: [DeluxAction] {
        var map = [DeluxAction](repeating: .disabled, count: slotCount)
        map[0] = .left; map[1] = .right; map[2] = .middle; map[3] = .dpiCycle
        map[5] = .media(0x18); map[6] = .forward; map[7] = .back
        map[16] = .scrollUp; map[17] = .scrollDown
        return map
    }

    init(name: String) {
        self.name = name
        let dpis = [400, 800, 1600, 3200, 6400, 12800, 16000, 26000]
        let colors: [[UInt8]] = [[255, 0, 0], [0, 0, 255], [0, 255, 0], [255, 255, 0],
                                 [0, 255, 255], [255, 0, 255], [255, 128, 0], [255, 255, 255]]
        stages = (0..<8).map { DeluxStage(enabled: $0 < 6, dpi: dpis[$0], color: colors[$0]) }
    }

    /// The vendor driver's defaults: what "restore factory settings" sends.
    static var factory: DeluxProfile {
        var p = DeluxProfile(name: "factory")
        for (i, dpi) in [400, 800, 1200, 1600, 3200, 5000].enumerated() { p.stages[i].dpi = dpi }
        p.currentStage = 2
        p.ripple = true
        p.motionSync = true
        return p
    }

    /// F13 for slot 3 up to F20 for slot 10; macOS has no key code past F20.
    static func scriptUsage(slot: Int) -> UInt8? {
        assignableSlots.contains(slot) ? UInt8(0x68 + slot - 3) : nil
    }

    mutating func syncLightToStage() {
        if lightFollowsDPI, stages.indices.contains(currentStage - 1) { color = stages[currentStage - 1].color }
    }

    func changedSections(from old: DeluxProfile) -> [DeluxSection] {
        DeluxSection.allCases.filter { section in
            switch section {
            case .sensor:
                return (stages, currentStage, lod) != (old.stages, old.currentStage, old.lod)
                    || (ripple, angleSnap, motionSync) != (old.ripple, old.angleSnap, old.motionSync)
            case .polling: return polling != old.polling
            case .powerLight:
                return (lightMode, breathSpeed, brightness) != (old.lightMode, old.breathSpeed, old.brightness)
                    || (color, sleepMinutes, debounceMs) != (old.color, old.sleepMinutes, old.debounceMs)
            case .buttons: return buttons != old.buttons
            case .macros: return macros != old.macros
            }
        }
    }

    /// The first problem that would keep this profile from being sent, or nil.
    var problem: String? {
        do {
            _ = try DeluxPacket.sensor(self)
            _ = try DeluxPacket.powerLight(self)
            _ = try DeluxPacket.buttons(buttons)
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw DeluxError("empty profile name") }
            guard Self.pollingRates.contains(polling) else { throw DeluxError("polling") }
            var taken = Set<Int>()
            for script in scripts {
                guard let usage = Self.scriptUsage(slot: script.slot), taken.insert(script.slot).inserted,
                      buttons[script.slot] == .key(0, usage) else { throw DeluxError("script button \(script.slot)") }
            }
            for macro in macros {
                guard Self.assignableSlots.contains(macro.slot), taken.insert(macro.slot).inserted,
                      buttons[macro.slot] == .macro else { throw DeluxError("macro button \(macro.slot)") }
                _ = try DeluxPacket.macro(macro)
            }
            for (slot, action) in buttons.enumerated() where action == .macro {
                guard macros.contains(where: { $0.slot == slot }) else { throw DeluxError("button \(slot) has no macro") }
            }
            return nil
        } catch {
            return (error as? DeluxError)?.message ?? "\(error)"
        }
    }
}

struct DeluxError: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

enum DeluxPacket {
    static func checksum<S: Sequence>(_ bytes: S) -> [UInt8] where S.Element == UInt8 {
        let sum = bytes.reduce(UInt16(0)) { $0 &+ UInt16($1) }
        return [UInt8(sum >> 8), UInt8(sum & 0xFF)]
    }

    /// Report-4 frames for the receiver: `04, len+5, index, data, checksum, zeros`.
    static func frames(_ inner: [UInt8]) -> [[UInt8]] {
        stride(from: 0, to: inner.count, by: 59).enumerated().map { index, start in
            let chunk = inner[start..<min(start + 59, inner.count)]
            var frame: [UInt8] = [0x04, UInt8(chunk.count + 5), UInt8(index)] + chunk
            frame += checksum(frame)
            return frame + [UInt8](repeating: 0, count: 64 - frame.count)
        }
    }

    /// Feature reports for the mouse on its cable; the report id is the command.
    static func wiredReports(_ inner: [UInt8]) throws -> [[UInt8]] {
        guard let command = inner.first else { throw DeluxError("empty packet") }
        if command == 0x09 {
            let body = Array(inner.dropFirst(3))
            return stride(from: 0, to: body.count, by: 60).enumerated().map { index, start in
                var report: [UInt8] = [0x09, 0x40, inner[2], UInt8(index)] + body[start..<min(start + 60, body.count)]
                report += [UInt8](repeating: 0, count: 64 - report.count)
                return report
            }
        }
        guard let length = [0x04: 52, 0x05: 13, 0x06: 9, 0x08: 59, 0x0C: 6][Int(command)],
              inner.count >= length else { throw DeluxError("command \(command) has no cable form") }
        return [Array(inner.prefix(length))]
    }

    static func sensor(_ p: DeluxProfile) throws -> [UInt8] {
        guard p.stages.count == 8,
              p.stages.allSatisfy({ (50...26000).contains($0.dpi) && $0.dpi % 50 == 0 && $0.color.count == 3 })
        else { throw DeluxError("DPI: 50 to 26000 in steps of 50") }
        guard (1...8).contains(p.currentStage), p.stages[p.currentStage - 1].enabled, (0...1).contains(p.lod)
        else { throw DeluxError("current DPI stage is off") }
        var out = [UInt8](repeating: 0, count: 0x38)
        out[0] = 0x04; out[1] = 0x38; out[2] = 0x01
        out[3] = UInt8(p.lod)
        out[4] = p.ripple ? 1 : 0
        out[6] = p.angleSnap ? 1 : 0
        out[7] = p.motionSync ? 1 : 0
        for (i, stage) in p.stages.enumerated() {
            if stage.enabled { out[5] |= 1 << UInt8(i) }
            let value = stage.dpi / 50 - 1
            out[8 + i] = UInt8(value & 0xFF)
            out[16 + i] = UInt8(value >> 8)
            out.replaceSubrange((25 + i * 3)..<(28 + i * 3), with: stage.color)
        }
        out[24] = UInt8(p.currentStage)
        out[49] = 0x03
        out.replaceSubrange(50..<52, with: checksum(out[3..<50]))
        return out
    }

    /// One-hot rate code, used by the command and by the mouse's report.
    static let pollingCodes: [Int: UInt8] = [125: 0x20, 250: 0x10, 500: 0x08, 1000: 0x04,
                                             2000: 0x02, 4000: 0x01, 8000: 0x40]

    static func polling(_ rate: Int) throws -> [UInt8] {
        guard let code = pollingCodes[rate] else { throw DeluxError("polling") }
        return [0x06, 0x09, 0x01, code, ~code, 0, 0, 0, 0]
    }

    static func powerLight(_ p: DeluxProfile) throws -> [UInt8] {
        guard (0...11).contains(p.lightMode), (4...8).contains(p.breathSpeed), (1...8).contains(p.brightness),
              (1...20).contains(p.sleepMinutes), (2...50).contains(p.debounceMs), p.debounceMs % 2 == 0,
              p.color.count == 3 else { throw DeluxError("light or power value out of range") }
        let brightness = p.lightMode == 1 || p.lightMode == 9 ? p.brightness : 8
        let sleep = UInt8(p.sleepMinutes)
        var out = [UInt8](repeating: 0, count: 0x0F)
        out[0] = 0x05; out[1] = 0x0F; out[2] = 0x01
        out[3] = UInt8(p.lightMode) << 4
        out[4] = (sleep & 0xF0) | UInt8(9 - p.breathSpeed)
        out[5] = ((sleep & 0x0F) << 4) | UInt8(brightness)
        out.replaceSubrange(6..<9, with: p.color)
        out[9] = 2
        out[10] = UInt8(p.debounceMs / 2)
        out.replaceSubrange(11..<13, with: checksum(out[3..<11]))
        return out
    }

    static func buttons(_ map: [DeluxAction]) throws -> [UInt8] {
        // Slot 0 stays left click so the mouse always has a primary button.
        guard map.count == DeluxProfile.slotCount, map[0] == .left else { throw DeluxError("left click is fixed") }
        var out = [UInt8](repeating: 0, count: 0x3B)
        out[0] = 0x08; out[1] = 0x3B; out[2] = 0x01
        for (i, action) in map.enumerated() {
            let bytes = action == .macro ? [0x12, 0, UInt8(i + 1)] : [action.code, action.b1, action.b2]
            out.replaceSubrange((3 + i * 3)..<(6 + i * 3), with: bytes)
        }
        out.replaceSubrange(57..<59, with: checksum(out[3..<57]))
        return out
    }

    /// Nearest delay the firmware can store: odd multiples of 10 ms.
    static func snapDelay(_ ms: Int) -> Int {
        let tens = max((min(ms, 1270) + 5) / 10, 1)
        let odd = tens % 2 == 1 ? tens : (ms >= tens * 10 ? tens + 1 : tens - 1)
        return min(max(odd, 1), 127) * 10
    }

    /// Rejects anything that could leave a key stuck down.
    static func macro(_ m: DeluxMacro) throws -> [UInt8] {
        guard (1..<DeluxProfile.slotCount).contains(m.slot), (1...46).contains(m.steps.count)
        else { throw DeluxError("macro needs 1 to 46 actions") }
        let mode: UInt8, loops: UInt8
        switch m.mode {
        case .times(let n):
            guard (1...255).contains(n) else { throw DeluxError("macro repeat") }
            (mode, loops) = (0, UInt8(n))
        case .untilKeyPressed: (mode, loops) = (1, 1)
        case .whileHeld: (mode, loops) = (2, 1)
        }
        var out = [UInt8](repeating: 0, count: 0x6F)
        out[0] = 0x09; out[1] = 0x6F; out[2] = UInt8(m.slot + 1); out[3] = mode
        out[7] = loops; out[8] = UInt8(m.steps.count)
        var held = Set<UInt8>()
        for (i, step) in m.steps.enumerated() {
            guard (0x04...0xE7).contains(step.code) || (0xF1...0xF5).contains(step.code),
                  snapDelay(step.delayMs) == step.delayMs else { throw DeluxError("macro action \(i + 1)") }
            let valid = step.down ? held.insert(step.code).inserted : held.remove(step.code) != nil
            guard valid else { throw DeluxError("macro presses and releases do not match") }
            out[9 + i * 2] = (step.down ? 0x01 : 0x81) | UInt8(step.delayMs / 10)
            out[10 + i * 2] = step.code
        }
        guard held.isEmpty else { throw DeluxError("macro leaves a key down") }
        out.replaceSubrange(0x6D..<0x6F, with: checksum(out[3..<0x6D]))
        return out
    }

    static let factoryReset: [UInt8] = [0x0C, 0x0A, 0x01, 0xFE, 0x01, 0xFE, 0, 0, 0, 0]
}

enum DeluxBattery: Equatable { case discharging, charging, full, unknown }

enum DeluxEvent: Equatable {
    case battery(DeluxBattery, Int)
    case stage(Int)
    case polling(Int?)
    case light(Int)
    case other

    /// An input report `03, model, type, v0, v1`; nil for anything else.
    static func parse(_ report: [UInt8]) -> (model: UInt8, event: DeluxEvent)? {
        guard report.count >= 5, report[0] == 0x03 else { return nil }
        let v0 = report[3], level = min(Int(report[4]), 100)
        let event: DeluxEvent
        switch report[2] {
        case 0x40, 0x41:
            switch v0 {
            case 1: event = .battery(.discharging, level)
            case 2: event = .battery(.full, 100)
            case 3: event = .battery(.charging, level)
            default: event = .battery(.unknown, level)
            }
        case 0x10: event = .stage(Int(v0))
        case 0x20: event = .polling(DeluxPacket.pollingCodes.first { $0.value == v0 }?.key)
        case 0x70: event = .light(Int(v0))
        default: event = .other
        }
        return (report[1], event)
    }
}
