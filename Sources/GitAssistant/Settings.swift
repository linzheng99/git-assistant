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
    // Start on the panel itself, then skip it when tabbing between controls.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }
    override var keyViews: [NSView] { [self,toggle,manage] + appButtons + [reset] + keyButtons + [done] }
    let toggle = NSSwitch()
    let manage = ActionButton("管理登录项")
    let done = ActionButton("完成")
    let detail = NSTextField(labelWithString:"")
    var close: () -> Void = {}
    var chooseApplication: (AppKind,URL?) -> Void = { _,_ in }
    private let loginItem: LoginItem
    private let bindings: Shortcuts
    private let apps: ExternalApps
    private var appButtons: [ActionButton] = []
    private let reset = ActionButton("恢复默认")
    private var beforeReset: [String:Shortcut]?
    private var keyButtons: [ActionButton] = []
    private var recording: NSMenuItem?
    private var monitor: Any?
    private let hint = NSTextField(labelWithString:"")
    private let report: (String,String) -> Void
    private let general = box(25,86,550,158)
    private var shortcuts: NSRect { box(25,general.maxY+46,550,196) }

    init(loginItem:LoginItem, bindings:Shortcuts, apps:ExternalApps, report:@escaping (String,String) -> Void) {
        self.loginItem = loginItem
        self.bindings = bindings
        self.apps = apps
        self.report = report
        super.init(frame:box(0,0,600,552))
        setAccessibilityLabel("Git Assistant 设置")
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        let caption = version.map { "版本 \($0)" + (build.map { " (\($0))" } ?? "") } ?? "开发版"
        heading("Git Assistant 设置",subtitle:caption,withLogo:true)
        manage.configure("管理登录项",icon:"arrow.up.right.square",size:12,color:Ink.accent)
        manage.frame = box(396,general.minY+17,104,31)
        manage.handler = loginItem.openSettings
        let title = label("开机自动启动",box(39,general.minY+12,302,22),Fonts.ui(14,.medium))
        detail.font = Fonts.ui(12)
        detail.frame = box(39,general.minY+35,350,20)
        toggle.setAccessibilityLabel(title.stringValue)
        toggle.target = self
        toggle.action = #selector(toggleLogin)
        toggle.sizeToFit()
        toggle.frame.origin = NSPoint(x:bounds.width-39-toggle.frame.width,y:general.minY+33-toggle.frame.height/2)
        [detail,toggle,manage].forEach { addSubview($0) }
        addApplications()
        hint.frame = box(25,bounds.height-45,456,20)
        hint.font = Fonts.ui(12)
        addSubview(hint)
        addShortcuts(bindings.items)
        updateKeys()
        footer(done,"完成") { [weak self] in self?.close() }
        refresh()
    }
    required init?(coder:NSCoder) { fatalError() }
    @discardableResult
    private func label(_ text: String, _ rect: NSRect, _ font: NSFont, _ color: NSColor = Ink.text) -> NSTextField {
        let field = NSTextField(labelWithString:text)
        field.font = font
        field.textColor = color
        field.frame = rect
        addSubview(field)
        return field
    }
    private func addApplications() {
        for (index,kind) in AppKind.allCases.enumerated() {
            let y = general.minY+66+CGFloat(index)*46
            let title = "默认\(kind.rawValue)"
            label(title,box(39,y+12,230,22),Fonts.ui(14,.medium))
            let button = ActionButton(title)
            button.frame = box(general.maxX-204,y+8,190,30)
            button.showHover = false
            button.renderer = { [choice = apps[kind]] rect,hot in
                Draw.rect(rect,.white.withAlphaComponent(hot ? 0.19 : 0.11),7)
                choice.drawIcon(in:box(8,5,20,20))
                Draw.text(choice.current?.name ?? "选择应用…",box(35,0,rect.width-62,rect.height),Fonts.ui(13,.medium))
                Draw.icon("chevron.up.chevron.down",box(rect.width-22,8,14,14),Ink.body)
            }
            button.handler = { [weak self,weak button] in
                guard let self, let button else { return }
                let anchor = NSPoint(x:button.frame.minX,y:button.frame.maxY+2)
                self.applicationMenu(kind).popUp(positioning:nil,at:anchor,in:self)
            }
            appButtons.append(button)
            addSubview(button)
        }
        updateApplications()
    }
    func updateApplications() {
        for (kind,button) in zip(AppKind.allCases,appButtons) {
            let current = apps[kind].current
            button.setAccessibilityValue(current?.name ?? "选择应用")
            button.toolTip = current?.url.path
            button.needsDisplay = true
        }
    }
    func applicationMenu(_ kind:AppKind) -> NSMenu {
        apps[kind].menu { [weak self] in self?.chooseApplication(kind,$0) }
    }
    private func addShortcuts(_ items: [NSMenuItem]) {
        label("常用快捷键",box(25,shortcuts.minY-30,240,22),Fonts.ui(14,.semibold))
        reset.frame = box(shortcuts.maxX-88,shortcuts.minY-34,92,29)
        reset.handler = { [weak self] in self?.resetShortcuts() }
        addSubview(reset)
        let column = shortcuts.width/2
        let rows = (items.count+1)/2
        for (index,item) in items.enumerated() {
            let x = shortcuts.minX + CGFloat(index/rows)*column
            let y = shortcuts.minY + 8 + CGFloat(index%rows)*30
            let name = item.title.trimmingCharacters(in:CharacterSet(charactersIn:"…"))
            label(name,box(x+16,y+6,column-128,20),Fonts.ui(13),Ink.body)
            let cap = ActionButton("修改\(name)快捷键")
            cap.frame = box(x+column-16,y+3,0,24)
            cap.showHover = false
            cap.hoverRadius = 6
            cap.handler = { [weak self] in self?.record(item) }
            cap.renderer = { [weak self,weak cap] rect,hot in
                guard let cap else { return }
                let active = self?.recording === item
                Draw.rect(rect,active ? Ink.selection : .white.withAlphaComponent(hot ? 0.18 : 0.1),6,
                          stroke:active ? Ink.accent : nil)
                Draw.text(cap.title,rect,Fonts.ui(13,.medium),active ? Ink.accent : Ink.text,.center)
            }
            keyButtons.append(cap)
            addSubview(cap)
        }
    }
    private func resetShortcuts() {
        stopRecording()
        let old = bindings.overrides
        if let message = bindings.save(beforeReset ?? [:]) {
            hint.textColor = Ink.pink
            hint.stringValue = message
            return
        }
        beforeReset = beforeReset == nil ? old : nil
        updateKeys()
    }
    private func updateKeys() {
        reset.configure(beforeReset == nil ? "恢复默认" : "撤销恢复",icon:beforeReset == nil ? "arrow.counterclockwise" : "arrow.uturn.backward",size:12,color:Ink.accent)
        reset.isEnabled = beforeReset != nil || !bindings.overrides.isEmpty
        for (item,cap) in zip(bindings.items,keyButtons) {
            guard let command = item.appCommand else { continue }
            cap.title = recording === item ? "按下组合键" : bindings[command]
            cap.setAccessibilityValue(cap.title)
            let width = max(48,ceil(Draw.width(cap.title,Fonts.ui(13,.medium)))+18)
            cap.frame = box(cap.frame.maxX-width,cap.frame.minY,width,24)
            cap.needsDisplay = true
        }
        hint.textColor = Ink.muted
        if recording != nil { hint.stringValue = "按下新的组合键，按 Esc 取消。" }
        else if beforeReset != nil { hint.stringValue = "已恢复全部默认快捷键，关闭设置前可以撤销。" }
        else { hint.stringValue = "点击快捷键进行修改，修改后自动保存。" }
    }
    private func record(_ item:NSMenuItem) {
        let cancel = recording === item
        stopRecording()
        guard !cancel else { return }
        recording = item
        updateKeys()
        // Only intercept events in this dialog, before AppKit dispatches menu shortcuts.
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown]) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            if event.type != .keyDown {
                if !self.keyButtons.contains(where:{ $0.frame.contains(self.convert(event.locationInWindow,from:nil)) }) {
                    self.stopRecording()
                }
                return event
            }
            if event.keyCode == 48 { self.stopRecording(); return event }
            if event.keyCode == 53 { self.stopRecording(); return nil }
            if !event.isARepeat {
                self.hint.textColor = Ink.pink
                if let shortcut = Shortcut(event) {
                    if let warning = self.bindings.assign(shortcut,to:item) { self.hint.stringValue = warning }
                    else { self.beforeReset = nil; self.stopRecording() }
                } else {
                    self.hint.stringValue = "请组合 ⌘、⌥ 或 ⌃ 和字母、数字或标点键。"
                }
            }
            return nil
        }
    }
    func stopRecording() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        recording = nil
        updateKeys()
    }
    override func viewWillMove(toWindow newWindow:NSWindow?) {
        if newWindow == nil { stopRecording() }
        super.viewWillMove(toWindow:newWindow)
    }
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
        group(general)
        for button in appButtons {
            let y = button.frame.minY-8
            Draw.line(general.minX+16,y,general.maxX-16,y,color:Self.separator)
        }
        group(shortcuts)
        Draw.line(shortcuts.midX,shortcuts.minY+14,shortcuts.midX,shortcuts.maxY-14,color:Self.separator)
    }
}
