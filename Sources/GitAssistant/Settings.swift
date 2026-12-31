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
    static let separator = Ink.overlay.withAlphaComponent(0.11)
    var keyViews: [NSView] { [] }
    /// Keep Tab and Shift-Tab inside the dialog even as individual controls become enabled.
    func focusControls() {
        window?.recalculateKeyViewLoop()
        let controls = keyViews
        for (index,control) in controls.enumerated() {
            control.nextKeyView = controls[(index+1) % controls.count]
        }
        window?.makeFirstResponder(controls.first { $0.acceptsFirstResponder && !$0.isHidden })
    }

    func heading(_ title: String, subtitle: String, withLogo: Bool = false) {
        let x: CGFloat = withLogo ? 77 : 25
        let heading = NSTextField(labelWithString:title)
        heading.font = Fonts.ui(19,.semibold)
        heading.textColor = Ink.text
        heading.frame = box(x-2,withLogo ? 11 : 23,bounds.width-x-23,26)
        let caption = NSTextField(labelWithString:subtitle)
        caption.font = Fonts.ui(withLogo ? 12 : 13)
        caption.textColor = withLogo ? Ink.brand : Ink.muted
        caption.frame = box(x-2,withLogo ? 35 : 55,bounds.width-x-23,20)
        addSubview(heading)
        addSubview(caption)
    }

    func group(_ rect: NSRect) {
        Draw.rect(rect,NSColor(light:.white,dark:.white.withAlphaComponent(0.05)),13,stroke:Self.separator)
    }

    func footer(_ button: ActionButton, _ title: String, primary: Bool = true, action: @escaping () -> Void) {
        button.frame = box(bounds.width-(primary ? 103 : 191),bounds.height-52,78,31)
        button.hoverRadius = 15.5
        button.showHover = false
        button.keyEquivalent = primary ? "\r" : "\u{1b}"
        button.keyEquivalentModifierMask = []
        button.renderer = { rect,hot in
            let top = primary ? Ink.palette.top : NSColor(light:0xE7E7ED,dark:0x555559)
            let bottom = primary ? Ink.palette.bottom : NSColor(light:0xDFE0E6,dark:0x505054)
            let path = NSBezierPath(roundedRect:rect,xRadius:15.5,yRadius:15.5)
            NSGradient(starting:top,ending:bottom)?.draw(in:path,angle:90)
            if hot { Draw.rect(rect,Ink.overlay.withAlphaComponent(0.09),15.5) }
            Draw.text(title,rect,Fonts.ui(13.5,.medium),primary ? .white : Ink.text,.center)
        }
        button.handler = action
        addSubview(button)
    }
}

final class SettingsView: DialogContent {
    // Start on the panel itself, then skip it when tabbing between controls.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }
    override var keyViews: [NSView] {
        [self,toggle,manage] + appButtons + appearanceButtons + themeButtons + [reset] + keyButtons + [closeButton]
    }
    let toggle = NSSwitch()
    let manage = ActionButton("管理登录项")
    let closeButton = ActionButton("关闭设置")
    let detail = NSTextField(labelWithString:"")
    var chooseApplication: (AppKind,URL?) -> Void = { _,_ in }
    var chooseAppearance: (AppAppearance) -> Void = { _ in }
    var chooseTheme: (AccentTheme) -> Void = { _ in }
    private(set) var appearanceButtons: [ActionButton] = []
    private(set) var themeButtons: [ActionButton] = []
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
    private let general = box(25,62,570,276)
    private var shortcuts: NSRect { box(25,general.maxY+36,570,180) }

    init(loginItem:LoginItem, bindings:Shortcuts, apps:ExternalApps, appearance:AppAppearance,
         report:@escaping (String,String) -> Void) {
        self.loginItem = loginItem
        self.bindings = bindings
        self.apps = apps
        self.report = report
        super.init(frame:box(0,0,620,596))
        setAccessibilityLabel("Git Assistant 设置")
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        let caption = version.map { "版本 \($0)" + (build.map { " (\($0))" } ?? "") } ?? "开发版"
        heading("Git Assistant 设置",subtitle:caption,withLogo:true)
        closeButton.frame = box(general.maxX-30,17,30,30)
        closeButton.symbol("xmark.circle.fill",size:20,color:Ink.muted)
        closeButton.hoverRadius = 15
        closeButton.toolTip = "关闭设置  Esc"
        addSubview(closeButton)
        manage.configure("管理登录项",icon:"arrow.up.right.square",size:12,color:Ink.accent)
        manage.frame = box(general.maxX-179,general.minY+11,104,31)
        manage.handler = loginItem.openSettings
        let title = label("开机自动启动",box(39,general.minY+6,302,22),Fonts.ui(14,.medium))
        detail.font = Fonts.ui(12)
        detail.frame = box(39,general.minY+28,350,20)
        toggle.setAccessibilityLabel(title.stringValue)
        toggle.target = self
        toggle.action = #selector(toggleLogin)
        toggle.sizeToFit()
        toggle.frame.origin = NSPoint(x:bounds.width-39-toggle.frame.width,y:general.minY+27-toggle.frame.height/2)
        [detail,toggle,manage].forEach { addSubview($0) }
        addApplications()
        addAppearances(appearance)
        addThemes()
        hint.frame = box(shortcuts.minX,shortcuts.maxY+9,shortcuts.width,20)
        hint.font = Fonts.ui(12)
        addSubview(hint)
        addShortcuts(bindings.items)
        updateKeys()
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
            let y = general.minY+54+CGFloat(index)*38
            let title = "默认\(kind.rawValue)"
            label(title,box(39,y+8,230,22),Fonts.ui(14,.medium))
            let button = ActionButton(title)
            button.frame = box(general.maxX-204,y+4,190,30)
            button.showHover = false
            button.renderer = { [choice = apps[kind]] rect,hot in
                Draw.rect(rect,Ink.overlay.withAlphaComponent(hot ? 0.15 : 0.08),7)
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
    private func addAppearances(_ appearance:AppAppearance) {
        let y = general.minY+130
        label("外观",box(39,y+42,130,22),Fonts.ui(14,.medium))
        // A separate radio group keeps AppKit from clearing the accent selection.
        let previews = Surface(frame:box(general.maxX-12-370,y+4,370,98))
        addSubview(previews)
        for (index,mode) in AppAppearance.allCases.enumerated() {
            let button = ActionButton(mode.title)
            button.frame = box(CGFloat(index)*127,0,116,98)
            button.setButtonType(.radio)
            button.state = mode == appearance ? .on : .off
            button.showHover = false
            button.hoverRadius = 12
            button.renderer = { [weak button] rect,hot in
                mode.drawPreview(in:rect,selected:button?.state == .on,hovered:hot)
            }
            button.handler = { [weak self] in
                guard let self else { return }
                chooseAppearance(mode)
                for (option,control) in zip(AppAppearance.allCases,appearanceButtons) {
                    control.state = option == mode ? .on : .off
                    control.needsDisplay = true
                }
            }
            appearanceButtons.append(button)
            previews.addSubview(button)
        }
    }
    private func addThemes() {
        let y = general.maxY - 40
        label("强调色",box(39,y+9,58,22),Fonts.ui(14,.medium))
        let current = label(Ink.palette.name,box(98,y+10,94,20),Fonts.ui(13),Ink.muted)
        for (index,theme) in AccentTheme.allCases.enumerated() {
            let palette = theme.palette
            let button = ActionButton("强调色 " + palette.name)
            button.frame = box(general.maxX-204+CGFloat(index)*32,y+5,30,30)
            button.setButtonType(.radio)
            button.showHover = false
            button.hoverRadius = 15
            button.toolTip = palette.name
            button.renderer = { rect,hot in
                let selected = theme == Ink.theme
                if selected {
                    Draw.rect(rect.insetBy(dx:1,dy:1),.clear,14,stroke:palette.accent,width:2)
                }
                Draw.rect(rect.insetBy(dx:5,dy:5),hot ? palette.hover : palette.strong,10)
                if selected { Draw.icon("checkmark",rect.insetBy(dx:9,dy:9),.white,weight:.bold) }
            }
            button.state = theme == Ink.theme ? .on : .off
            button.handler = { [weak self] in
                guard let self else { return }
                chooseTheme(theme)
                current.stringValue = Ink.palette.name
                for (option,control) in zip(AccentTheme.allCases,themeButtons) {
                    control.state = option == Ink.theme ? .on : .off
                }
            }
            themeButtons.append(button)
            addSubview(button)
        }
    }
    private func addShortcuts(_ items: [NSMenuItem]) {
        label("常用快捷键",box(25,shortcuts.minY-29,240,22),Fonts.ui(14,.semibold))
        reset.frame = box(shortcuts.maxX-88,shortcuts.minY-33,92,29)
        reset.handler = { [weak self] in self?.resetShortcuts() }
        addSubview(reset)
        let column = shortcuts.width/2
        let rows = (items.filter { $0.appCommand != .panel }.count+1)/2
        var localIndex = 0
        for item in items {
            let global = item.appCommand == .panel
            let x = global ? shortcuts.minX : shortcuts.minX + CGFloat(localIndex/rows)*column
            let y = shortcuts.minY + (global ? 4 : 32 + CGFloat(localIndex%rows)*24)
            if !global { localIndex += 1 }
            let name = item.title.trimmingCharacters(in:CharacterSet(charactersIn:"…"))
            label(name,box(x+16,y+2,global ? 90 : column-128,20),Fonts.ui(13),Ink.body)
            if global {
                label("全局，在其他应用中也可使用",box(x+101,y+3,260,20),Fonts.ui(12),Ink.muted)
            }
            let cap = ActionButton("修改\(name)快捷键")
            cap.frame = box((global ? shortcuts.maxX : x+column)-16,y,0,21)
            cap.showHover = false
            cap.hoverRadius = 6
            cap.handler = { [weak self] in self?.record(item) }
            cap.renderer = { [weak self,weak cap] rect,hot in
                guard let cap else { return }
                let active = self?.recording === item
                Draw.rect(rect,active ? Ink.selection : Ink.overlay.withAlphaComponent(hot ? 0.15 : 0.08),6,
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
            cap.frame = box(cap.frame.maxX-width,cap.frame.minY,width,cap.frame.height)
            cap.needsDisplay = true
        }
        hint.textColor = Ink.muted
        if recording != nil { hint.stringValue = "按下新的组合键，按 Esc 取消。" }
        else if let warning = bindings.panelWarning { hint.textColor = Ink.pink; hint.stringValue = warning }
        else if beforeReset != nil { hint.stringValue = "已恢复全部默认快捷键，关闭设置前可以撤销。" }
        else { hint.stringValue = "点击快捷键即可修改。设置会自动保存并立即生效。" }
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
                if let shortcut = Shortcut(event,global:item.appCommand == .panel) {
                    self.assign(shortcut,to:item)
                } else {
                    self.hint.stringValue = "请组合 ⌘、⌥ 或 ⌃ 和字母、数字或标点键。"
                }
            }
            return nil
        }
    }
    private func assign(_ shortcut:Shortcut, to item:NSMenuItem) {
        if let warning = bindings.assign(shortcut,to:item) {
            hint.textColor = Ink.pink
            hint.stringValue = warning
        } else { beforeReset = nil; stopRecording() }
    }
    // Registered keys arrive as hot-key events instead of local keyDown events.
    func capturePanelShortcut() -> Bool {
        guard let recording, let key = bindings.panelShortcut else { return false }
        assign(key,to:recording)
        return true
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
        Draw.logo(box(25,12,40,40))
        group(general)
        for y in appButtons.map({ $0.frame.minY-4 }) + [general.minY+130,general.maxY-40] {
            Draw.line(general.minX+16,y,general.maxX-16,y,color:Self.separator)
        }
        group(shortcuts)
        Draw.line(shortcuts.minX+16,shortcuts.minY+29,shortcuts.maxX-16,shortcuts.minY+29,color:Self.separator)
        Draw.line(shortcuts.midX,shortcuts.minY+36,shortcuts.midX,shortcuts.maxY-8,color:Self.separator)
    }
}
