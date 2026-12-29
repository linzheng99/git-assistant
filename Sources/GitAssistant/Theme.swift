import AppKit
import GitCore

extension NSColor {
    convenience init(_ rgb: Int, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xff) / 255,
                  green: CGFloat((rgb >> 8) & 0xff) / 255,
                  blue: CGFloat(rgb & 0xff) / 255, alpha: alpha)
    }
}

enum Ink {
    static let canvas = NSColor(0x262629)
    static let sidebarGradient = [NSColor(0x303032), NSColor(0x232325), NSColor(0x1F1F21)]
    static let panel = NSColor(0x323235)
    static let surface = NSColor(0x323235)
    static let button = NSColor(0x38383B)
    static let border = NSColor(0x49494D)
    static let rule = NSColor(0x48484C)
    static let text = NSColor(0xF4F4F6)
    static let body = NSColor(0xD5D5D9)
    static let muted = NSColor(0xB4B4BB)
    static let brand = NSColor(0xFFB45D)
    static let accent = NSColor(0x63B5FF)
    static let strong = NSColor(0x0A84FF)
    static let selection = NSColor(0x254569)
    static let pink = NSColor(0xFF839D)
    static let good = NSColor(0x74DBA1)
    static let tiles: [(Int, Int)] = [
        (0x518DFF, 0x3168F3), (0x8B68FF, 0x603EF2), (0x64CC8C, 0x35A978),
        (0xF879A0, 0xE8487B), (0x717BFF, 0x4550F2), (0x41C3D0, 0x2788AC),
        (0xB576F1, 0x9050D7), (0x659AD3, 0x4D69BB)
    ]
    static func category(_ kind: String) -> NSColor {
        switch kind {
        case "feat": return NSColor(0x69D99B)
        case "fix": return NSColor(0xFF895D)
        case "refactor": return NSColor(0xB192FA)
        case "style": return NSColor(0x71B6FF)
        case "docs": return NSColor(0x71DAD7)
        case "test": return NSColor(0xEAB2FF)
        case "perf": return NSColor(0xB4D576)
        case "revert": return NSColor(0xFF9F90)
        case "chore": return NSColor(0x95AAD5)
        case "ci", "build": return NSColor(0x8EC2CC)
        case "merge": return NSColor(0x8B99F6)
        default: return NSColor(0xAFB5C9)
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
                     _ align: NSTextAlignment = .left, mode: NSLineBreakMode = .byTruncatingTail) {
        guard r.width > 1, r.height > 1, !string.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = mode
        let attr = NSAttributedString(string: string, attributes:
            [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let height = ceil(attr.size().height)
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
