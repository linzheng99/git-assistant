import AppKit

class Surface: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.size
        super.setFrameSize(newSize)
        if old != newSize { needsDisplay = true; needsLayout = true }
    }
}

class ActionButton: NSButton {
    var handler: () -> Void = {}
    var renderer: ((NSRect, Bool) -> Void)?
    var hoverRadius: CGFloat = 7
    var showHover = true
    var dimWhenDisabled = true
    private var tracking: NSTrackingArea?
    private(set) var hovered = false { didSet { if oldValue != hovered { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var isOpaque: Bool { false }

    init(_ label: String, action: @escaping () -> Void = {}) {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        setButtonType(.momentaryChange)
        focusRingType = .exterior
        setLabel(label)
        handler = action
        target = self
        self.action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError() }
    func setLabel(_ value: String) {
        setAccessibilityLabel(value)
        identifier = NSUserInterfaceItemIdentifier(value)
    }
    @objc private func fire() {
        if isEnabled { handler() }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let trackingMode: NSTrackingArea.Options = window?.styleMask.contains(.nonactivatingPanel) == true
            ? .activeAlways : .activeInKeyWindow
        let area = NSTrackingArea(rect: .zero, options: [trackingMode,.inVisibleRect,.mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        if let window { hovered = visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(visibleRect, cursor: .pointingHand) }
    }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: hoverRadius, yRadius: hoverRadius).fill()
    }
    override var focusRingMaskBounds: NSRect { bounds }
    override func draw(_ dirtyRect: NSRect) {
        let hot = (hovered || isHighlighted) && isEnabled
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled && dimWhenDisabled { NSGraphicsContext.current?.cgContext.setAlpha(0.42) }
        if hot && showHover { Draw.rect(bounds, Ink.overlay.withAlphaComponent(0.06), hoverRadius) }
        renderer?(bounds, hot)
        if isHighlighted && isEnabled { Draw.rect(bounds, NSColor.black.withAlphaComponent(0.14), hoverRadius) }
        NSGraphicsContext.restoreGraphicsState()
    }
    func configure(_ name: String, icon: String? = nil, style: ButtonStyle = .plain, size: CGFloat = 14,
                   color: @autoclosure @escaping () -> NSColor? = nil, arrow: Bool = false) {
        setLabel(name)
        showHover = style == .plain
        renderer = { r, hot in
            let fg = color() ?? (style == .primary ? .white : Ink.text)
            if style == .primary {
                Draw.rect(r, hot ? Ink.palette.hover : Ink.strong, r.height / 2)
            } else if style == .outlined {
                Draw.rect(r, hot ? Ink.buttonHover : Ink.button, r.height / 2, stroke: Ink.border)
            }
            let font = Fonts.ui(size, style == .primary ? .semibold : .medium)
            let iw: CGFloat = icon == nil ? 0 : size+5
            let aw: CGFloat = arrow ? 23 : 0
            let gap: CGFloat = icon == nil || name.isEmpty ? 0 : 8
            let tw = min(Draw.width(name, font)+1, max(0,r.width-12-iw-gap-aw))
            var x = floor((r.width-tw-iw-gap-aw)/2)
            if let icon {
                Draw.icon(icon, box(x, r.midY-iw/2, iw, iw), fg)
                x += iw+gap
            }
            Draw.text(name, box(x, 0, tw, r.height), font, fg)
            if arrow {
                Draw.icon("chevron.down", box(x+tw+10, r.midY-6, 12,12), fg)
            }
        }
        needsDisplay = true
    }
    func symbol(_ symbol: String, size: CGFloat = 16, color: NSColor = Ink.body) {
        renderer = { r, _ in Draw.icon(symbol, box(r.midX-size/2, r.midY-size/2, size, size), color) }
        needsDisplay = true
    }
}
enum ButtonStyle { case plain, outlined, primary }

final class SearchBox: Surface, NSTextFieldDelegate {
    let input = NSTextField()
    let clear = ActionButton("清空搜索")
    var changed: (String) -> Void = { _ in }
    var moveSelection: ((Int) -> Void)?
    var enter: (() -> Void)?
    var escape: (() -> Void)?
    private var editing = false
    var query: String { input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    init(_ placeholder: String) {
        super.init(frame: .zero)
        input.font = Fonts.ui(13)
        input.focusRingType = .none
        input.textColor = Ink.text
        input.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: Fonts.ui(13), .foregroundColor: Ink.muted])
        input.setAccessibilityLabel(placeholder)
        input.isBordered = false
        input.isBezeled = false
        input.drawsBackground = false
        input.usesSingleLineMode = true
        input.lineBreakMode = .byClipping
        input.cell?.isScrollable = true
        input.delegate = self
        clear.symbol("xmark.circle.fill", size: 15, color: Ink.muted)
        clear.isHidden = true
        clear.handler = { [weak self] in
            self?.replace("")
            self?.focus()
        }
        addSubview(input)
        addSubview(clear)
    }
    required init?(coder: NSCoder) { fatalError() }
    func replace(_ value: String) {
        input.stringValue = value
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    }
    func focus() {
        window?.makeFirstResponder(input)
        input.selectText(nil)
    }
    override func layout() {
        super.layout()
        let h = ceil(input.intrinsicContentSize.height)
        input.frame = box(30, floor((bounds.height-h)/2), bounds.width - (clear.isHidden ? 38 : 59), h)
        clear.frame = box(bounds.width-28, bounds.midY-12, 24, 24)
    }
    override func draw(_ dirtyRect: NSRect) {
        Draw.rect(bounds, NSColor(light:.white.withAlphaComponent(0.75),dark:.black.withAlphaComponent(0.14)), 10,
                  stroke: editing ? Ink.accent : Ink.overlay.withAlphaComponent(0.12), width: editing ? 1.5 : 1)
        Draw.icon("magnifyingglass", box(10,bounds.midY-7.5,15,15), Ink.body, weight: .regular)
    }
    func controlTextDidChange(_ obj: Notification) {
        if (input.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        clear.isHidden = input.stringValue.isEmpty
        needsLayout = true
        changed(query)
    }
    func controlTextDidBeginEditing(_ obj: Notification) { editing = true; needsDisplay = true }
    func controlTextDidEndEditing(_ obj: Notification) { editing = false; needsDisplay = true }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard let moveSelection else { return false }
            moveSelection(commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
        case #selector(NSResponder.insertNewline(_:)):
            guard let enter else { return false }
            enter()
        case #selector(NSResponder.cancelOperation(_:)):
            if !input.stringValue.isEmpty { replace("") }
            else if let escape { escape() } else { window?.makeFirstResponder(nil) }
        default: return false
        }
        return true
    }
}

func motionAllowed() -> Bool {
    !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
}

final class Marker: Surface {
    var fill: NSColor?
    var radius: CGFloat = 1.5
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { Draw.rect(bounds, fill ?? Ink.accent, radius) }
    func place(_ next: NSRect, animate: Bool) {
        if frame == next { return }
        if animate && motionAllowed() && frame.width > 0 && window != nil {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.76, 0.22, 1)
                self.animator().frame = next
            }
        } else { frame = next }
    }
}

extension NSScrollView {
    static func list(_ doc: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .automatic
        scroll.horizontalScrollElasticity = .none
        scroll.contentView.drawsBackground = false
        scroll.documentView = doc
        return scroll
    }
    func toTop() {
        contentView.scroll(to: .zero)
        reflectScrolledClipView(contentView)
    }
}
