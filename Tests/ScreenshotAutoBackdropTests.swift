// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// Fork addition: the backdrop applied to direct captures.
enum ScreenshotAutoBackdropTests {
    static func run(_ suite: TestSuite) {
        let name = "com.vorssaint.tests.autoBackdrop"
        guard let defaults = UserDefaults(suiteName: name),
              let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let capture = context.makeImage()
        else { return suite.expect(false, "auto backdrop fixtures") }
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        func width() -> Int {
            ScreenshotAutoBackdrop.decorated(capture, scale: 1, defaults: defaults).image.width
        }
        var style = ScreenshotSupport.BackdropStyle(kind: .solid, cornerRadius: 0)
        style.colors = [[1, 0, 0]]
        defaults.set(style.encoded(), forKey: DefaultsKey.screenshotBackdropStyle)
        suite.expect(width() == 400, "off keeps the raw capture")

        defaults.set(true, forKey: DefaultsKey.screenshotBackdropOnCapture)
        suite.expect(width() > 400, "on adds the saved backdrop's margin")

        style = ScreenshotSupport.BackdropStyle(kind: .image, cornerRadius: 0.5)
        style.imagePath = "/nonexistent/backdrop.png"
        defaults.set(style.encoded(), forKey: DefaultsKey.screenshotBackdropStyle)
        suite.expect(width() == 400, "a vanished picture keeps the raw capture")
        if case .none = ScreenshotAutoBackdrop.current(defaults: defaults).fill {
            suite.expect(ScreenshotAutoBackdrop.current(defaults: defaults).style.cornerRadius == 0,
                         "a vanished picture does not round the capture")
        } else {
            suite.expect(false, "a vanished picture paints nothing")
        }
        suite.expect(Defaults.registeredDefaults[DefaultsKey.screenshotBackdropOnCapture] as? Bool == false,
                     "backdrop on capture starts off")
        suite.expect(SettingsBackupSupport.exportKeys().contains(DefaultsKey.screenshotBackdropOnCapture),
                     "backdrop on capture is backed up")
    }
}
