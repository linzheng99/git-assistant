import AppKit
import GitCore

@MainActor
final class AssistantDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var main: MainWindow!
    private(set) var statusItem: NSStatusItem?
    let statusMenu = NSMenu(title:"Git Assistant")
    lazy var recentMenu = RecentMenu(menu:statusMenu,model:main.model)
    private var panel: RecentPanel?
    var recentPanel: RecentPanel {
        if let panel { return panel }
        let panel = RecentPanel(model:main.model) { [weak self] settings in
            self?.showWindow()
            if settings { self?.main.showSettings() }
        }
        self.panel = panel
        return panel
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        #if GA_VERIFY
        let file = Verification.file
        let loginItem = Verification.loginItem
        #else
        let file = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Git Assistant",isDirectory:true).appendingPathComponent("projects.json")
        let loginItem = LoginItem()
        #endif
        let shortcuts = makeMenus(file:file.deletingLastPathComponent().appendingPathComponent("shortcuts.json"))
        main = MainWindow(file:file,shortcuts:shortcuts,loginItem:loginItem)
        shortcuts.registerPanel { [weak self] in self?.togglePanel() }
        main.show()
        NSApp.activate(ignoringOtherApps:true)
        let center = NotificationCenter.default
        for note in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            center.addObserver(self,selector:#selector(updateTime),name:note,object:nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(wake),
                                                         name:NSWorkspace.didWakeNotification,object:nil)
        #if GA_VERIFY
        Task { await Verification.run(main) }
        #endif
    }
    @objc private func updateTime() { main.model.updateCalendar() }
    @objc private func wake() {
        if NSApp.isActive && main.isPresented { main.model.refreshForeground() }
        else { main.model.updateCalendar() }
    }
    func applicationDidBecomeActive(_ notification:Notification) { main?.activation(true) }
    func applicationDidResignActive(_ notification:Notification) { main?.activation(false) }
    func applicationDidHide(_ notification:Notification) { main?.suspendReads() }
    func applicationDidUnhide(_ notification:Notification) {
        if main.isPresented { main.model.resumeReads() }
    }
    private func showWindow() {
        guard let main else { return }
        panel?.close()
        if NSApp.isHidden { NSApp.unhide(nil) }
        if main.window?.isMiniaturized == true { main.window?.deminiaturize(nil) }
        main.show()
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        showWindow()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard main?.model.blocksActions != true, (main?.pendingExports ?? 0) == 0, panel?.saving != true else {
            NSSound.beep()
            return .terminateCancel
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification:Notification) { main?.suspendReads() }

    private func makeMenus(file shortcutFile:URL) -> Shortcuts {
        let bar = NSMenu()
        func group(_ name:String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title:name)
            bar.addItem(item)
            item.submenu = menu
            return menu
        }
        func command(_ menu:NSMenu,_ name:String,_ key:String,_ command:AppCommand) {
            let item = menu.addItem(withTitle:name,action:#selector(performCommand(_:)),keyEquivalent:key)
            item.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
            item.target = self
        }
        let app = group("Git Assistant")
        app.addItem(withTitle:"关于 Git Assistant",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        command(app,"设置…",",",.settings)
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏 Git Assistant",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"隐藏其他",action:#selector(NSApplication.hideOtherApplications(_:)),keyEquivalent:"h")
            .keyEquivalentModifierMask = [.command,.option]
        app.addItem(withTitle:"显示全部",action:#selector(NSApplication.unhideAllApplications(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"退出 Git Assistant",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            .identifier = NSUserInterfaceItemIdentifier(AppCommand.quit.rawValue)

        let file = group("项目")
        command(file,"添加项目…","o",.add)
        command(file,"选择分支…","b",.branches)
        command(file,"刷新项目","r",.refresh)
        file.addItem(.separator())
        command(file,"在终端打开","t",.terminal)
        command(file,"在编辑器打开","e",.editor)
        file.addItem(.separator())
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")

        let edit = group("编辑")
        edit.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        edit.addItem(withTitle:"重做",action:Selector(("redo:")),keyEquivalent:"Z")
        edit.addItem(.separator())
        edit.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        edit.addItem(.separator())
        command(edit,"搜索项目","f",.find)

        let view = group("显示")
        command(view,"提交记录","1",.history)
        command(view,"提交统计","2",.stats)
        view.addItem(.separator())
        command(view,"上一个项目","[",.previous)
        command(view,"下一个项目","]",.next)
        view.addItem(.separator())
        command(view,"菜单栏面板","g",.panel)
        view.items.last?.keyEquivalentModifierMask = [.control,.option]
        let window = group("窗口")
        command(window,"显示 Git Assistant","",.showWindow)
        window.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        window.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu = window
        NSApp.mainMenu = bar

        command(statusMenu,"显示 Git Assistant","",.showWindow)
        command(statusMenu,"设置…",",",.settings)
        statusMenu.addItem(.separator())
        command(statusMenu,"退出 Git Assistant","q",.quit)
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image = Self.squirrelIcon()
        item.button?.toolTip = "Git Assistant · 单击查看最近 10 条提交，右键打开快捷菜单"
        item.button?.setAccessibilityLabel("Git Assistant")
        item.button?.target = self
        item.button?.action = #selector(statusClicked(_:))
        item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        statusItem = item
        return Shortcuts(menu:bar,status:statusMenu,file:shortcutFile)
    }

    @objc private func statusClicked(_ button:NSStatusBarButton) {
        guard panel?.saving != true else { return }
        if let event = NSApp.currentEvent, event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            panel?.close()
            recentMenu.popUp(at:button)
            return
        }
        recentPanel.toggle(at:button)
    }

    private func togglePanel() {
        guard let button = statusItem?.button, panel?.saving != true else { return }
        if let settings = main.dialog as? SettingsView, settings.capturePanelShortcut() { return }
        recentPanel.toggle(at:button)
    }

    // Trace the squirrel from Squirrel.png at menu bar size, with wider cutouts for the eye and fork.
    private static func squirrelIcon() -> NSImage {
        let icon = NSImage(size:NSSize(width:18,height:18),flipped:true) { _ in
            let p = NSBezierPath()
            p.windingRule = .evenOdd
            func curve(_ a:CGFloat,_ b:CGFloat,_ c:CGFloat,_ d:CGFloat,_ x:CGFloat,_ y:CGFloat) {
                p.curve(to:NSPoint(x:x,y:y),controlPoint1:NSPoint(x:a,y:b),controlPoint2:NSPoint(x:c,y:d))
            }
            p.move(to:NSPoint(x:7.7,y:16))
            curve(6,14.3,6.7,12.1,8.9,9.6)
            curve(12.7,5,9.6,1,5.5,1.1)
            curve(-0.3,1.2,-2.2,10,3.2,9)
            curve(-0.2,13,4.3,17,8.3,16.9)
            p.line(to:NSPoint(x:15.2,y:16.9))
            curve(16,16.9,15.5,15.2,13.8,15.6)
            curve(15,14.2,14.8,12.5,13.1,11.5)
            p.line(to:NSPoint(x:14,y:11.8))
            curve(14.7,12,14.9,11,15.4,11.4)
            curve(16.5,12.3,17,10.8,16.2,10.1)
            curve(15.8,9.7,15.2,9.7,14.6,9.9)
            curve(14.9,7.8,15.7,9.2,17.4,7.7)
            curve(17.9,7.2,18.2,6.3,17.8,6.1)
            curve(16.6,5.7,16.6,4.1,14.5,4.1)
            curve(14.1,2.8,12.9,2.2,12.8,2.6)
            curve(12.4,3.4,12.3,4.2,12.7,4.9)
            curve(10.5,7.1,13.3,6.6,10.3,9.3)
            curve(8.5,10.9,6.3,13.6,7.7,16)
            p.close()
            p.appendOval(in:NSRect(x:14.9,y:5.3,width:1.4,height:1.4))
            p.move(to:NSPoint(x:3,y:6.16))
            p.appendArc(withCenter:NSPoint(x:3.5,y:5.3),radius:1,startAngle:120,endAngle:420)
            curve(4,6.7,4.9,6.8,5.45,7.4)
            curve(6,6.8,6.9,6.7,6.9,6.16)
            p.appendArc(withCenter:NSPoint(x:7.4,y:5.3),radius:1,startAngle:120,endAngle:420)
            curve(7.9,7.3,5.95,7.6,5.95,8.5)
            p.appendArc(withCenter:NSPoint(x:5.45,y:10.3),radius:1,startAngle:-60,endAngle:240)
            p.line(to:NSPoint(x:4.95,y:8.5))
            curve(4.95,7.6,3,7.3,3,6.16)
            p.close()
            NSColor.black.setFill()
            p.fill()
            return true
        }
        icon.isTemplate = true
        return icon
    }

    func validateMenuItem(_ item:NSMenuItem) -> Bool {
        guard let main, let command = item.appCommand else { return false }
        if command == .showWindow { return true }
        if command == .panel { return panel?.saving != true }
        guard !main.model.blocksActions else { return false }
        if command == .quit { return true }
        guard main.dialog == nil, main.window?.attachedSheet == nil else { return false }
        if command == .settings { return true }
        guard main.isVisible else { return false }
        switch command {
        case .add,.find: return true
        case .next,.previous,.refresh: return !main.model.library.paths.isEmpty
        default: return main.model.snapshot != nil
        }
    }
    @objc private func performCommand(_ sender:NSMenuItem) {
        guard validateMenuItem(sender), let command = sender.appCommand else { return }
        if command != .branches && command != .showWindow && command != .panel { main.closePopup() }
        switch command {
        case .panel: togglePanel()
        case .showWindow: showWindow()
        case .quit: NSApp.terminate(nil)
        case .settings:
            showWindow()
            main.showSettings()
        case .add: main.addProjects()
        case .refresh: main.model.refresh(all:true,force:true)
        case .find: main.sidebar.search.focus()
        case .branches: main.branches()
        case .terminal: main.dash.open(.terminal)
        case .editor: main.dash.open(.editor)
        case .history: main.model.showStatistics(false)
        case .stats: main.model.showStatistics(true)
        case .previous: main.sidebar.move(-1)
        case .next: main.sidebar.move(1)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    #if GA_VERIFY
    if CommandLine.arguments.contains("--menu-peer") { Verification.runMenuPeer() }
    #endif
    let delegate = AssistantDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
