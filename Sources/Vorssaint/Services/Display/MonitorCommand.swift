// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Fork: every outside request is one of these, so the command line, the
/// Shortcuts actions and the hotkeys behave the same.
@MainActor
enum MonitorCommand {
    static let help = """
    list
    brightness <screen|all> [0-100|+N|-N]
    volume <screen|all> [0-100|+N|-N|mute]
    hdr <screen> on|off
    extra on|off|<10-100>
    input <screen> <hdmi1|hdmi2|dp1|dp2|usbc|number>
    adjust <screen> contrast|gamma|gain|warmth <value>
    adjust <screen> invert on|off
    adjust <screen> reset
    disconnect <screen> | connect <screen>
    preset [name]
    <screen> is a number from `list`, part of its name, or `main`.
    """

    /// A level written as "40", "+10" or "-10", as a fraction.
    nonisolated static func level(_ text: String, from current: Double) -> Double? {
        guard let value = Double(text), value.isFinite else { return nil }
        let relative = text.hasPrefix("+") || text.hasPrefix("-")
        return min(max((relative ? current * 100 : 0) + value, 0), 100) / 100
    }

    private static func matches(_ word: String) -> [BrightnessDisplay] {
        let displays = BrightnessService.shared.displays
        if word == "all" { return displays.filter(\.isActive) }
        if word == "main" { return displays.filter { $0.id == CGMainDisplayID() } }
        if let number = Int(word), number > 0, displays.indices.contains(number - 1) { return [displays[number - 1]] }
        return Array(displays.filter { $0.label.localizedCaseInsensitiveContains(word) }.prefix(1))
    }

    static func run(_ words: [String]) -> ControlSocket.Reply {
        func ok(_ text: String = "ok") -> ControlSocket.Reply { .init(ok: true, text: text) }
        func no(_ text: String) -> ControlSocket.Reply { .init(ok: false, text: text) }
        let service = BrightnessService.shared
        guard let verb = words.first else { return ok(help) }
        let rest = Array(words.dropFirst())

        switch verb {
        case "list":
            return ok(service.displays.enumerated().map { index, display in
                var line = "\(index + 1). \(display.label)"
                line += display.isActive ? "  brightness \(Int((display.brightness * 100).rounded()))" : "  off"
                if let audio = display.audio { line += "  volume \(Int((audio.volume * 100).rounded()))" }
                return line
            }.joined(separator: "\n"))
        case "preset":
            let presets = MonitorPreset.all()
            guard let name = rest.first else { return ok(presets.map(\.name).joined(separator: "\n")) }
            guard let preset = presets.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            else { return no("No preset called \(name).") }
            preset.apply()
            return ok()
        case "extra":
            guard let value = rest.first else { return no(help) }
            if value == "on" || value == "off" {
                UserDefaults.standard.set(value == "on", forKey: DefaultsKey.extraBrightnessEnabled)
            } else if let percent = Int(value) {
                UserDefaults.standard.set(min(max(percent, 10), 100), forKey: DefaultsKey.extraBrightnessLevel)
            } else { return no(help) }
            ExtraBrightnessService.shared.syncWithPreferences()
            return ok()
        default:
            break
        }

        guard let word = rest.first else { return no(help) }
        let found = matches(word)
        guard !found.isEmpty else { return no("No screen matches \(word).") }
        let value = rest.count > 1 ? rest[1] : nil

        switch verb {
        case "brightness":
            guard let value else { return ok(found.map { "\(Int(($0.brightness * 100).rounded()))" }.joined(separator: "\n")) }
            for display in found {
                guard let level = level(value, from: display.brightness) else { return no(help) }
                service.setBrightness(level, for: display.id, showOSD: true)
            }
        case "volume":
            guard let value else { return no(help) }
            var changed = false
            for display in found {
                guard let audio = display.audio else { continue }
                let change: BrightnessSupport.SpeakerChange
                if value == "mute" { change = .toggleMute }
                else if let level = level(value, from: audio.volume) { change = .set(volume: level, muted: false) }
                else { return no(help) }
                service.requestSpeakers(change, target: audio.target)
                changed = true
            }
            if !changed { return no("That screen has no speakers to set.") }
        case "hdr":
            guard value == "on" || value == "off" else { return no(help) }
            for display in found where !MonitorControl.setHDR(value == "on", for: display.id) {
                return no("HDR is not available there.")
            }
        case "input":
            let names: [String: UInt16] = ["hdmi1": 0x11, "hdmi2": 0x12, "dp1": 0x0F, "dp2": 0x10, "usbc": 0x1B]
            guard let value, let code = names[value.lowercased()] ?? UInt16(value) else { return no(help) }
            for display in found { service.forkSendVCP(0x60, value: code, to: display.id) { _ in } }
        case "adjust":
            guard let value else { return no(help) }
            for display in found {
                if service.forkDimsWithGamma(display.id) { return no("Brightness already draws on that screen.") }
                var picture = PictureAdjuster.shared.adjustment(for: display.id)
                if value == "reset" { picture = PictureAdjustment() }
                else if value == "invert", rest.count > 2, ["on", "off"].contains(rest[2]) { picture.inverted = rest[2] == "on" }
                else {
                    // The ranges of the sliders.
                    let keys: [String: (WritableKeyPath<PictureAdjustment, Double>, ClosedRange<Double>)] = [
                        "contrast": (\.contrast, -50...50), "gamma": (\.gamma, -50...50),
                        "gain": (\.gain, -40...40), "warmth": (\.warmth, 0...100)]
                    guard let (key, range) = keys[value], rest.count > 2, let amount = Double(rest[2]),
                          amount.isFinite else { return no(help) }
                    picture[keyPath: key] = min(max(amount, range.lowerBound), range.upperBound)
                }
                picture.apply(to: display.id)
                MonitorMemory.remember(picture: picture, for: display.id)
            }
        case "disconnect":
            guard ForkMonitor.turnOff(found.filter(\.isActive)) else {
                return no("That screen cannot be switched off: one screen has to stay on.")
            }
        case "connect":
            for display in found where !display.isActive {
                guard service.canToggleDisplay(display) else { return no("That screen cannot be switched.") }
                service.toggleDisplay(display)
            }
        default:
            return no(help)
        }
        return ok()
    }
}
