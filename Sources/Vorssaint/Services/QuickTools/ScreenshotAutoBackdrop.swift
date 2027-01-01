// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import ImageIO

/// Fork addition: applies the editor's saved backdrop to direct captures.
/// The capture itself stays raw, so the editor never applies it twice.
enum ScreenshotAutoBackdrop {
    /// Set by the app: tells the person a capture went out without its picture.
    nonisolated(unsafe) static var onMissingPicture: (() -> Void)?

    /// What a direct output is rendered with. Turned off, or with nothing to
    /// paint (no backdrop chosen, picture gone), this is the untouched capture.
    static func current(defaults: UserDefaults = .standard)
        -> (style: ScreenshotSupport.BackdropStyle, fill: ScreenshotRenderer.BackdropFill) {
        let plain = ScreenshotSupport.BackdropStyle(kind: .none, cornerRadius: 0)
        guard defaults.bool(forKey: DefaultsKey.screenshotBackdropOnCapture) else {
            return (plain, .none)
        }
        let style = ScreenshotSupport.BackdropStyle
            .decoded(defaults.string(forKey: DefaultsKey.screenshotBackdropStyle))
            .sanitized()
        let fill = fill(for: style)
        if case .none = fill {
            if style.kind == .image { onMissingPicture?() }
            return (plain, .none)
        }
        return (style, fill)
    }

    /// The picture to show, pin or drag: at capture resolution, with the
    /// backdrop when one applies, otherwise the capture's own pixels.
    static func decorated(_ image: CGImage, scale: CGFloat,
                          defaults: UserDefaults = .standard) -> (image: CGImage, scale: CGFloat) {
        let backdrop = current(defaults: defaults)
        if case .none = backdrop.fill { return (image, scale) }
        guard let export = ScreenshotRenderer.renderExport(
            baseImage: image,
            annotations: [],
            blurSources: .none,
            scale: scale,
            annotationShadowsEnabled: false,
            watermark: ScreenshotSupport.WatermarkStyle(),
            watermarkImage: nil,
            style: backdrop.style,
            fill: backdrop.fill,
            downscaleTo1x: false)
        else { return (image, scale) }
        return (export.image, export.scale)
    }

    // Mirrors ScreenshotEditorModel.backdropFill.
    private static func fill(for style: ScreenshotSupport.BackdropStyle)
        -> ScreenshotRenderer.BackdropFill {
        switch style.kind {
        case .none:
            return .none
        case .preset:
            guard let id = style.presetID,
                  let preset = ScreenshotSupport.BackdropID(rawValue: id)
            else { return .none }
            return .colors(preset.stops)
        case .solid, .gradient:
            let colors = (style.colors ?? []).map {
                (red: $0[0], green: $0[1], blue: $0[2])
            }
            return colors.isEmpty ? .none : .colors(colors)
        case .image:
            guard let path = style.imagePath, let image = keptPicture(at: path) else { return .none }
            return .image(image)
        }
    }

    /// Whether the chosen picture is gone and there is no copy to stand in.
    static func isPictureMissing(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: DefaultsKey.screenshotBackdropOnCapture) else { return false }
        let style = ScreenshotSupport.BackdropStyle
            .decoded(defaults.string(forKey: DefaultsKey.screenshotBackdropStyle))
            .sanitized()
        guard style.kind == .image, let path = style.imagePath else { return false }
        return keptPicture(at: path) == nil
    }

    /// The app's own copy of the last picture, so moving or deleting the
    /// original does not silently drop the backdrop. Nil outside a bundle.
    private static var copy: (file: URL, source: URL)? {
        guard let bundle = Bundle.main.bundleIdentifier,
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let folder = support.appendingPathComponent(bundle, isDirectory: true)
        return (folder.appendingPathComponent("Backdrop.image"), folder.appendingPathComponent("Backdrop.source"))
    }

    static func keptPicture(at path: String) -> CGImage? {
        let files = FileManager.default
        if let image = picture(at: path) {
            if let copy, let data = files.contents(atPath: path) {
                do {
                    try files.createDirectory(at: copy.file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if data != files.contents(atPath: copy.file.path) {
                        try? files.removeItem(at: copy.source)
                        try data.write(to: copy.file, options: .atomic)
                    }
                    try Data(path.utf8).write(to: copy.source, options: .atomic)
                } catch { /* The original remains usable. */ }
            }
            return image
        }
        // Only a copy of this very choice may stand in for it.
        guard let copy, (try? String(contentsOf: copy.source, encoding: .utf8)) == path else { return nil }
        return picture(at: copy.file.path)
    }

    private static func picture(at path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
