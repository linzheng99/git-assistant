import AppKit

enum AppAppearance: String, CaseIterable {
    case light, dark, system

    var title: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "跟随系统"
        }
    }

    var appKitAppearance: NSAppearance? {
        switch self {
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        case .system: return nil
        }
    }

    /// Both halves use the same drawing coordinates so the window aligns at the seam.
    func drawPreview(in rect: NSRect, selected: Bool, hovered: Bool) {
        let desktop = box(rect.midX - 53, 5, 106, 66)
        if selected || hovered {
            Draw.rect(desktop.insetBy(dx: -5, dy: -5), .clear, 13,
                      stroke: selected ? Ink.strong : Ink.muted.withAlphaComponent(0.5), width: selected ? 3 : 1.5)
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: desktop, xRadius: 8, yRadius: 8).addClip()
        var transform = AffineTransform()
        transform.translate(x: desktop.minX, y: desktop.minY)
        (transform as NSAffineTransform).concat()
        Self.desktop(dark: self == .dark)
        if self == .system {
            NSBezierPath(rect: box(53, 0, 53, 66)).addClip()
            Self.desktop(dark: true)
        }
        NSGraphicsContext.restoreGraphicsState()
        Draw.text(title, box(0, 79, rect.width, 18), Fonts.ui(12, selected ? .semibold : .medium), Ink.text, .center)
    }

    private static func desktop(dark: Bool) {
        func color(_ light: Int, _ night: Int) -> NSColor { NSColor(dark ? night : light) }
        func wave(_ start: CGFloat, _ end: CGFloat, _ rise: CGFloat, _ top: NSColor, _ bottom: NSColor) {
            let shape = NSBezierPath()
            shape.move(to: NSPoint(x: 0, y: start))
            shape.curve(to: NSPoint(x: 106, y: end), controlPoint1: NSPoint(x: 34, y: start + 15),
                        controlPoint2: NSPoint(x: 68, y: end - rise))
            shape.line(to: NSPoint(x: 106, y: 66))
            shape.line(to: NSPoint(x: 0, y: 66))
            shape.close()
            NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: 90)
        }
        Draw.rect(box(0, 0, 106, 66), color(0x65AEF8, 0x193968))
        wave(5, -1, 6, color(0xBEEDFF, 0x5379AA), color(0x479DF5, 0x163A65))
        wave(24, 20, 8, color(0xDFFAFF, 0x3393A7), color(0x3F99EB, 0x0B4671))
        wave(42, 39, 6, color(0x8BDDFF, 0x20669B), color(0x075CBF, 0x0A1F4F))

        let window = box(14, 9, 78, 48)
        Draw.rect(window.offsetBy(dx: 0, dy: 1.5), NSColor(0x0D2350, alpha: 0.24), 5.5)
        let edge = color(0xDFE4ED, 0x50525A)
        Draw.rect(window, color(0xE7EBF3, 0x42434B), 5.5)
        Draw.rect(box(37, 9, 55, 48), color(0xFFFFFF, 0x262830), 5.5)
        Draw.rect(box(37, 9, 9, 48), color(0xFFFFFF, 0x262830))
        Draw.rect(window, .clear, 5.5, stroke: edge)
        for (index, rgb) in [0xFF6058, 0xFFBB32, 0x29C840].enumerated() {
            Draw.dot(19.5 + CGFloat(index) * 5, 16.5, 1.5, NSColor(rgb))
        }
        let detail = color(0xACB5C4, 0x666975)
        Draw.rect(box(18, 24, 15, 6), NSColor(0x0A8EFF), 2)
        for y: CGFloat in [34, 40, 46] { Draw.rect(box(18, y, 15, 2), detail, 1) }
        Draw.rect(box(43, 17, 20, 2), color(0x838C9E, 0xB6BAC5), 1)
        for y: CGFloat in [23, 38] {
            Draw.rect(box(43, y, 43, 11), color(0xFFFFFF, 0x41434C), 3, stroke: edge)
            Draw.rect(box(46, y + 4.5, 18, 1.5), color(0xAAB4C5, 0x747680), 1)
            let on = y == 23
            Draw.rect(box(74, y + 3, 9, 5), on ? NSColor(0x0A8EFF) : detail, 2.5)
            Draw.dot(on ? 80.5 : 76.5, y + 5.5, 1.5, .white)
        }
    }
}
