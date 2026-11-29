import AppKit

/// The menu bar glyph: a monitor outline with a stand. Light shows an empty screen, Dark a
/// filled one, and missing Input Monitoring an outline with "!" in the screen, which wins over
/// the others. SF Symbols has no filled `display`, so all are drawn here to match. A template
/// image, so it follows the menu bar's appearance.
enum StatusIcon {
    static func image(dark: Bool, needsInputMonitoring: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            // Screen: 16 x 11 pt, its bottom edge 5 pt up to leave room for the stand.
            let screen = NSRect(x: 1, y: 5, width: 16, height: 11)
            if dark && !needsInputMonitoring {
                NSBezierPath(roundedRect: screen, xRadius: 2, yRadius: 2).fill()
            } else {
                let outline = NSBezierPath(roundedRect: screen.insetBy(dx: 0.75, dy: 0.75), xRadius: 1.5, yRadius: 1.5)
                outline.lineWidth = 1.5
                outline.stroke()
            }
            if needsInputMonitoring {
                // "!": a bar and a dot, centred in the screen.
                NSBezierPath(roundedRect: NSRect(x: 8, y: 10, width: 2, height: 4), xRadius: 1, yRadius: 1).fill()
                NSBezierPath(ovalIn: NSRect(x: 8, y: 7, width: 2, height: 2)).fill()
            }
            // Neck and base.
            NSRect(x: 8, y: 2.5, width: 2, height: 2.5).fill()
            NSBezierPath(roundedRect: NSRect(x: 5, y: 1.5, width: 8, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}
