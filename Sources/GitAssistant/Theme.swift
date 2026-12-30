import AppKit
import GitCore

extension NSColor {
    convenience init(_ rgb: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                  green: CGFloat((rgb >> 8) & 0xff) / 255,
                  blue: CGFloat(rgb & 0xff) / 255, alpha: alpha)
    }

    /// Resolve in the drawing appearance of the receiving view, including system changes.
    convenience init(light: NSColor, dark: NSColor) {
        self.init(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    convenience init(light: Int, dark: Int) {
        self.init(light: NSColor(light), dark: NSColor(dark))
    }
}

enum AccentTheme: String, CaseIterable {
    case blue, purple, pink, orange, green, teal

    struct Palette {
        let name: String
        let accent, strong, selection, top, bottom, hover, highlight: NSColor

        init(_ name: String, _ accent: Int, _ strong: Int, _ selection: Int, lightText: Int, lightFill: Int) {
            self.name = name
            highlight = NSColor(accent)
            self.accent = NSColor(light: lightText, dark: accent)
            let day = NSColor(lightFill), night = NSColor(strong)
            self.strong = NSColor(light: day, dark: night)
            let tint = day.blended(withFraction: 0.89, of: .white) ?? day
            self.selection = NSColor(light: tint, dark: NSColor(selection))
            func shade(_ amount: CGFloat, _ color: NSColor) -> NSColor {
                NSColor(light: day.blended(withFraction: amount, of: color) ?? day,
                        dark: night.blended(withFraction: amount, of: color) ?? night)
            }
            top = shade(0.08, .white)
            bottom = shade(0.08, .black)
            hover = shade(0.15, .white)
        }
    }

    var palette: Palette {
        switch self {
        case .blue:   return Palette("蓝色", 0x63B5FF, 0x0A84FF, 0x254569, lightText: 0x075EBF, lightFill: 0x006CD9)
        case .purple: return Palette("紫色", 0xC0A0FF, 0x8954E8, 0x463364, lightText: 0x7033B9, lightFill: 0x7841D4)
        case .pink:   return Palette("粉色", 0xFF9BCD, 0xD23B84, 0x60324C, lightText: 0xAA1A60, lightFill: 0xC32471)
        case .orange: return Palette("橙色", 0xFFB467, 0xD56712, 0x64412C, lightText: 0xA54300, lightFill: 0xB54B00)
        case .green:  return Palette("绿色", 0x7BDD99, 0x238948, 0x28543A, lightText: 0x137139, lightFill: 0x14793C)
        case .teal:   return Palette("青色", 0x6BDDD8, 0x008485, 0x225253, lightText: 0x006B6C, lightFill: 0x007478)
        }
    }
}

enum Ink {
    static let canvas = NSColor(light: 0xF8F8FA, dark: 0x262629)
    static let sidebarGradient = [NSColor(light: 0xF1F3F7, dark: 0x303032),
                                  NSColor(light: 0xEDEFF3, dark: 0x232325),
                                  NSColor(light: 0xE7E9EF, dark: 0x1F1F21)]
    static let panel = NSColor(light: 0xFFFFFF, dark: 0x323235)
    static let surface = panel
    static let button = NSColor(light: 0xFFFFFF, dark: 0x38383B)
    static let buttonHover = NSColor(light: 0xEEEEF2, dark: 0x454549)
    static let border = NSColor(light: 0xD9D9E0, dark: 0x49494D)
    static let rule = NSColor(light: 0xE0E1E6, dark: 0x48484C)
    static let overlay = NSColor(light: .black, dark: .white)
    static let text = NSColor(light: 0x1C1C20, dark: 0xF4F4F6)
    static let body = NSColor(light: 0x42434C, dark: 0xD5D5D9)
    static let muted = NSColor(light: 0x62636D, dark: 0xB4B4BB)
    static let brand = NSColor(light: 0xA04A04, dark: 0xFFB45D)
    static var theme: AccentTheme = .blue { didSet { palette = theme.palette } }
    private(set) static var palette = theme.palette
    static var accent: NSColor { palette.accent }
    static var strong: NSColor { palette.strong }
    static var selection: NSColor { palette.selection }
    static let pink = NSColor(light: 0xBC2246, dark: 0xFF839D)
    static let good = NSColor(light: 0x117241, dark: 0x74DBA1)
    static let tiles: [(Int, Int)] = [
        (0x518DFF, 0x3168F3), (0x8B68FF, 0x603EF2), (0x64CC8C, 0x35A978),
        (0xF879A0, 0xE8487B), (0x717BFF, 0x4550F2), (0x41C3D0, 0x2788AC),
        (0xB576F1, 0x9050D7), (0x659AD3, 0x4D69BB)
    ]
    static func category(_ kind: String) -> NSColor {
        switch kind {
        case "feat": return NSColor(light: 0x087344, dark: 0x69D99B)
        case "fix": return NSColor(light: 0xA93E13, dark: 0xFF895D)
        case "refactor": return NSColor(light: 0x6533AC, dark: 0xB192FA)
        case "style": return NSColor(light: 0x075FB1, dark: 0x71B6FF)
        case "docs": return NSColor(light: 0x006A70, dark: 0x71DAD7)
        case "test": return NSColor(light: 0x8F2E9B, dark: 0xEAB2FF)
        case "perf": return NSColor(light: 0x496A10, dark: 0xB4D576)
        case "revert": return NSColor(light: 0xB02B38, dark: 0xFF9F90)
        case "chore": return NSColor(light: 0x415B88, dark: 0x95AAD5)
        case "ci", "build": return NSColor(light: 0x326471, dark: 0x8EC2CC)
        case "merge": return NSColor(light: 0x3B48A9, dark: 0x8B99F6)
        default: return NSColor(light: 0x51596C, dark: 0xAFB5C9)
        }
    }
}

enum Fonts {
    static let resources: URL = {
        let r = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        if FileManager.default.fileExists(atPath: r.appendingPathComponent("Squirrel.png").path) { return r }
        #if DEBUG
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources")
        #else
        return r
        #endif
    }()
    static let logo = NSImage(contentsOf: resources.appendingPathComponent("Squirrel.png"))
    static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: size, weight: weight)
    }
    static func mono(_ size: CGFloat) -> NSFont { NSFont.monospacedSystemFont(ofSize: size, weight: .regular) }
}

extension String {
    var oneLine: String {
        replacingOccurrences(of: "\r", with: "␍").replacingOccurrences(of: "\n", with: "⏎")
            .replacingOccurrences(of: "\t", with: "  ")
    }
    var folderName: String { URL(fileURLWithPath: self).lastPathComponent.oneLine }
}

enum Draw {
    static func gradient(_ r: NSRect, from: NSColor, to: NSColor, radius: CGFloat) {
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGradient(starting: from, ending: to)?.draw(in: path, angle: 90)
    }
    static func projectIcon(_ name: String, index: Int, in r: NSRect) {
        let colors = Ink.tiles[max(0,index) % Ink.tiles.count]
        let radius = r.width * 0.27
        gradient(r, from: NSColor(colors.0), to: NSColor(colors.1), radius: radius)
        rect(r, .clear, radius, stroke: NSColor.white.withAlphaComponent(0.13))
        text(String(name.prefix(1)).uppercased(), r, Fonts.ui(r.width * 0.55, .semibold), .white, .center)
    }
    static func rect(_ area: NSRect, _ fill: NSColor, _ radius: CGFloat = 0,
                     stroke: NSColor? = nil, width: CGFloat = 1) {
        guard area.width > 0, area.height > 0 else { return }
        let inset: CGFloat = stroke == nil ? 0 : width / 2
        let p = NSBezierPath(roundedRect: area.insetBy(dx: inset, dy: inset),
                             xRadius: max(0, radius - inset), yRadius: max(0, radius - inset))
        fill.setFill()
        p.fill()
        if let stroke {
            p.lineWidth = width
            stroke.setStroke()
            p.stroke()
        }
    }
    static func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: NSColor, ring: NSColor? = nil, width: CGFloat = 1) {
        rect(NSRect(x: x-r, y: y-r, width: r*2, height: r*2), color, r, stroke: ring, width: width)
    }
    static func line(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, color: NSColor = Ink.rule, width: CGFloat = 1) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: y))
        path.line(to: NSPoint(x: x2, y: y2))
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }
    static func width(_ string: String, _ font: NSFont) -> CGFloat {
        ceil((string as NSString).size(withAttributes: [.font: font]).width)
    }
    static func text(_ string: String, _ r: NSRect, _ font: NSFont, _ color: NSColor = Ink.text,
                     _ align: NSTextAlignment = .left, mode: NSLineBreakMode = .byTruncatingTail,
                     measuredHeight: CGFloat? = nil) {
        guard r.width > 1, r.height > 1, !string.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = mode
        let attr = NSAttributedString(string: string, attributes:
            [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let height = measuredHeight ?? ceil(attr.size().height)
        attr.draw(in: NSRect(x: r.minX, y: floor(r.midY - height / 2), width: r.width, height: height + 1))
    }
    static func icon(_ name: String, _ r: NSRect, _ color: NSColor = Ink.body,
                     weight: NSFont.Weight = .medium) {
        guard r.width > 0, r.height > 0 else { return }
        if name == "git-branch" { drawBranch(r, color); return }
        if name == "vscode" { drawCode(r); return }
        let cfg = NSImage.SymbolConfiguration(pointSize: min(r.width, r.height), weight: weight)
            .applying(.init(hierarchicalColor: color)).applying(.preferringMonochrome())
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) else { return }
        let f = min(r.width / image.size.width, r.height / image.size.height)
        let w = (image.size.width * f * 2).rounded() / 2
        let h = (image.size.height * f * 2).rounded() / 2
        image.draw(in: NSRect(x: r.midX-w/2, y: r.midY-h/2, width: w, height: h),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    private static func drawBranch(_ r: NSRect, _ color: NSColor) {
        let s = min(r.width, r.height) / 20
        let x = r.midX - 10*s, y = r.midY - 10*s
        func point(_ a: CGFloat, _ b: CGFloat) -> NSPoint { NSPoint(x: x+s*a, y: y+s*b) }
        let p = NSBezierPath()
        p.lineWidth = 1.65*s
        p.move(to: point(5,6.4))
        p.line(to: point(5,13.6))
        p.move(to: point(15,6.4))
        p.curve(to: point(5,13.6), controlPoint1: point(15,12), controlPoint2: point(6,9))
        for (a,b) in [(5,4),(15,4),(5,16)] {
            let c = point(CGFloat(a),CGFloat(b))
            p.appendOval(in: NSRect(x: c.x-2.25*s, y: c.y-2.25*s, width: 4.5*s, height: 4.5*s))
        }
        color.setStroke()
        p.stroke()
    }
    private static func drawCode(_ r: NSRect) {
        let s = min(r.width, r.height) / 24
        func polygon(_ values: [(CGFloat, CGFloat)], _ rgb: Int) {
            let p = NSBezierPath()
            for (i, v) in values.enumerated() {
                let point = NSPoint(x: r.midX + (v.0 - 12)*s, y: r.midY + (v.1 - 12)*s)
                if i == 0 { p.move(to: point) } else { p.line(to: point) }
            }
            p.close()
            NSColor(rgb).setFill()
            p.fill()
        }
        polygon([(1,6),(4,4),(17,14),(17,22),(1,8)], 0x087ACD)
        polygon([(1,16),(17,1),(17,9),(4,20),(1,18)], 0x139EF1)
        polygon([(17,1),(23,4),(23,20),(17,23)], 0x21A8EF)
    }
    static func logo(_ r: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: r.width*0.24, yRadius: r.height*0.24).addClip()
        Fonts.logo?.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1,
                         respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
    }
}

func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(x: x, y: y, width: max(0, w), height: max(0, h))
}

func shortDay(_ date: Date, _ calendar: Calendar, year: Bool = false) -> String {
    let fields = calendar.dateComponents([.year,.month,.day], from: date)
    let prefix = year ? "\(fields.year ?? 0)年" : ""
    return prefix + "\(fields.month ?? 0)月\(fields.day ?? 0)日"
}

func dateCaption(_ span: DateInterval, _ calendar: Calendar, year: Bool = true) -> String {
    let start = span.start, last = span.end.addingTimeInterval(-1)
    let first = shortDay(start,calendar,year:year)
    if calendar.isDate(start,inSameDayAs:last) { return first }
    let sameYear = calendar.isDate(start,equalTo:last,toGranularity:.year)
    let end = calendar.isDate(start,equalTo:last,toGranularity:.month)
        ? "\(calendar.component(.day,from:last))日" : shortDay(last,calendar,year:!sameYear)
    return first+" – "+end
}

func timeOfDay(_ date: Date, _ calendar: Calendar) -> String {
    String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
}
