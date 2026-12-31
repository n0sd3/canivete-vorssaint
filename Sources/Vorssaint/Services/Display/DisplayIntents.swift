// SPDX-License-Identifier: GPL-3.0-or-later
import AppIntents

/// Fork: the actions the Shortcuts app lists. Each one sends the same words
/// the command line would.
struct DisplayIntentError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

struct ApplyPresetIntent: AppIntent {
    static let title: LocalizedStringResource = "Apply display preset"
    @Parameter(title: "Preset name") var name: String
    func perform() async throws -> some IntentResult { try await send(["preset", name]) }
}

struct SetBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Set display brightness"
    @Parameter(title: "Display", default: "all") var display: String
    @Parameter(title: "Percent", inclusiveRange: (0, 100)) var percent: Int
    func perform() async throws -> some IntentResult { try await send(["brightness", display, "\(percent)"]) }
}

struct SetVolumeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set monitor volume"
    @Parameter(title: "Display", default: "all") var display: String
    @Parameter(title: "Percent", inclusiveRange: (0, 100)) var percent: Int
    func perform() async throws -> some IntentResult { try await send(["volume", display, "\(percent)"]) }
}

struct SetHDRIntent: AppIntent {
    static let title: LocalizedStringResource = "Set HDR"
    @Parameter(title: "Display", default: "main") var display: String
    @Parameter(title: "On") var on: Bool
    func perform() async throws -> some IntentResult { try await send(["hdr", display, on ? "on" : "off"]) }
}

struct SetExtraBrightnessIntent: AppIntent {
    static let title: LocalizedStringResource = "Set extra brightness"
    @Parameter(title: "On") var on: Bool
    func perform() async throws -> some IntentResult { try await send(["extra", on ? "on" : "off"]) }
}

struct SetInputIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch monitor input"
    @Parameter(title: "Display", default: "main") var display: String
    @Parameter(title: "Input (hdmi1, hdmi2, dp1, dp2, usbc)") var input: String
    func perform() async throws -> some IntentResult { try await send(["input", display, input]) }
}

struct SetPictureIntent: AppIntent {
    static let title: LocalizedStringResource = "Adjust picture"
    @Parameter(title: "Display", default: "main") var display: String
    @Parameter(title: "Setting (contrast, gamma, gain, warmth)") var setting: String
    @Parameter(title: "Value") var value: Double
    func perform() async throws -> some IntentResult { try await send(["adjust", display, setting, "\(value)"]) }
}

struct ConnectDisplayIntent: AppIntent {
    static let title: LocalizedStringResource = "Connect or disconnect display"
    @Parameter(title: "Display") var display: String
    @Parameter(title: "Connected") var connected: Bool
    func perform() async throws -> some IntentResult {
        try await send([connected ? "connect" : "disconnect", display])
    }
}

/// Off the main actor: the app answers the socket on its main thread.
private func send(_ words: [String]) async throws -> some IntentResult {
    let reply = await Task.detached { ControlSocket.send(words, patience: 8) }.value
    guard reply.ok else { throw DisplayIntentError(message: reply.text) }
    return .result()
}
