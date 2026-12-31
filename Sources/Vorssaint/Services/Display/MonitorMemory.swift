// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Fork: what macOS forgets after a restart, a wake or a reconnect: the colour
/// format, the picture adjustment and the virtual screens.
@MainActor
enum MonitorMemory {
    private static let pictureKey = "forkPictureAdjustments"
    private static let colorKey = "forkColorFormats"
    private static let virtualKey = "forkVirtualScreens"
    /// Set while restoring, so a restore that takes the app down is not retried.
    private static let restoringKey = "forkRestoring"

    private static func dictionary(_ key: String) -> [String: Any] {
        UserDefaults.standard.dictionary(forKey: key) ?? [:]
    }

    static func remember(picture: PictureAdjustment, for id: CGDirectDisplayID) {
        var all = dictionary(pictureKey)
        all[MonitorControl.uuid(of: id)] = picture.isNeutral ? nil
            : [picture.contrast, picture.gamma, picture.gain, picture.warmth, picture.inverted ? 1 : 0]
        UserDefaults.standard.set(all, forKey: pictureKey)
    }

    static func colorFormat(for id: CGDirectDisplayID) -> String? {
        dictionary(colorKey)[MonitorControl.uuid(of: id)] as? String
    }

    static func remember(colorFormat title: String?, for id: CGDirectDisplayID) {
        var all = dictionary(colorKey)
        all[MonitorControl.uuid(of: id)] = title
        UserDefaults.standard.set(all, forKey: colorKey)
    }

    static func rememberVirtualScreens() {
        UserDefaults.standard.set(VirtualScreens.shared.items.map { [$0.width, $0.height, Int($0.refresh)] },
                                  forKey: virtualKey)
    }

    static func restoreVirtualScreens() {
        for size in UserDefaults.standard.array(forKey: virtualKey) as? [[Int]] ?? [] where size.count == 3 {
            _ = VirtualScreens.shared.add(width: size[0], height: size[1], refresh: Double(size[2]))
        }
    }

    private static var tries: [String: [Date]] = [:]

    /// A monitor can drop out and come back because of the format itself.
    /// Three goes a minute end that circle.
    private static func mayTry(_ uuid: String) -> Bool {
        let recent = (tries[uuid] ?? []).filter { $0.timeIntervalSinceNow > -60 }
        guard recent.count < 3 else { return false }
        tries[uuid] = recent + [Date()]
        return true
    }

    static func restoreScreens(only selected: Set<String>? = nil) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: restoringKey) else {
            defaults.set(false, forKey: restoringKey)
            return
        }
        defaults.set(true, forKey: restoringKey)
        for screen in MonitorControl.screens() where selected?.contains(screen.uuid) ?? true {
            if let title = dictionary(colorKey)[screen.uuid] as? String,
               let formats = MonitorControl.colorFormats(screen.id),
               let wanted = formats.all.first(where: { $0.title == title }), wanted.id != formats.current,
               mayTry(screen.uuid) {
                _ = MonitorControl.setColorFormat(wanted)
            }
            if let values = dictionary(pictureKey)[screen.uuid] as? [Double], values.count == 5,
               !BrightnessService.shared.forkDimsWithGamma(screen.id) {
                PictureAdjustment(contrast: values[0], gamma: values[1], gain: values[2], warmth: values[3],
                                  inverted: values[4] == 1).apply(to: screen.id)
            }
        }
        defaults.set(false, forKey: restoringKey)
    }
}
