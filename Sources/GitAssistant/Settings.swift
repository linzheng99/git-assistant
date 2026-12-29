import AppKit
import ServiceManagement

struct LoginItem {
    var status: () -> SMAppService.Status = {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return .notFound }
        return SMAppService.mainApp.status
    }
    var setEnabled: (Bool) throws -> Void = { enabled in
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
    }
    var openSettings: () -> Void = { SMAppService.openSystemSettingsLoginItems() }
}

/// Shared content for the centered dialogs. The window draws the backdrop and panel.
class DialogContent: Surface {
    static let separator = NSColor.white.withAlphaComponent(0.11)
    var keyViews: [NSView] { [] }

    func heading(_ title: String, subtitle: String, withLogo: Bool = false) {
        let x: CGFloat = withLogo ? 77 : 25
        let heading = NSTextField(labelWithString:title)
        heading.font = Fonts.ui(19,.semibold)
        heading.textColor = Ink.text
        heading.frame = box(x-2,23,bounds.width-x-23,26)
        let caption = NSTextField(labelWithString:subtitle)
        caption.font = Fonts.ui(withLogo ? 12 : 13)
        caption.textColor = withLogo ? Ink.brand : NSColor(0xC1C1C8)
        caption.frame = box(x-2,withLogo ? 50 : 55,bounds.width-x-23,20)
        addSubview(heading)
        addSubview(caption)
    }

    func group(_ rect: NSRect) {
        Draw.rect(rect,NSColor.white.withAlphaComponent(0.05),13,stroke:Self.separator)
    }

    func footer(_ button: ActionButton, _ title: String, primary: Bool = true, action: @escaping () -> Void) {
        button.frame = box(bounds.width-(primary ? 103 : 191),bounds.height-52,78,31)
        button.hoverRadius = 15.5
        button.showHover = false
        button.keyEquivalent = primary ? "\r" : "\u{1b}"
        button.keyEquivalentModifierMask = []
        button.renderer = { rect,hot in
            let top = primary ? NSColor(0x1B91FF) : NSColor.white.withAlphaComponent(0.16)
            let bottom = primary ? NSColor(0x087AFF) : NSColor.white.withAlphaComponent(0.14)
            let path = NSBezierPath(roundedRect:rect,xRadius:15.5,yRadius:15.5)
            NSGradient(starting:top,ending:bottom)?.draw(in:path,angle:90)
            if hot { Draw.rect(rect,NSColor.white.withAlphaComponent(0.09),15.5) }
            Draw.text(title,rect,Fonts.ui(13.5,.medium),.white,.center)
        }
        button.handler = action
        addSubview(button)
    }
}

final class SettingsView: DialogContent {
    override var keyViews: [NSView] { [toggle,manage,done] }
    let toggle = NSSwitch()
    let manage = ActionButton("管理登录项")
    let done = ActionButton("完成")
    let detail = NSTextField(labelWithString:"")
    var close: () -> Void = {}
    private let loginItem: LoginItem
    private let report: (String,String) -> Void

    init(loginItem:LoginItem, report:@escaping (String,String) -> Void) {
        self.loginItem = loginItem
        self.report = report
        super.init(frame:box(0,0,456,236))
        heading("Git Assistant 设置",subtitle:"通用",withLogo:true)
        manage.configure("管理登录项",icon:"arrow.up.right.square",size:12,color:Ink.accent)
        manage.frame = box(18,184,101,31)
        manage.handler = loginItem.openSettings
        let label = NSTextField(labelWithString:"开机自动启动")
        label.font = Fonts.ui(14,.medium)
        label.textColor = Ink.text
        label.frame = box(37,106,310,22)
        detail.font = Fonts.ui(12)
        detail.frame = box(37,129,318,20)
        toggle.setAccessibilityLabel(label.stringValue)
        toggle.target = self
        toggle.action = #selector(toggleLogin)
        toggle.sizeToFit()
        toggle.frame.origin = NSPoint(x:bounds.width-39-toggle.frame.width,y:126-toggle.frame.height/2)
        [label,detail,toggle,manage].forEach { addSubview($0) }
        footer(done,"完成") { [weak self] in self?.close() }
        refresh()
    }
    required init?(coder:NSCoder) { fatalError() }
    @discardableResult
    func refresh() -> SMAppService.Status {
        let status = loginItem.status()
        toggle.state = status == .enabled ? .on : .off
        toggle.isEnabled = status == .enabled || status == .notRegistered
        detail.textColor = toggle.isEnabled ? Ink.muted : Ink.body
        switch status {
        case .enabled, .notRegistered: detail.stringValue = "登录 Mac 后自动打开 Git Assistant。"
        case .requiresApproval: detail.stringValue = "请在「登录项」中允许 Git Assistant 启动。"
        case .notFound: detail.stringValue = "请从「应用程序」打开 Git Assistant。"
        @unknown default: detail.stringValue = "请在系统设置中检查登录项。"
        }
        toggle.setAccessibilityHelp(detail.stringValue)
        return status
    }
    @objc private func toggleLogin() {
        let enabled = toggle.state == .on
        do {
            try loginItem.setEnabled(enabled)
            refresh()
        } catch {
            let status = refresh()
            if enabled && status == .requiresApproval { return }
            if status != (enabled ? .enabled : .notRegistered) {
                report("无法更改开机自动启动设置",error.localizedDescription)
            }
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        Draw.logo(box(25,26,40,40))
        group(box(25,89,bounds.width-50,74))
    }
}
