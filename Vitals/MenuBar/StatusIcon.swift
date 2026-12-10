import AppKit
import SwiftUI
import VitalsCore

/// The menu bar icon: a heartbeat glyph with a dot in the level's colour. The dot is missing
/// until the first diagnosis.
///
/// A bare coloured dot would look like the menu bar's camera and microphone indicators, so the
/// dot sits on the glyph. Menu bar labels drop colour from SwiftUI views, so the icon is a
/// non-template image; its glyph is drawn in the label colour of the menu bar's appearance.
struct StatusIcon: View {
    let level: Level?

    var body: some View {
        Image(nsImage: Self.image(for: level))
    }

    private static var images: [Level?: NSImage] = [:]

    static func image(for level: Level?) -> NSImage {
        if let image = images[level] { return image }
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))
        let glyph = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        let glyphSize = glyph?.size ?? NSSize(width: 18, height: 14)
        let dot: CGFloat = 7
        let size = NSSize(width: ceil(glyphSize.width + dot / 2), height: max(ceil(glyphSize.height), 16))
        let color = level?.nsColor
        // Drawn on demand, so the glyph follows the menu bar's light or dark appearance.
        let image = NSImage(size: size, flipped: false) { rect in
            glyph?.draw(in: NSRect(
                x: 0, y: (rect.height - glyphSize.height) / 2, width: glyphSize.width, height: glyphSize.height))
            if let color {
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.width - dot, y: 0, width: dot, height: dot)).fill()
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = description(level)
        images[level] = image
        return image
    }

    private static func description(_ level: Level?) -> String {
        switch level {
        case nil: String(localized: "Vitals: checking", comment: "Menu bar icon for VoiceOver before the first diagnosis.")
        case .ok: String(localized: "Vitals: all good", comment: "Menu bar icon for VoiceOver.")
        case .warning: String(localized: "Vitals: warning", comment: "Menu bar icon for VoiceOver.")
        case .critical: String(localized: "Vitals: Mac is slow", comment: "Menu bar icon for VoiceOver.")
        }
    }
}
