#if GA_VERIFY
import AppKit
import Carbon.HIToolbox
import GitCore
import ServiceManagement

/// A separate debug-only application. All writes are confined to disposable fixtures.
@MainActor
enum Verification {
    struct Fixture: Decodable {
        let paths: [String]
        let overview: [Int]
        let total: Int
    }
    static let root: URL = {
        guard let path = ProcessInfo.processInfo.environment["GA_TEST_ROOT"], path.hasPrefix("/") else {
            fputs("Run Scripts/verify-ui.sh to prepare disposable repositories.\n", stderr)
            exit(2)
        }
        let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath:root.appendingPathComponent("fixture.json").path),
              !FileManager.default.fileExists(atPath:root.appendingPathComponent("settings.json").path) else {
            fputs("Expected fresh UI fixtures.\n", stderr)
            exit(2)
        }
        return root
    }()
    static var file: URL { root.appendingPathComponent("settings.json") }
    static func require(_ ok: Bool, _ message: String) {
        if !ok { fail(message) }
        print("PASS",message)
        fflush(stdout)
    }
    static func fail(_ message:String) -> Never {
        fputs("FAIL \(message)\n", stderr)
        exit(1)
    }
    static func delay(_ ms: Int = 260) async {
        try? await Task.sleep(nanoseconds:UInt64(ms) * 1_000_000)
    }
    static func until(_ message: String, _ predicate: () -> Bool) async {
        for _ in 0..<240 {
            if predicate() { require(true,message); return }
            await delay(50)
        }
        fail("Timed out: \(message)")
    }
    static func preview(_ main:MainWindow, excel:Bool = false) async -> ExportPreview {
        main.dash.export.performClick(nil)
        guard let view = main.dialog as? ExportPreview else { fail("Missing export preview") }
        require(view.format.selectedSegment == 0 && view.confirm.isEnabled &&
                view.sheets.indexOfSelectedItem == 0 && view.table.numberOfRows > 0,
                "Preview Excel summary by default")
        if excel { return view }
        view.format.selectedSegment = 1
        view.format.sendAction(view.format.action,to:view.format.target)
        await until("Prepare TXT preview") { view.confirm.isEnabled && !view.text.string.isEmpty }
        return view
    }
    static func capture(_ window:NSWindow, view content:NSView? = nil) -> NSBitmapImageRep {
        guard let view = content ?? window.contentView?.superview ?? window.contentView else { fail("No visible content") }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { fail("Bitmap creation failed") }
        view.cacheDisplay(in:view.bounds, to:rep)
        return rep
    }
    static func shot(_ main:MainWindow, _ name:String) async throws {
        await delay()
        let target = root.appendingPathComponent("Preview/\(name).png")
        try autoreleasepool {
            let rep = capture(main.window)
            let pop = main.popover?.contentViewController?.view
            if let extra = pop?.window ?? main.window.attachedSheet {
                let content = pop?.window == nil ? nil : pop
                let part = capture(extra,view:content)
                let rect = content.map { extra.convertToScreen($0.convert($0.bounds,to:nil)) } ?? extra.frame
                let offset = rect.offsetBy(dx:-main.window.frame.minX,dy:-main.window.frame.minY)
                NSGraphicsContext.saveGraphicsState()
                guard let context = NSGraphicsContext(bitmapImageRep:rep) else { fail("No bitmap context") }
                NSGraphicsContext.current = context
                // Both the cached images and this drawing context already use window points.
                let outline = NSBezierPath(roundedRect:offset,xRadius:14,yRadius:14)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowOffset = NSSize(width:0,height:-5)
                shadow.shadowBlurRadius = 15
                shadow.shadowColor = .black.withAlphaComponent(0.5)
                shadow.set()
                Ink.panel.setFill()
                outline.fill()
                NSGraphicsContext.restoreGraphicsState()
                outline.addClip()
                part.draw(in:offset)
                Ink.border.setStroke()
                outline.lineWidth = 1.5
                outline.stroke()
                NSGraphicsContext.restoreGraphicsState()
                print("Window placement",extra.frame, offset)
            }
            guard let png = rep.representation(using:.png,properties:[:]) else { fail("PNG encoding failed") }
            try png.write(to:target,options:.atomic)
            print("VIEW",name,rep.pixelsWide,rep.pixelsHigh)
            fflush(stdout)
        }
    }
    static func branches(_ main:MainWindow, select name:String) async -> Branches {
        main.dash.branch.performClick(nil)
        await delay(360)
        guard let list = main.popover?.contentViewController?.view as? Branches, list.window != nil else {
            fail("Branch popover was not presented")
        }
        list.select(ref:"refs/heads/"+name)
        require(list.selection?.name == name && list.checkout.isEnabled, "Selected " + name)
        return list
    }
    static func run(_ main:MainWindow) async {
        if ProcessInfo.processInfo.environment["GA_VERIFY_PERFORMANCE"] == "1" { await performance(main) }
        do { try await exercise(main) }
        catch { fail(error.localizedDescription) }
        main.monitor.stop()
        print("UI checks passed")
        fflush(stdout)
        exit(0)
    }
    private static var loginStatus = SMAppService.Status.notRegistered
    private static var openedSettings = false
    private static var failLoginUpdate = false
    static let loginItem = LoginItem(status:{ loginStatus }, setEnabled:{ enabled in
        if failLoginUpdate {
            if enabled { loginStatus = .requiresApproval }
            throw CocoaError(.fileWriteNoPermission)
        }
        loginStatus = enabled ? .enabled : .notRegistered
    }, openSettings:{ openedSettings = true })

    static func sendKey(_ main:MainWindow, _ text:String, code:UInt16, flags:NSEvent.ModifierFlags) {
        guard let event = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:flags,
                                         timestamp:ProcessInfo.processInfo.systemUptime,
                                         windowNumber:main.window.windowNumber, context:nil,
                                         characters:text, charactersIgnoringModifiers:text, isARepeat:false,
                                         keyCode:code) else { fail("Cannot create shortcut event") }
        NSApp.sendEvent(event)
    }

    static func click(_ view:NSView, at location:NSPoint? = nil) {
        guard let window = view.window else { fail("Cannot click a detached control") }
        let point = view.convert(location ?? NSPoint(x:view.bounds.midX,y:view.bounds.midY),to:nil)
        func event(_ type:NSEvent.EventType) -> NSEvent {
            guard let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                                                 timestamp:ProcessInfo.processInfo.systemUptime,
                                                 windowNumber:window.windowNumber,context:nil,
                                                 eventNumber:0,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)
            else { fail("Cannot create click event") }
            return event
        }
        let down = event(.leftMouseDown)
        NSApp.postEvent(event(.leftMouseUp),atStart:true)
        NSApp.sendEvent(down)
    }

    static func readShortcuts(_ url:URL) -> Shortcuts {
        let menu = NSMenu(), group = NSMenu()
        menu.addItem(NSMenuItem())
        menu.items[0].submenu = group
        for (command,key) in [(AppCommand.find,"f"),(.settings,",")] {
            let item = group.addItem(withTitle:command.rawValue,action:nil,keyEquivalent:key)
            item.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
        }
        let panel = group.addItem(withTitle:"菜单栏面板",action:nil,keyEquivalent:"g")
        panel.identifier = NSUserInterfaceItemIdentifier(AppCommand.panel.rawValue)
        panel.keyEquivalentModifierMask = [.control,.option]
        return Shortcuts(menu:menu,status:NSMenu(),file:url)
    }
    static func checkSettings(_ main:MainWindow) async throws {
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let item = menu.items.first(where: { $0.keyEquivalent == "," }) else {
            fail("Missing settings menu command")
        }
        menu.update()
        require(item.isEnabled && item.keyEquivalentModifierMask == [.command], "Settings available without a project")
        menu.performActionForItem(at:menu.index(of:item))
        await delay(360)
        guard let view = main.dialog as? SettingsView else {
            fail("Missing launch at login switch")
        }
        require(view.toggle.isEnabled && view.toggle.state == .off && loginStatus == .notRegistered,
                "Launch at login starts off for an unregistered app")
        require(main.window.firstResponder === view,
                "Opening settings leaves the login switch and other controls unfocused")
        try await shot(main,"24-LoginOff")
        let labels = view.subviews.compactMap { ($0 as? NSTextField)?.stringValue ?? ($0 as? ActionButton)?.title }
        require(["常用快捷键","添加项目","搜索项目","选择分支","刷新项目","上一个项目","下一个项目",
                 "提交记录","提交统计","在终端打开","在编辑器打开","设置","退出 Git Assistant",
                 "⌘O","⌘F","⌘B","⌘R","⌘[","⌘]","⌘1","⌘2","⌘T","⌘E","⌘,","⌘Q"].allSatisfy(labels.contains),
                "Settings lists the twelve main menu shortcuts")
        require(!view.subviews.contains { $0.identifier?.rawValue == "完成" } &&
                view.closeButton.accessibilityLabel() == "关闭设置" && view.closeButton.keyEquivalent.isEmpty,
                "Settings have a close control without a default confirmation action")
        require(!view.canBecomeKeyView && view.closeButton.nextKeyView === view && view.nextKeyView === view.toggle &&
                view.toggle.nextKeyView === view.manage && view.toggle.focusRingType != .none,
                "Settings keeps the keyboard focus indicator and control order")
        if view.toggle.canBecomeKeyView {
            sendKey(main,"\t",code:48,flags:[])
            require(main.window.firstResponder === view.toggle, "Tab reaches the login switch")
            sendKey(main,"\u{19}",code:48,flags:.shift)
            require(main.window.firstResponder === view.closeButton, "Shift-Tab wraps to the last settings control")
            sendKey(main,"\t",code:48,flags:[])
            require(main.window.firstResponder === view.toggle, "Tab wraps directly back to the login switch")
            main.window.makeFirstResponder(view)
        }
        let buttons = view.subviews.compactMap { $0 as? ActionButton }
        guard let find = buttons.first(where:{ $0.identifier?.rawValue == "修改搜索项目快捷键" }),
              let search = NSApp.mainMenu?.items.flatMap({ $0.submenu?.items ?? [] }).first(where:{ $0.title == "搜索项目" })
        else { fail("Missing editable search shortcut") }
        find.performClick(nil)
        sendKey(main,"K",code:40,flags:[.command,.shift])
        require(find.title == "⇧⌘K" && search.keyEquivalent.lowercased() == "k" &&
                search.keyEquivalentModifierMask.contains([.shift,.command]),
                "Record a shortcut and update the application menu immediately")
        find.performClick(nil)
        func warning(_ phrase:String) -> Bool {
            view.subviews.contains { ($0 as? NSTextField)?.stringValue.contains(phrase) == true &&
                ($0 as? NSTextField)?.textColor == Ink.pink }
        }
        sendKey(main,"t",code:17,flags:.command)
        require(warning("在终端打开") && search.keyEquivalent.lowercased() == "k",
                "Conflicting app shortcut identifies its owner without replacing the original")
        try await shot(main,"23-Shortcut")
        sendKey(main,"c",code:8,flags:.command)
        require(warning("拷贝"),"Protect editing shortcuts")
        sendKey(main,"Z",code:6,flags:[.command,.shift])
        require(warning("重做"),"Protect menu items using uppercase key equivalents")
        sendKey(main,"#",code:20,flags:[.command,.shift])
        require(warning("系统快捷键"),"Do not accept system screenshot shortcuts")
        sendKey(main,"k",code:40,flags:[])
        require(warning("组合"),"Reject unmodified typing")
        sendKey(main,"\u{1b}",code:53,flags:[])
        require(main.dialog === view && find.title == "⇧⌘K","Escape only cancels key recording")
        let shortcutFile = root.appendingPathComponent("shortcuts.json")
        require(FileManager.default.fileExists(atPath:shortcutFile.path) &&
                main.sidebar.search.toolTip?.contains("⇧⌘K") == true,
                "Save a shortcut to disk and refresh its tooltip")
        guard let settings = buttons.first(where:{ $0.identifier?.rawValue == "修改设置快捷键" }),
              let delegate = NSApp.delegate as? AssistantDelegate else { fail("Missing settings shortcut") }
        settings.performClick(nil)
        sendKey(main,"K",code:40,flags:[.command,.shift])
        require(warning("搜索项目"),"Name the owner when two customized shortcuts conflict")
        sendKey(main,"f",code:3,flags:.command)
        let reused = readShortcuts(shortcutFile)
        require(reused[.settings] == "⌘F" && reused[.find] == "⇧⌘K","Reload reassigned defaults from disk")
        settings.performClick(nil)
        sendKey(main,"p",code:35,flags:[.option,.command])
        require(Shortcut(delegate.statusMenu.items[1]).label == "⌥⌘P" && main.sidebar.settings.toolTip?.contains("⌥⌘P") == true,
                "Settings shortcut stays in sync with the squirrel menu and sidebar")
        let restored = readShortcuts(shortcutFile)
        require(restored[.settings] == "⌥⌘P" && restored[.find] == "⇧⌘K","Restart restores both custom shortcuts")
        let unwritable = readShortcuts(shortcutFile.appendingPathComponent("unwritable.json"))
        require(unwritable.save(restored.overrides) != nil && unwritable[.find] == "⌘F",
                "A write failure keeps the previous key mapping")
        find.performClick(nil)
        main.activation(false)
        require(find.title == "⇧⌘K","Deactivating cancels shortcut recording")
        main.activation(true)
        guard let quit = buttons.first(where:{ $0.identifier?.rawValue == "修改退出 Git Assistant快捷键" }),
              let appQuit = menu.items.first(where:{ $0.appCommand == .quit }),
              let statusQuit = delegate.statusMenu.items.first(where:{ $0.appCommand == .quit })
        else { fail("Missing editable quit shortcut") }
        quit.performClick(nil)
        sendKey(main,"q",code:12,flags:[.command,.control])
        require(warning("系统快捷键"),"Protect the system lock screen shortcut")
        sendKey(main,"q",code:12,flags:[.option,.command])
        require(quit.title == "⌥⌘Q" && Shortcut(appQuit).label == "⌥⌘Q" && Shortcut(statusQuit).label == "⌥⌘Q",
                "Update the application and squirrel quit shortcuts together")
        sendKey(main,"\u{1b}",code:53,flags:[])
        require(main.dialog == nil && main.isVisible, "Escape dismisses settings without closing the workspace")
        main.window.makeFirstResponder(nil)
        sendKey(main,"f",code:3,flags:.command)
        require(main.sidebar.search.input.currentEditor() == nil,"Old shortcut no longer triggers search")
        sendKey(main,"K",code:40,flags:[.command,.shift])
        require(main.sidebar.search.input.currentEditor() != nil,"New shortcut routes the event to project search")
        sendKey(main,"p",code:35,flags:[.option,.command])
        guard let changed = main.dialog as? SettingsView else { fail("Remapped settings shortcut failed") }
        guard let reset = changed.subviews.compactMap({ $0 as? ActionButton }).first(where:{
            $0.identifier?.rawValue == "恢复默认"
        }) else { fail("Missing reset shortcut button") }
        reset.performClick(nil)
        require(Shortcut(search).label == "⌘F" && Shortcut(delegate.statusMenu.items[1]).label == "⌘,",
                "Restore shortcuts across both menus")
        reset.performClick(nil)
        require(Shortcut(search).label == "⇧⌘K" && Shortcut(item).label == "⌥⌘P","Undo an accidental reset")
        guard let punctuation = changed.subviews.compactMap({ $0 as? ActionButton }).first(where:{
            $0.identifier?.rawValue == "修改搜索项目快捷键"
        }) else { fail("Missing shortcut for punctuation test") }
        punctuation.performClick(nil)
        sendKey(main,":",code:41,flags:[.command,.shift])
        require(punctuation.title == "⇧⌘;" && search.keyEquivalent == ":" &&
                readShortcuts(shortcutFile)[.find] == "⇧⌘;","Keep shifted punctuation when recording and reloading")
        await delay()
        click(changed.closeButton)
        await until("Click the settings close button to return to the workspace") { main.dialog == nil && main.isVisible }
        main.window.makeFirstResponder(nil)
        sendKey(main,":",code:41,flags:[.command,.shift])
        require(main.sidebar.search.input.currentEditor() != nil,"Shifted punctuation triggers the new command")
        for (flags,expected) in [(NSEvent.ModifierFlags.control,"⌃K"),(.option,"⌥K")] {
            sendKey(main,"p",code:35,flags:[.option,.command])
            guard let dialog = main.dialog as? SettingsView,
                  let key = dialog.subviews.compactMap({ $0 as? ActionButton }).first(where:{
                      $0.identifier?.rawValue == "修改搜索项目快捷键"
                  }) else { fail("Reopen settings for \(expected)") }
            key.performClick(nil)
            sendKey(main,"k",code:40,flags:flags)
            require(key.title == expected,"Record \(expected) without Command")
            dialog.closeButton.performClick(nil)
            main.window.makeFirstResponder(nil)
            sendKey(main,"k",code:40,flags:flags)
            require(main.sidebar.search.input.currentEditor() != nil,"Use \(expected) without Command")
        }
        sendKey(main,"p",code:35,flags:[.option,.command])
        guard let changed = main.dialog as? SettingsView,
              let reset = changed.subviews.compactMap({ $0 as? ActionButton }).first(where:{
                  $0.identifier?.rawValue == "恢复默认"
              }) else { fail("Missing reset after using punctuation") }
        reset.performClick(nil)
        require(readShortcuts(shortcutFile).overrides.isEmpty && Shortcut(appQuit).label == "⌘Q" &&
                Shortcut(statusQuit).label == "⌘Q","Restore defaults permanently")
        changed.closeButton.performClick(nil)
        sendKey(main,",",code:43,flags:.command)
        guard let view = main.dialog as? SettingsView else { fail("Restored settings shortcut failed") }
        view.toggle.performClick(nil)
        require(loginStatus == .enabled && view.toggle.state == .on, "Enable launch at login")
        let terminals = view.applicationMenu(.terminal)
        let editors = view.applicationMenu(.editor)
        require(terminals.items.first?.state == .on && terminals.items.first?.title == "终端" &&
                terminals.items.last?.title == "选择其他应用…" && editors.items.last?.title == "选择其他应用…",
                "Choose default apps before adding any projects")
        if let target = terminals.items.first(where:{ $0.title == "iTerm2" }) {
            terminals.performActionForItem(at:terminals.index(of:target))
            let saved = try Library.load(from:file)
            require(saved.terminal == target.toolTip && saved.editor == nil && main.dialog === view &&
                    view.applicationMenu(.terminal).items.filter { $0.state == .on }.map(\.title) == ["iTerm2"] &&
                    main.dash.terminal.toolTip?.contains("iTerm2") == true,
                    "Persist the terminal choice and synchronize the toolbar without closing settings")
        }
        if let target = main.apps.editor.candidates.last, let index = editors.items.firstIndex(where:{ $0.toolTip == target.url.path }) {
            let terminal = main.apps.terminal.current
            editors.performActionForItem(at:index)
            let saved = try Library.load(from:file)
            require(saved.editor == target.url.path && main.apps.editor.current == target && main.apps.terminal.current == terminal,
                    "An editor preference stays independent from the terminal preference")
            view.applicationMenu(.editor).performActionForItem(at:0)
        }
        try await shot(main,"13-Settings")
        let center = view.convert(view.bounds, to: main.window.contentView)
        require(abs(center.midX - main.window.contentView!.bounds.midX) < 1 &&
                abs(center.midY - main.window.contentView!.bounds.midY) < 1, "Settings centered over the workspace")
        let original = main.window.frame
        main.window.setContentSize(main.window.minSize)
        await delay()
        require(view.superview?.bounds.contains(view.frame) == true && view.subviews.allSatisfy { view.bounds.contains($0.frame) },
                "All settings fit the smallest window")
        main.window.setFrame(original,display:true)
        view.applicationMenu(.terminal).performActionForItem(at:0)
        editors.performActionForItem(at:editors.items.count-1)
        await until("Settings can choose a custom application") { main.window.attachedSheet is NSOpenPanel }
        guard let panel = main.window.attachedSheet as? NSOpenPanel else { fail("Missing application panel") }
        require(panel.prompt == "选择","The settings application picker only saves the preference")
        panel.cancel(nil)
        await until("Cancel the picker without dismissing settings") { main.window.attachedSheet == nil && main.dialog === view }
        guard let overlay = view.superview else { fail("Missing settings overlay") }
        click(overlay,at:NSPoint(x:view.frame.minX-10,y:view.frame.midY))
        await until("Click outside settings to return to the workspace") { main.dialog == nil && main.isVisible }
        main.sidebar.settings.performClick(nil)
        await delay(360)
        guard let reopened = main.dialog as? SettingsView else {
            fail("Missing settings popover from sidebar")
        }
        require(reopened.toggle.state == .on, "Sidebar settings reflect the registered login item")
        require(main.window.firstResponder === reopened, "Reopening settings leaves the enabled switch unfocused")
        click(reopened.toggle)
        await delay()
        require(loginStatus == .notRegistered && reopened.toggle.state == .off, "Disable launch at login")
        require(main.window.firstResponder !== reopened.toggle, "No lingering keyboard focus after a mouse click")
        loginStatus = .notFound
        main.activation(true)
        require(!reopened.toggle.isEnabled && reopened.detail.stringValue.contains("应用程序"),
                "Unavailable login item shows installation guidance")
        loginStatus = .notRegistered
        main.activation(true)
        failLoginUpdate = true
        reopened.toggle.performClick(nil)
        require(main.alert == nil && main.dialog != nil && !reopened.toggle.isEnabled && reopened.toggle.state == .off &&
                reopened.detail.stringValue.contains("允许"),
                "Pending approval explains why launch is off")
        reopened.manage.performClick(nil)
        require(openedSettings && loginStatus == .requiresApproval, "Open Login Items without registering again")
        loginStatus = .enabled
        main.activation(true)
        require(reopened.toggle.isEnabled && reopened.toggle.state == .on,
                "Refresh after approval in System Settings")
        reopened.toggle.performClick(nil)
        require(main.alert != nil && reopened.toggle.state == .on && loginStatus == .enabled,
                "Failed removal restores the system state and reports the error")
        main.alert?.buttons.first?.performClick(nil)
        await until("Dismiss login item error") { main.alert == nil && main.window.attachedSheet == nil }
    }
    static func checkTheme(_ main:MainWindow) async throws {
        main.showSettings()
        guard let view = main.dialog as? SettingsView else { fail("Missing theme controls") }
        require(Ink.theme == .blue && view.themeButtons.count == 6 && view.themeButtons[0].state == .on,
                "Default to blue with six accent choices")
        let options = view.appearanceButtons
        require(options.map { $0.accessibilityLabel() } == ["浅色","深色","跟随系统"] &&
                options.map(\.state) == [.off,.off,.on] && NSApp.appearance == nil && main.window.appearance == nil,
                "Default to system appearance and offer three preview buttons in macOS order")
        options[0].performClick(nil)
        await until("Switch the entire window to light appearance") {
            main.root.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .aqua && NSApp.appearance?.name == .aqua
        }
        require(options.map(\.state) == [.on,.off,.off] && view.themeButtons[0].state == .on,
                "Appearance and accent have separate radio groups")
        try await shot(main,"26-LightSettings")
        view.themeButtons[1].performClick(nil)
        let preferences = try Library.load(from:file)
        require(Ink.theme == .purple && preferences.theme == "purple" && preferences.appearance == "light" &&
                options[0].state == .on && main.dialog === view &&
                view.themeButtons.filter { $0.state == .on } == [view.themeButtons[1]],
                "Persist the accent and appearance independently without dismissing settings")
        Ink.theme = .blue
        let restored = Workspace(file:file)
        restored.start()
        require(Ink.theme == .purple && restored.appearance == .light, "Restore both appearance preferences on startup")
        options[1].performClick(nil)
        await until("Switch the entire window to dark appearance") {
            main.root.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua && NSApp.appearance?.name == .darkAqua
        }
        require(options.map(\.state) == [.off,.on,.off] && view.themeButtons[1].state == .on,
                "Switching to dark retains the selected accent")
        let original = main.window.frame
        main.window.setContentSize(main.window.minSize)
        await delay()
        require(view.superview?.bounds.contains(view.frame) == true && view.subviews.allSatisfy { view.bounds.contains($0.frame) },
                "Theme controls fit the smallest window")
        try await shot(main,"25-AccentSettings")
        main.window.setFrame(original,display:true)
        view.closeButton.performClick(nil)
        main.showSettings()
        guard let reopened = main.dialog as? SettingsView else { fail("Missing theme controls on reopen") }
        require(reopened.themeButtons[1].state == .on && reopened.appearanceButtons[1].state == .on,
                "Reopened settings show the saved appearance and accent")
        for (index,theme) in AccentTheme.allCases.enumerated().reversed() {
            reopened.themeButtons[index].performClick(nil)
            require(Ink.theme == theme && reopened.themeButtons.filter { $0.state == .on } == [reopened.themeButtons[index]],
                    "Select accent " + theme.rawValue)
        }
        reopened.appearanceButtons[2].performClick(nil)
        let follow = try Library.load(from:file)
        require(NSApp.appearance == nil && main.window.appearance == nil && follow.appearance == "system" &&
                reopened.appearanceButtons.map(\.state) == [.off,.off,.on],
                "Follow system clears appearance overrides and persists the choice")
        // Cover history, branch popovers and calendar controls in light mode on dark Macs too.
        reopened.appearanceButtons[0].performClick(nil)
        reopened.closeButton.performClick(nil)
    }

    static func checkWeekTheme(_ main:MainWindow) async throws {
        let model = main.model, dash = main.dash
        func canvasBrightness() -> CGFloat {
            let image = capture(main.window,view:dash)
            guard let pixel = image.colorAt(x:image.pixelsWide-12,y:image.pixelsHigh/2)?.usingColorSpace(.sRGB)
                else { fail("Cannot read the dashboard background") }
            return pixel.brightnessComponent
        }
        guard let delegate = NSApp.delegate as? AssistantDelegate else { fail("Missing menu bar") }
        let before = await recentEntries()
        delegate.recentMenu.end()
        let version = model.contentVersion
        main.showSettings()
        guard let themed = main.dialog as? SettingsView else { fail("Missing theme settings") }
        themed.themeButtons[1].performClick(nil)
        themed.appearanceButtons[1].performClick(nil)
        themed.closeButton.performClick(nil)
        try await shot(main,"24-Theme")
        require(canvasBrightness() < 0.3, "Custom dashboard draws a dark canvas")
        main.showSettings()
        guard let light = main.dialog as? SettingsView else { fail("Missing appearance settings") }
        light.appearanceButtons[0].performClick(nil)
        light.closeButton.performClick(nil)
        try await shot(main,"27-LightWeek")
        require(canvasBrightness() > 0.9, "Custom dashboard draws a light canvas after switching")
        require(Ink.theme == .purple && model.contentVersion == version && dash.export.isEnabled &&
                model.allProjects && model.filteringSelf && model.period == .week && model.appearance == .light,
                "Change appearance without reloading Git or clearing filters")
        let after = await recentEntries()
        delegate.recentMenu.end()
        require(after.count == 10 && after.map(\.commit) == before.map(\.commit) &&
                after.map(\.path) == before.map(\.path) && delegate.statusMenu.items.count == 4,
                "Changing accent preserves the latest ten menu commits and their project order")
        _ = await preview(main,excel:true)
        try await shot(main,"28-LightExport")
        main.closePopup()
        main.showSettings()
        guard let defaults = main.dialog as? SettingsView else { fail("Missing theme settings on reopen") }
        defaults.themeButtons[0].performClick(nil)
        defaults.appearanceButtons[2].performClick(nil)
        defaults.closeButton.performClick(nil)
    }

    // Run a second menu bar app so that losing focus is a real cross-process event.
    static func runMenuPeer() -> Never {
        NSApp.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.title = "QA"
        let activating = CommandLine.arguments.contains("--activate")
        let style:NSWindow.StyleMask = activating ? [.titled] : [.titled,.nonactivatingPanel]
        let panel = NSPanel(contentRect:box(0,0,180,64),styleMask:style,backing:.buffered,defer:false)
        panel.title = "QA menu"
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { exit(2) }
        Task { @MainActor in
            // Let AppKit settle the accessory's launch before opening its panel.
            await delay(350)
            guard let frame = item.button?.window?.frame else { exit(3) }
            panel.setFrameTopLeftPoint(NSPoint(x:frame.midX-90,y:frame.minY))
            for _ in 0..<4 {
                if activating { NSApp.activate(ignoringOtherApps:true) }
                panel.makeKeyAndOrderFront(nil)
                await delay(200)
                if panel.isKeyWindow && (!activating || NSRunningApplication.current.isActive) { break }
            }
            guard panel.isKeyWindow else { exit(4) }
            guard !activating || NSRunningApplication.current.isActive else { exit(6) }
            NotificationCenter.default.addObserver(forName:NSWindow.didResignKeyNotification,
                                                   object:panel,queue:.main) { _ in
                DispatchQueue.main.async {
                    panel.orderOut(nil)
                    exit(0)
                }
            }
            FileHandle.standardOutput.write(Data([1]))
        }
        withExtendedLifetime(item) { NSApp.run() }
        exit(5)
    }

    static func checkStatusItem(_ main:MainWindow) async throws {
        guard let delegate = NSApp.delegate as? AssistantDelegate, let item = delegate.statusItem,
              let button = item.button else { fail("Missing menu bar item") }
        let menu = delegate.statusMenu
        require(button.image?.isTemplate == true && item.menu == nil && menu.items.map(\.title) == [
            "显示 Git Assistant", "设置…", "", "退出 Git Assistant"
        ], "Squirrel status button and secondary menu")
        delegate.recentMenu.begin()
        require(menu.items.contains { $0.title.contains("添加项目") && !$0.isEnabled },
                "Empty menu offers a way to get started")
        delegate.recentMenu.end()
        main.window.performClose(nil)
        await until("Close window while app stays available") { !main.isVisible }
        require(main.model.readsSuspended && main.window == nil && main.root == nil, "Closing releases the client and suspends Git reads")
        button.performClick(nil)
        let recent = delegate.recentPanel
        await until("Click squirrel opens only the lightweight panel") { recent.panel.isVisible && !recent.loading }
        require(main.window == nil && main.root == nil && main.model.readsSuspended && !recent.view.export.isEnabled,
                "A closed client stays closed and an empty panel has no export")
        // macOS may deliver the menu-bar press without the button's NSWindow
        // before forwarding the release to the status item's action.
        func pressInMenuBar(outside:Bool = false) {
            guard let host = button.window else { fail("Missing menu-bar host") }
            let icon = host.convertToScreen(button.convert(button.bounds,to:nil))
            let location = NSPoint(x:outside ? icon.minX - 2 : icon.midX,y:icon.midY)
            guard let press = NSEvent.mouseEvent(with:.leftMouseDown,location:location,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,
                eventNumber:1,clickCount:1,pressure:1) else { fail("Missing menu-bar press") }
            NSApp.sendEvent(press)
        }
        pressInMenuBar()
        require(recent.panel.isVisible, "A press on the squirrel waits for the button action")
        button.performClick(nil)
        require(!recent.panel.isVisible && !main.isVisible,
                "A forwarded second click on the squirrel closes the panel without reopening it")
        button.performClick(nil)
        pressInMenuBar(outside:true)
        require(!recent.panel.isVisible, "Pressing just outside the squirrel still dismisses the panel")
        for _ in 0..<2 {
            click(button)
            await until("A native squirrel click opens the panel") { recent.panel.isVisible }
            click(button)
            await until("The next native squirrel click closes the panel") { !recent.panel.isVisible }
        }
        button.performClick(nil)
        recent.view.open.performClick(nil)
        await until("Explicit Open shows the client and resumes reads") {
            !recent.panel.isVisible && main.isVisible && NSApp.isActive && !main.model.readsSuspended
        }
        main.window.performClose(nil)
        menu.update()
        menu.performActionForItem(at:1)
        await until("Open settings from menu bar after closing") {
            main.isVisible && main.dialog is SettingsView
        }
        main.window.cancelOperation(nil)
        require(main.dialog == nil, "Escape dismisses settings")
        NSApp.hide(nil)
        await until("Hide the client before opening the empty panel") { NSApp.isHidden && !NSApp.isActive }
        await delay()
        for activating in [false,true] {
            let peer = Process(), ready = Pipe()
            peer.executableURL = Bundle.main.executableURL
            peer.arguments = activating ? ["--menu-peer","--activate"] : ["--menu-peer"]
            peer.standardOutput = ready
            try peer.run()
            var bytes = ready.fileHandleForReading.bytes.makeAsyncIterator()
            let opened = try await bytes.next()
            guard opened == 1 else {
                await until("Menu peer stopped during launch") { !peer.isRunning }
                fail("Menu peer launch failed (activating \(activating), exit \(peer.terminationStatus))")
            }
            require(peer.isRunning && NSApp.isHidden,
                    "Another menu bar app has its transient panel open (activating \(activating))")
            if activating {
                require(NSWorkspace.shared.frontmostApplication?.processIdentifier == peer.processIdentifier,
                        "The other menu bar app owns foreground activation")
            }
            click(button)
            await until("The empty panel can be opened from a different app") { recent.panel.isVisible }
            await until("Menu peer finished") { !peer.isRunning }
            require(peer.terminationStatus == 0,
                    "The other app dismissed its panel on focus loss (exit \(peer.terminationStatus))")
            // The peer may exit before AppKit delivers the new key window notification.
            await until("The recent panel takes keyboard focus from the previous menu bar panel") {
                recent.panel.isVisible && recent.panel.isKeyWindow
            }
            // AppKit can report isActive while a nonactivating panel holds keyboard focus.
            require(!NSRunningApplication.current.isActive && NSApp.isHidden && !main.isVisible && main.model.readsSuspended,
                    "Opening an empty panel keeps the main window and application hidden")
            pressInMenuBar()
            button.performClick(nil)
            require(!recent.panel.isVisible && !NSRunningApplication.current.isActive && NSApp.isHidden && !main.isVisible,
                    "A second click dismisses the panel without activating the hidden client")
        }
        button.performClick(nil)
        recent.view.open.performClick(nil)
        await until("Open restores a hidden window") { main.isVisible && NSApp.isActive && !NSApp.isHidden }
    }

    static func recentEntries() async -> [RecentMenu.Entry] {
        guard let delegate = NSApp.delegate as? AssistantDelegate else { fail("Missing status menu") }
        delegate.recentMenu.begin()
        await until("Read recent commits from the status menu") { !delegate.recentMenu.loading }
        delegate.statusMenu.update()
        return delegate.statusMenu.items.compactMap { $0.representedObject as? RecentMenu.Entry }
    }

    static func checkTracking(_ delegate:AssistantDelegate) {
        guard let button = delegate.statusItem?.button else { fail("Missing squirrel") }
        let deadline = Date().addingTimeInterval(6)
        var count = 0
        let timer = Timer(timeInterval:0.05,repeats:true) { timer in
            MainActor.assumeIsolated {
                let menu = delegate.statusMenu
                guard !delegate.recentMenu.loading || Date() >= deadline else { return }
                count = menu.items.filter { $0.representedObject is RecentMenu.Entry && $0.isEnabled }.count
                timer.invalidate()
                menu.cancelTracking()
            }
        }
        RunLoop.main.add(timer,forMode:.common)
        RunLoop.main.add(timer,forMode:.eventTracking)
        delegate.recentMenu.popUp(at:button)
        timer.invalidate()
        require(count == 10 && delegate.statusMenu.items.count == 4,
                "Native menu updates while tracking and clears temporary items on dismissal")
    }

    static func checkRange(_ main:MainWindow, _ spec:Fixture) async throws {
        let model = main.model, dash = main.dash
        let cal = model.dates.calendar
        let today = cal.startOfDay(for:Date())
        func ago(_ n:Int) -> Date { cal.date(byAdding:.day,value:-n,to:today)! }
        func edit(_ button:ActionButton) async -> RangePicker {
            button.performClick(nil)
            await delay(340)
            guard let picker = main.dialog as? RangePicker else { fail("Missing range picker") }
            return picker
        }
        require(dash.picker.segments.count == 4,"Custom date segment")
        let picker = await edit(dash.picker.segments[3])
        require(picker.confirm.nextKeyView === picker.start && picker.start.nextKeyView === picker.end,
                "Date fields share a closed keyboard loop")
        picker.last7.performClick(nil)
        require(cal.isDate(picker.start.dateValue, inSameDayAs:ago(6)) && cal.isDateInToday(picker.end.dateValue), "Last seven days")
        picker.last30.performClick(nil)
        require(cal.isDate(picker.start.dateValue, inSameDayAs:ago(29)) && cal.isDateInToday(picker.end.dateValue), "Last thirty days")
        picker.start.dateValue = today
        picker.end.dateValue = ago(1)
        picker.confirm.performClick(nil)
        require(main.dialog != nil && picker.detail.stringValue.contains("不能晚于"),"Reject reversed dates")
        picker.start.dateValue = ago(28)
        picker.end.dateValue = today
        picker.end.sendAction(picker.end.action,to:picker.end.target)
        require(picker.detail.stringValue == "共 29 天","Inclusive day count")
        try await shot(main,"14-RangePicker")
        picker.confirm.performClick(nil)
        await until("Custom interval retrieves full results") {
            model.rangeRecords.count == spec.total && !model.rangeLoading && dash.export.isEnabled
        }
        require(model.statsInterval.start == ago(28) && model.statsInterval.end == ago(-1) &&
                model.history.count == 80 && dash.charts.days.isEmpty && !dash.picker.next.isHidden && !dash.picker.next.isEnabled,
                "Custom range includes endpoints beyond history pagination")
        try await shot(main,"15-Custom")
        dash.picker.previous.performClick(nil)
        await until("Previous custom interval has the same length") {
            !model.rangeLoading && model.statsInterval.start == ago(57) && model.statsInterval.end == ago(28)
        }
        dash.picker.next.performClick(nil)
        await until("Next custom interval restores the original results") {
            !model.rangeLoading && model.rangeRecords.count == spec.total && dash.export.isEnabled
        }
        let scroll = dash.timeline.scroll, clip = scroll.contentView
        clip.scroll(to:NSPoint(x:0,y:max(0,(scroll.documentView?.frame.height ?? 0)-clip.bounds.height)))
        scroll.reflectScrolledClipView(clip)
        await until("Last record is visible after scrolling") {
            dash.timeline.visibleRows[spec.total-1]?.record?.oid == model.rangeRecords.last?.oid
        }
        func checkExport(_ count:Int, mine:Bool, filename:String) async throws {
            let url = root.appendingPathComponent(filename)
            main.exportDestination = { name in
                let project = URL(fileURLWithPath:spec.paths[0]).lastPathComponent
                require(name.hasPrefix(project + "_") && name.hasSuffix(".txt"),"Text report name")
                return url
            }
            let view = await preview(main)
            view.confirm.performClick(nil)
            await until("Export \(count) records") { FileManager.default.fileExists(atPath:url.path) }
            let text = try String(contentsOf:url,encoding:.utf8)
            require(text == view.text.string,"Saved single project matches TXT preview")
            let lines = text.split(separator:"\n").dropFirst(7)
            require(lines.count == count && text.contains("共 \(count) 次提交") &&
                    text.contains("分支　develop") && text.contains("kai@example.test") != mine &&
                    zip(lines,model.rangeRecords).allSatisfy { $0.contains($1.oid) },
                    "Export matches ordered list, branch and author filter")
        }
        try await checkExport(spec.total,mine:true,filename:"mine.txt")
        model.setMine(false)
        require(!dash.export.isEnabled,"Do not export stale rows during filter change")
        await until("Custom dates survive author change") { model.rangeRecords.count == spec.total+1 && dash.export.isEnabled }
        try await checkExport(spec.total+1,mine:false,filename:"all.txt")
        model.setMine(true)
        await until("Restore custom filter") { model.rangeRecords.count == spec.total && model.activity != nil && !model.pageLoading }
        let sameDay = await edit(dash.picker.dateButton)
        require(sameDay.start.dateValue == ago(28) && sameDay.end.dateValue == today,"Editing retains both dates")
        sameDay.start.dateValue = ago(1)
        sameDay.end.dateValue = ago(1)
        sameDay.confirm.performClick(nil)
        await until("One-day custom range") { model.rangeRecords.count == 1 && model.statsInterval == model.dates.interval(.day,at:ago(1)) }
        try await checkExport(1,mine:true,filename:"yesterday.txt")
        let empty = await edit(dash.picker.segments[3])
        empty.start.dateValue = ago(60)
        empty.end.dateValue = ago(59)
        empty.confirm.performClick(nil)
        await until("Empty range has no stale rows or export") { model.rangeRecords.isEmpty && !model.rangeLoading && !dash.export.isEnabled }
        dash.picker.segments[0].performClick(nil)
        dash.picker.today.performClick(nil)
        await until("Return to preset period") { !dash.picker.next.isHidden && model.rangeRecords.count == spec.overview[0] }
    }

    static func checkProjectFilter(_ main:MainWindow) async throws {
        let model = main.model, dash = main.dash
        let projects = model.projectGroups, interval = model.statsInterval
        let included = [projects[1],projects[2]]
        func openPicker() async -> ProjectPicker {
            dash.projectFilter.performClick(nil)
            await delay(320)
            guard let picker = main.dialog as? ProjectPicker,
                  picker.window != nil else { fail("Project picker missing") }
            return picker
        }
        let picker = await openPicker()
        require(picker.search.input.currentEditor() != nil, "Project search receives keyboard focus")
        require(!dash.projectFilter.isHidden && picker.all.state == .on && picker.rows.count == projects.count &&
                picker.rows.allSatisfy { $0.state == .on }, "Project filter starts with every project checked")
        picker.all.performClick(nil)
        require(picker.rows.allSatisfy { $0.state == .off } && !picker.confirm.isEnabled,
                "Clear all for a new selection without applying an empty scope")
        picker.rows[2].performClick(nil)
        picker.rows[1].performClick(nil)
        require(picker.all.state == .mixed && picker.confirm.isEnabled && model.projectGroups == projects,
                "Keep project checks pending until applied")
        picker.search.replace("merchant")
        require(picker.rows.filter { !$0.isHidden }.count == 1, "Search filters the project checklist")
        picker.search.replace("")
        require(picker.rows[1].state == .on && picker.rows[2].state == .on, "Search preserves project checks")
        guard let delegate = NSApp.delegate as? AssistantDelegate, let button = delegate.statusItem?.button else { fail("Missing squirrel") }
        if !NSApp.isActive { delegate.statusMenu.performActionForItem(at:0) }
        await until("Project picker is in front before hiding") {
            NSApp.isActive && main.isVisible && !NSApp.isHidden && main.dialog === picker
        }
        NSApp.hide(nil)
        await until("Hide the client with a dialog open") { NSApp.isHidden && !NSApp.isActive }
        await delay()
        model.refresh(all:true,force:true)
        require(model.readsSuspended && !model.isReading && !model.rangeLoading,
                "A hidden client suspends reads even when a refresh arrives")
        button.performClick(nil)
        await until("Hidden client can still show the independent menu panel") {
            delegate.recentPanel.panel.isVisible && !delegate.recentPanel.loading
        }
        require(!NSRunningApplication.current.isActive && NSApp.isHidden && !main.isVisible && model.readsSuspended && main.dialog === picker,
                "Menu never activates the hidden client or clears pending dialog choices")
        let panel = delegate.recentPanel
        panel.view.projects.performClick(nil)
        guard let chooser = panel.picker else { fail("Missing menu project search") }
        await delay()
        require(chooser.search.input.currentEditor() != nil && !main.isVisible,
                "Search can receive text without showing the client")
        chooser.search.replace("merchant")
        require(chooser.rows.filter { !$0.isHidden }.count == 1 && chooser.search.input.nextKeyView === chooser.all,
                "Search and keyboard navigation work inside the menu panel")
        chooser.dismiss.performClick(nil)
        panel.view.export.performClick(nil)
        await until("Show the real menu export dialog") { panel.panel.attachedSheet is NSSavePanel }
        guard let sheet = panel.panel.attachedSheet as? NSSavePanel else { fail("Missing menu export sheet") }
        require(panel.saving && !panel.view.export.isEnabled && !panel.view.author.isEnabled &&
                !main.isVisible && sheet.nameFieldStringValue.contains("10条"),
                "Only the recent panel presents a save sheet and freezes the ten visible rows")
        sheet.cancel(nil)
        await until("Cancel the menu save dialog and restore the filters") {
            !panel.saving && panel.panel.attachedSheet == nil && panel.view.export.isEnabled && panel.view.author.isEnabled
        }
        require(!main.isVisible && main.dialog === picker && panel.panel.isVisible && main.pendingExports == 0,
                "Cancel keeps the client hidden and preserves pending main-window checks")
        panel.view.open.performClick(nil)
        await until("Restore the client with its open dialog") { main.isVisible && NSApp.isActive && !NSApp.isHidden }
        require(!model.readsSuspended, "Showing the client enables range queries again")
        require(main.dialog === picker && picker.rows.map(\.state) == [.off,.on,.on,.off,.off],
                "Keep pending project checks when toggling the squirrel")
        try await shot(main,"18-ProjectPicker")
        picker.confirm.performClick(nil)
        require(!dash.export.isEnabled && model.rangeRecords.isEmpty,"Never export previous selection while loading")
        await until("Only checked projects feed chart, timeline and skip status in sidebar order") {
            model.projectGroups == included && model.rangeRecords == included.flatMap(\.records) &&
            dash.charts.accessibilityLabel()?.hasPrefix("区间提交 2 次") == true &&
            dash.skipped.isHidden && dash.export.isEnabled &&
            model.statsInterval == interval && dash.timeline.visibleRows[0]?.record == model.rangeRecords.first
        }
        try await shot(main,"19-SelectedProjects")
        let recent = await recentEntries()
        require(Set(recent.map(\.path)) == Set(included.map(\.path)) &&
                recent.map(\.commit.date) == recent.map(\.commit.date).sorted(by:>),
                "Recent commits merge only checked repositories in reverse chronological order")
        (NSApp.delegate as? AssistantDelegate)?.recentMenu.end()
        var groupedCopy = ""
        let originalCopy = model.clipboard.copyToClipboard
        model.clipboard.copyToClipboard = { groupedCopy = $0; return true }
        dash.timeline.visibleRows[0]?.copy.performClick(nil)
        await until("Copy full message from the correct project in a grouped report") {
            groupedCopy == included[0].records[0].oid + "\nfeat: 新增列表页\n\n项目 1"
        }
        model.clipboard.copyToClipboard = originalCopy
        let workbook = root.appendingPathComponent("selected.xlsx")
        main.exportDestination = { name in
            require(name.hasPrefix("所选项目_") && name.hasSuffix(".xlsx"),"Selected workbook filename")
            return workbook
        }
        let firstPreview = await preview(main,excel:true)
        firstPreview.dismiss.performClick(nil)
        require(main.dialog == nil && !FileManager.default.fileExists(atPath:workbook.path),"Cancel preview without saving")
        let excel = await preview(main,excel:true)
        func checkCell(_ column:Int, _ expected:String, _ message:String) {
            let cell = excel.table.view(atColumn:column,row:0,makeIfNecessary:false) as? NSTableCellView
            let label = cell?.textField
            let rect = label.map { excel.table.convert($0.bounds,from:$0) } ?? .zero
            let visible = excel.table.visibleRect
            let header = excel.table.headerView.map { excel.table.convert($0.bounds,from:$0) } ?? .zero
            let readable = !rect.isEmpty && visible.contains(rect) && !header.intersects(rect)
            if label?.stringValue != expected || !readable {
                print("Cell",column,label?.stringValue ?? "missing",rect,"visible",visible,"header",header)
                fflush(stdout)
            }
            require(label?.stringValue == expected && readable, message)
        }
        require(excel.sheets.itemTitles == ["汇总"] + included.map(\.name) && excel.table.numberOfRows == 2,
                "Workbook lists only selected projects")
        try await shot(main,"20-ExportPreview")
        checkCell(0,included[0].name,"First summary project is visible")
        excel.sheets.selectItem(at:2)
        excel.sheets.sendAction(excel.sheets.action,to:excel.sheets.target)
        require(excel.table.numberOfRows == included[1].records.count &&
                excel.table.tableColumns.first?.title == "提交时间", "Inspect project worksheet")
        try await shot(main,"22-Worksheet")
        checkCell(2,included[1].records[0].subject,"First worksheet title is visible")
        excel.sheets.selectItem(at:0)
        excel.sheets.sendAction(excel.sheets.action,to:excel.sheets.target)
        require(excel.table.numberOfRows == 2 && excel.table.tableColumns.first?.title == "项目",
                "Return from a shorter sheet to the summary")
        await delay()
        checkCell(0,included[0].name,"First project is visible on return")
        excel.sheets.selectItem(at:2)
        excel.sheets.sendAction(excel.sheets.action,to:excel.sheets.target)
        require(excel.table.numberOfRows == included[1].records.count && excel.table.tableColumns.count == 5,
                "Reopen a shorter worksheet without stale rows")
        excel.format.selectedSegment = 1
        excel.format.sendAction(excel.format.action,to:excel.format.target)
        excel.format.selectedSegment = 0
        excel.format.sendAction(excel.format.action,to:excel.format.target)
        await delay()
        require(excel.confirm.isEnabled && excel.sheets.indexOfSelectedItem == 2 && !excel.sheets.isHidden,
                "Returning to Excel keeps the selected worksheet")
        excel.confirm.performClick(nil)
        await until("Write selected Excel workbook") { FileManager.default.fileExists(atPath:workbook.path) }
        let data = try Data(contentsOf:workbook)
        require(data.starts(with:[0x50,0x4b,0x03,0x04]),"Exported XLSX is a ZIP package")
        let url = root.appendingPathComponent("selected.txt")
        main.exportDestination = { name in
            require(name.hasPrefix("所选项目_"),"Selected project report name")
            return url
        }
        let view = await preview(main)
        view.confirm.performClick(nil)
        await until("Write selected projects report") { FileManager.default.fileExists(atPath:url.path) }
        let text = try String(contentsOf:url,encoding:.utf8)
        require(text == view.text.string,"Saved selection matches grouped TXT preview")
        let headers = text.split(separator:"\n").filter { $0.hasPrefix("项目　") }
        require(headers.count == 2 && zip(headers,included).allSatisfy { $0.hasPrefix("项目　\($1.name) ·") } &&
                text.contains("合计 2 个项目，共 2 次提交") && !text.contains("已跳过") &&
                !text.contains(projects[0].records[0].oid), "Export excludes unchecked projects and their warnings")
        dash.picker.segments[0].performClick(nil)
        model.setMine(false)
        await until("Refresh available once the new date and author have loaded") {
            !dash.refresh.isHidden && dash.refresh.isEnabled && dash.export.isEnabled
        }
        dash.refresh.performClick(nil)
        await until("Preserve checked projects through date, author and refresh changes") {
            model.statsInterval != interval && model.projectGroups.map(\.path) == included.map(\.path) &&
            dash.charts.summary?.total == 2 && dash.export.isEnabled
        }
        let edit = await openPicker()
        require(edit.rows.map(\.state) == [.off,.on,.on,.off,.off],"Reopen with the applied checkmarks")
        edit.all.performClick(nil)
        require(edit.rows.allSatisfy { $0.state == .on },"Select all from a partial selection")
        edit.dismiss.performClick(nil)
        require(main.dialog == nil && model.projectGroups.map(\.path) == included.map(\.path),"Cancel keeps selection")
        model.setMine(true)
        model.chooseRange(from:interval.start,through:interval.end.addingTimeInterval(-1))
        let restore = await openPicker()
        restore.all.performClick(nil)
        restore.confirm.performClick(nil)
        await until("Select all restores the original project groups and skipped projects") {
            model.projectGroups == projects && dash.export.isEnabled && !dash.skipped.isHidden
        }
    }

    static func checkProjects(_ main:MainWindow, _ spec:Fixture) async throws {
        let model = main.model, dash = main.dash
        model.setMine(false)
        main.sidebar.allProjects.performClick(nil)
        await until("All projects defaults to my own commits across local branches") {
            model.filteringSelf && model.rangeRecords.count == spec.overview[0]+5 && dash.export.isEnabled
        }
        require(model.rangeRecords.contains { $0.email == "lin@work.test" } &&
                !model.rangeRecords.contains { $0.email == "kai@example.test" },
                "Use each project's own author email")
        require(model.projectGroups.map { $0.records.count } == [spec.overview[0]+2,1,1,1,0] &&
                model.skippedProjects.count == 1 && dash.charts.summary?.total == model.rangeRecords.count,
                "All projects chart, groups and list agree")
        try await shot(main,"16-AllProjects")
        guard let delegate = NSApp.delegate as? AssistantDelegate else { fail("Missing menu bar") }
        delegate.recentMenu.begin()
        delegate.recentMenu.end()
        let combined = await recentEntries()
        require(combined.count == 10 && combined.map(\.commit.date) == combined.map(\.commit.date).sorted(by:>) &&
                !combined.contains { $0.commit.email == "kai@example.test" } &&
                delegate.statusMenu.items.contains { $0.title == "已跳过 1 个项目" },
                "After a quick reopen, limit the entire menu to ten and explain projects missing an email")
        delegate.recentMenu.end()
        require(dash.timeline.expandedProjects.count == 1, "Expand only the first project initially")
        dash.timeline.projectButtons.first?.performClick(nil)
        require(dash.timeline.expandedProjects.isEmpty, "Collapse project commits")
        dash.timeline.projectButtons.first?.performClick(nil)
        require(dash.timeline.expandedProjects.count == 1, "Restore project commits")
        dash.skipped.performClick(nil)
        await until("Explain missing email without counting another author") {
            main.alert?.informativeText.contains("recipe-catalog") == true &&
            main.alert?.informativeText.contains("邮箱") == true
        }
        main.alert?.buttons.first?.performClick(nil)
        await until("Dismiss skipped projects") { main.alert == nil && main.window.attachedSheet == nil }
        dash.picker.segments[1].performClick(nil)
        await until("All projects week covers every local branch") {
            model.rangeRecords.count == spec.overview[1]+5 && dash.export.isEnabled &&
            dash.charts.summary?.total == model.rangeRecords.count
        }
        try await shot(main,"16b-Week")
        try await checkWeekTheme(main)
        dash.picker.custom.performClick(nil)
        await delay(340)
        guard let picker = main.dialog as? RangePicker else { fail("All projects range picker") }
        let calendar = model.dates.calendar, today = calendar.startOfDay(for:Date())
        picker.start.dateValue = calendar.date(byAdding:.day,value:-28,to:today)!
        picker.end.dateValue = today
        picker.confirm.performClick(nil)
        require(!dash.export.isEnabled,"Disable stale all-project export")
        await until("All projects custom dates include every matching record") {
            model.rangeRecords.count == spec.total+5 && dash.export.isEnabled &&
            model.projectGroups.first?.records.count == spec.total+2
        }
        let frame = main.window.frame
        main.window.setContentSize(main.window.minSize)
        await delay()
        dash.timeline.projectButtons.last?.performClick(nil)
        await delay()
        let scroll = dash.timeline.scroll, clip = scroll.contentView
        clip.scroll(to:NSPoint(x:0,y:max(0,(scroll.documentView?.frame.height ?? 0)-clip.bounds.height)))
        scroll.reflectScrolledClipView(clip)
        await until("Last project is visible in compact view") {
            dash.timeline.visibleRows[spec.total+4]?.record == model.rangeRecords.last
        }
        try await shot(main,"17-AllRange")
        main.window.setFrame(frame,display:true)
        let url = root.appendingPathComponent("projects.txt")
        main.exportDestination = { name in
            require(name.hasPrefix("全部项目_") && name.hasSuffix(".txt"),"All projects report name")
            return url
        }
        let view = await preview(main)
        view.confirm.performClick(nil)
        await until("Write all projects report") { FileManager.default.fileExists(atPath:url.path) }
        let report = try String(contentsOf:url,encoding:.utf8)
        require(report == view.text.string,"All projects including folded records match TXT preview")
        let lines = report.split(separator:"\n")
        let headers = lines.filter { $0.hasPrefix("项目　") }
        let groups = model.projectGroups.filter { !$0.records.isEmpty }
        require(headers.count == 4 && zip(headers,groups).allSatisfy { line, group in
            line.hasPrefix("项目　\(group.name) · \(group.records.count) 次提交")
        } && report.contains("合计 4 个项目，共 \(spec.total+5) 次提交") &&
            report.contains("已跳过 1 个项目") && !report.contains("kai@example.test") && !report.contains(root.path),
            "Report includes ordered project subtotals, skips and grand total")
        let rows = lines.filter { !$0.hasPrefix("提交时间") && $0.split(separator:"\t").count == 5 }
        require(rows.count == spec.total+5 && zip(rows,model.rangeRecords).allSatisfy { $0.contains($1.oid) },
                "Grouped text matches all visible rows in order")
        try await checkProjectFilter(main)
        model.setMine(false)
        await until("All authors includes unconfigured projects and colleague") {
            model.rangeRecords.count == spec.total+6 && model.skippedProjects.isEmpty && dash.export.isEnabled
        }
        model.setMine(true)
        await until("Restore my cross-project commits") { model.rangeRecords.count == spec.total+5 && dash.export.isEnabled }
        let original = URL(fileURLWithPath:spec.paths[3])
        let moved = root.appendingPathComponent("temporarily-unavailable")
        try FileManager.default.moveItem(at:original,to:moved)
        model.refresh(all:true,force:true)
        await until("Missing repository does not block other projects") {
            model.rangeRecords.count == spec.total+4 && model.skippedProjects.count == 2 && dash.export.isEnabled
        }
        try FileManager.default.moveItem(at:moved,to:original)
        model.refresh(all:true,force:true)
        await until("Recovered project rejoins the same date range") {
            model.rangeRecords.count == spec.total+5 && model.skippedProjects.count == 1 && dash.export.isEnabled
        }
        model.jump(to:today,period:.day)
        dash.goBack.performClick(nil)
        await until("Back restores project") { !model.allProjects && model.snapshot != nil }
        dash.goForward.performClick(nil)
        await until("Forward restores project statistics") { model.allProjects && !model.rangeLoading }
        main.sidebar.items[0].performClick(nil)
        await until("Return to single project with original author filter") {
            model.snapshot != nil && !model.filteringSelf && !model.rangeLoading && dash.projectFilter.isHidden
        }
        model.setMine(true)
        await until("Restore original project") { model.activity != nil && !model.pageLoading }
    }

    static func checkCommitRefresh(_ main:MainWindow, folder:URL) async throws {
        func commit(_ title:String) throws {
            let git = Process()
            git.currentDirectoryURL = folder
            git.executableURL = URL(fileURLWithPath:"/usr/bin/git")
            var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
            env["GIT_CONFIG_GLOBAL"] = "/dev/null"
            env["GIT_CONFIG_NOSYSTEM"] = "1"
            git.environment = env
            git.arguments = ["-c","core.hooksPath=/dev/null","-c","commit.gpgSign=false",
                             "commit","--allow-empty","-q","-m",title]
            try git.run()
            git.waitUntilExit()
            guard git.terminationStatus == 0 else { fail("Create isolated commit") }
        }

        let model = main.model
        var dash: Dashboard { main.dash }
        model.select(folder.path)
        model.showStatistics(false)
        await until("Open clean repository for commit refresh") {
            model.path == folder.path && model.history.count == 1 && model.activity != nil &&
            !model.isReading && !model.pageLoading && model.filteringSelf
        }
        main.activation(false)
        try commit("从终端提交")
        await until("Visible window reflects a new local commit while another app is active") {
            model.history.count == 2 && dash.timeline.visibleRows[0]?.record?.title == "从终端提交"
        }
        main.activation(true)
        await until("Finish activation refresh") { !model.isReading && !model.pageLoading && model.activity != nil }

        // A manual refresh must also work when no filesystem notification arrives.
        main.monitor.stop()
        try commit("补入漏掉的提交")
        let head = try Repository.open(folder).status().oid
        require(head != nil && model.snapshot?.state.oid != head, "Missed event leaves a stale snapshot")
        require(!dash.refresh.isHidden && dash.refresh.isEnabled &&
                dash.refresh.toolTip?.contains(main.shortcuts[.refresh]) == true &&
                dash.refresh.frame.maxX < dash.filter.frame.minX && dash.statsTab.frame.maxX < dash.refresh.frame.minX,
                "Single-project history has a refresh button with the configured shortcut")
        click(dash.refresh)
        await until("One click rereads HEAD, the visible timeline and the activity totals") {
            model.snapshot?.state.oid == head && model.history.count == 3 && model.filteringSelf &&
            dash.timeline.visibleRows[0]?.record?.oid == head && dash.refresh.isEnabled &&
            model.activity?.count(in:model.dates.interval(.day,at:Date())) == 3
        }

        model.setMine(false)
        model.showStatistics(true)
        model.chooseRange(from:Date(),through:Date())
        await until("Allow export of the current custom range before refreshing") {
            model.rangeRecords.count == 3 && dash.export.isEnabled && dash.refresh.isEnabled
        }
        let interval = model.statsInterval
        main.monitor.stop()
        try commit("统计中刷新")
        let updated = try Repository.open(folder).status().oid
        dash.refresh.performClick(nil)
        require(model.isReading,"Start a new snapshot from the statistics page")
        require(!dash.export.isEnabled,"Block stale exports during a manual refresh")
        require(!dash.refresh.isEnabled,"Block repeat clicks during a manual refresh")
        await until("Refresh updates the chart and the filtered export without resetting the range or author") {
            !model.filteringSelf && model.customRange == interval && model.activity?.count(in:interval) == 4 &&
            model.rangeRecords.count == 4 && model.rangeRecords.contains { $0.oid == updated } &&
            dash.export.isEnabled && dash.refresh.isEnabled
        }
        main.window.performClose(nil)
        await until("Suspend window before an external commit") { model.readsSuspended }
        try commit("窗口关闭后的新提交")
        let items = await recentEntries()
        require(items.first?.commit.subject == "窗口关闭后的新提交" && model.readsSuspended && !main.isVisible,
                "Menu reads fresh HEAD without waking the closed client")
        guard let delegate = NSApp.delegate as? AssistantDelegate,
              let index = delegate.statusMenu.items.firstIndex(where: { $0.representedObject is RecentMenu.Entry })
        else { fail("No recent commit while closed") }
        var copied = ""
        let originalCopy = model.clipboard.copyToClipboard
        model.clipboard.copyToClipboard = { copied = $0; return true }
        delegate.statusMenu.performActionForItem(at:index)
        delegate.recentMenu.end()
        await until("Copy from the menu without a main window") { copied.contains("窗口关闭后的新提交") }
        model.clipboard.copyToClipboard = originalCopy
        require(main.window == nil && main.root == nil && model.readsSuspended, "Menu copy keeps the client closed")
    }

    static func exercise(_ main:MainWindow) async throws {
        let spec = try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:root.appendingPathComponent("fixture.json")))
        let urls = spec.paths.map { URL(fileURLWithPath:$0,isDirectory:true).resolvingSymlinksInPath() }
        // Foundation can spell /private/var as /var. Compare both sides as Foundation paths.
        let expectedPaths = urls.map(\.path)
        require(urls.count == 5 && urls.allSatisfy { $0.path.hasPrefix(root.path+"/") &&
            FileManager.default.fileExists(atPath:$0.appendingPathComponent(".git/HEAD").path) }, "Isolated repositories")
        let model = main.model
        var dash: Dashboard { main.dash }
        let panelCheck = ProcessInfo.processInfo.environment["GA_PANEL_ONLY"]
        if panelCheck == "1" || panelCheck == "rows" {
            guard let delegate = NSApp.delegate as? AssistantDelegate,
                  let button = delegate.statusItem?.button else { fail("Missing status item") }
            let menu = delegate.recentPanel
            await delay(550)
            await until("Status item is on screen") { button.window?.screen != nil }
            button.performClick(nil)
            checkPanelPosition(menu, under:button)
            menu.close()
            main.importFolders(urls)
            await until("Load projects for menu layout") { model.snapshot != nil && !model.blocksActions }
            button.performClick(nil)
            await until("Load recent rows") { !menu.loading && menu.snapshot.entries.count == 10 }
            checkPanelPosition(menu, under:button)
            if panelCheck == "rows" {
                var copied = ""
                model.clipboard.copyToClipboard = { text in copied = text; return true }
                for mine in [true,false] {
                    if !mine { menu.view.author.performClick(nil) }
                    await until("Load ten rows for " + (mine ? "my commits" : "all authors")) {
                        !menu.loading && menu.snapshot.mineOnly == mine && menu.view.rows.count == 10
                    }
                    let image = capture(menu.panel,view:menu.view)
                    let name = mine ? "RecentMine" : "RecentAll"
                    try image.representation(using:.png,properties:[:])?.write(to:root.appendingPathComponent("Preview/\(name).png"))
                    let first = menu.snapshot.entries[0].commit
                    copied = ""
                    menu.view.rows[0].performClick(nil)
                    await until("Click the first row to copy its ID and message") {
                        copied.hasPrefix(first.oid + "\n" + first.subject)
                    }
                }
                menu.close()
                return
            }
            menu.view.projects.performClick(nil)
            require(menu.picker != nil,"Show project picker")
            checkPanelPosition(menu, under:button)
            menu.close()
            try await checkPanelShortcut(main,menu,button)
            return
        }
        var routed = [(URL, URL)]()
        main.apps.launch = { folder,app,done in routed.append((folder,app)); done(nil) }
        var copied = ""
        model.clipboard.copyToClipboard = { id in copied = id; return true }
        await delay(550)
        require(model.path == nil && !dash.start.isHidden && main.isVisible,"First launch")
        try await shot(main,"00-Welcome")
        let themeOnly = ProcessInfo.processInfo.environment["GA_THEME_ONLY"] == "1"
        if !themeOnly {
            try await checkStatusItem(main)
            try await checkSettings(main)
        }
        try await checkTheme(main)
        require(routed.isEmpty,"Settings never open a project or an external app")
        if ProcessInfo.processInfo.environment["GA_SETTINGS_ONLY"] == "1" { return }
        main.importFolders(urls + [urls[0].appendingPathComponent("src")])
        await until("Batch add, resolve root, deduplicate and load status") {
            model.rows.count == 5 && model.snapshot != nil && model.activity != nil && !model.pageLoading
        }
        require(model.library.paths == expectedPaths && model.path == expectedPaths[0], "Sidebar order and active project")
        require(model.rows[expectedPaths[0]]?.count == 3 && model.rows[expectedPaths[2]]?.count == 2 &&
                model.rows[expectedPaths[4]]?.count == 0, "Uncommitted counts")
        require(model.history.count == 80 && model.hasMore && model.filteringSelf,"First history page")
        if themeOnly {
            main.sidebar.allProjects.performClick(nil)
            await until("Load projects for the theme preview") { model.allProjects && dash.export.isEnabled }
            dash.picker.segments[1].performClick(nil)
            await until("Load week for the theme preview") { model.period == .week && dash.export.isEnabled }
            try await shot(main,"16b-Week")
            try await checkWeekTheme(main)
            return
        }
        guard let delegate = NSApp.delegate as? AssistantDelegate else { fail("Missing menu bar") }
        try await checkRecentPanel(main,delegate)
        checkTracking(delegate)
        let recent = await recentEntries()
        require(recent.map(\.commit) == Array(model.history.prefix(10)),
                "Menu shows the newest ten commits matching the selected author")
        guard let firstRecent = delegate.statusMenu.items.firstIndex(where:{ $0.representedObject is RecentMenu.Entry })
        else { fail("Missing menu row") }
        delegate.statusMenu.performActionForItem(at:firstRecent)
        delegate.recentMenu.end()
        await until("Click a recent commit to copy its complete ID and message") {
            copied == model.history[0].oid + "\nfeat: 新增第三方订单号查询\n\n第一行说明\n第二行说明"
        }
        copied = ""
        let totals = model.activity!.overview(on:Date(),dates:model.dates).map(\.total)
        require(totals == spec.overview,"Overview \(totals)")
        try await shot(main,"01-Dashboard")
        let menu = await branches(main,select:"feature/order")
        try await shot(main,"02-Branches")
        menu.search.replace("origin/dev")
        require(menu.selection?.name == "origin/develop", "Remote branch filtering")
        menu.search.replace("order")
        require(menu.selection?.name == "feature/order","Local branch filtering")
        menu.viewHistory.performClick(nil)
        await until("View a branch without switching") {
            model.previewBranch?.name == "feature/order" && model.history.first?.title == "添加订单号快捷筛选"
        }
        require(try Repository.open(urls[0]).status().branch == "develop","Preview left HEAD on develop")
        try await shot(main,"07-Preview")
        let previewEntries = await recentEntries()
        require(previewEntries.first?.commit == model.history.first,"Recent menu respects a preview without switching branches")
        delegate.recentMenu.end()
        let previewVersion = model.contentVersion
        click(dash.refresh)
        await until("Keep the preview branch when refreshing") {
            model.contentVersion > previewVersion && !model.isReading &&
            model.previewBranch?.name == "feature/order" && model.activity != nil &&
            model.history.first?.title == "添加订单号快捷筛选"
        }
        require(try Repository.open(urls[0]).status().branch == "develop","Refreshing a preview leaves HEAD untouched")
        dash.back.performClick(nil)
        await until("Return to checked-out branch") { model.preview == nil && model.activity != nil && !model.pageLoading }
        dash.changes.performClick(nil)
        await delay(360)
        let changes = main.popover?.contentViewController?.view as? Changes
        require(changes?.state.changes.count == 3,"Uncommitted files popover")
        try await shot(main,"08-Changes")
        main.closePopup()
        await delay()
        dash.terminal.performClick(nil)
        if main.apps.editor.current != nil { dash.editor.performClick(nil) }
        require(routed.first?.1.lastPathComponent == "Terminal.app" && routed.allSatisfy { $0.0.path == urls[0].path },
                "Terminal receives exact root URL, including shell punctuation")
        if let editor = main.apps.editor.current {
            require(routed.count == 2 && routed.last?.1 == editor.url, "Open in \(editor.name)")
        }
        let terminalMenu = dash.applicationMenu(.terminal)
        require(!dash.terminalArrow.isHidden && terminalMenu.items.first?.state == .on &&
                terminalMenu.items.first?.title == "终端" && terminalMenu.items.last?.title == "选择其他应用…",
                "Terminal menu defaults to macOS Terminal and offers a custom app")
        let editorBefore = main.apps.editor.current
        let iTermPath = "/Applications/iTerm.app"
        if FileManager.default.fileExists(atPath:iTermPath) {
            guard let item = terminalMenu.items.first(where:{ $0.title == "iTerm2" && $0.toolTip == iTermPath }) else {
                fail("Installed iTerm2 was not listed")
            }
            let count = routed.count
            terminalMenu.performActionForItem(at:terminalMenu.index(of:item))
            require(routed.count == count+1 && routed.last?.1.path == iTermPath && routed.last?.0.path == urls[0].path,
                    "Selecting iTerm2 opens the exact project root")
            require(dash.applicationMenu(.terminal).items.filter { $0.state == .on }.map(\.title) == ["iTerm2"] &&
                    dash.terminal.toolTip?.contains("iTerm2") == true && main.apps.editor.current == editorBefore,
                    "The checkmark and toolbar reflect iTerm2 independently of the editor")
            let restored = try Library.load(from:file)
            require(restored.terminal == iTermPath,"Save the selected terminal across launches")
            dash.terminal.performClick(nil)
            require(routed.count == count+2 && routed.last?.1.path == iTermPath,
                    "Toolbar opens the selected terminal after choosing a project")
            sendKey(main,"t",code:17,flags:.command)
            require(routed.count == count+3 && routed.suffix(2).allSatisfy { $0.1.path == iTermPath && $0.0.path == urls[0].path },
                    "Toolbar and Command-T both use the selected terminal")
            sendKey(main,",",code:43,flags:.command)
            guard let settings = main.dialog as? SettingsView,
                  let terminalKey = settings.subviews.compactMap({ $0 as? ActionButton }).first(where:{
                      $0.identifier?.rawValue == "修改在终端打开快捷键"
                  }) else { fail("Missing terminal shortcut for a loaded project") }
            terminalKey.performClick(nil)
            sendKey(main,"T",code:17,flags:[.command,.shift])
            require(terminalKey.title == "⇧⌘T" && dash.terminal.toolTip?.contains("⇧⌘T") == true &&
                    dash.terminal.toolTip?.contains("iTerm2") == true && routed.count == count+3,
                    "Remap the terminal key without launching it or changing the chosen app")
            settings.closeButton.performClick(nil)
            sendKey(main,"t",code:17,flags:.command)
            require(routed.count == count+3,"The old terminal shortcut is released")
            sendKey(main,"T",code:17,flags:[.command,.shift])
            require(routed.count == count+4 && routed.last?.1.path == iTermPath && routed.last?.0.path == urls[0].path,
                    "The customized shortcut sends the selected project to iTerm2 once")
            require(main.shortcuts.save([:]) == nil && main.shortcuts[.terminal] == "⌘T" &&
                    dash.terminal.toolTip?.hasSuffix("  ⌘T") == true,
                    "Return the terminal shortcut to its default")
            dash.applicationMenu(.terminal).performActionForItem(at:0)
            require(routed.last?.1.lastPathComponent == "Terminal.app","Switch back to macOS Terminal")
            dash.chooseApplication(URL(fileURLWithPath:iTermPath,isDirectory:true),for:.terminal)
            require(routed.last?.1.path == iTermPath && main.apps.terminal.current?.name == "iTerm2",
                    "The custom application picker uses the same terminal preference")
        }
        try await shot(main,"21-Terminal")
        dash.timeline.visibleRows[0]?.copy.performClick(nil)
        await until("Copy ID, original subject and multiline body through test pasteboard") {
            copied == model.history[0].oid + "\nfeat: 新增第三方订单号查询\n\n第一行说明\n第二行说明"
        }
        dash.timeline.visibleRows[0]?.copyRecord(onlyID: true)
        require(copied == model.history.first?.oid,"Option-click still copies the full ID alone")
        dash.timeline.more.performClick(nil)
        await until("Fetch next page") { !model.pageLoading && !model.hasMore }
        require(model.history.count == spec.total && Set(model.history.map(\.oid)).count == spec.total,"All own commits, no duplicates")
        model.setMine(false)
        await until("All authors") { !model.pageLoading && !model.filteringSelf && model.activity != nil }
        model.loadPage()
        await until("Colleague included once") { model.history.count == spec.total+1 }
        model.setMine(true)
        await until("Restore author filter") { model.filteringSelf && !model.pageLoading && model.activity != nil }
        dash.statsTab.performClick(nil)
        await until("Day records") { model.displayStats && model.rangeRecords.count == spec.overview[0] }
        for (i,name) in ["03-Day","04-Week","05-Month"].enumerated() {
            dash.picker.segments[i].performClick(nil)
            require(dash.charts.summary?.total == spec.overview[i] && model.period.rawValue == i, name + " chart")
            await until(name + " records ready") { !model.rangeLoading }
            let span = model.dates.interval(model.period, at:model.selectedDate)
            require(model.rangeRecords.count == spec.overview[i] &&
                    model.rangeRecords.allSatisfy { $0.date >= span.start && $0.date < span.end },
                    name + " lists every commit in the chart interval")
            require(dash.charts.counts.reduce(0,+) == spec.overview[i], name + " bar totals")
            if i != Period.week.rawValue {
                dash.charts.toggleStyle.performClick(nil)
                require(dash.charts.showingAlternate, "Original chart style available")
                try await shot(main,name + "-Alternate")
                dash.charts.toggleStyle.performClick(nil)
            }
            if i == Period.week.rawValue {
                dash.picker.previous.performClick(nil)
                await until("Previous week records ready") { !model.rangeLoading }
                require(model.rangeRecords.count == dash.charts.summary?.total && model.rangeRecords.count > 1,
                        "Previous week lists all days")
                try await shot(main,"04b-PreviousWeek")
                guard let week = dash.charts.summary, let index = week.counts.firstIndex(where: { $0 > 0 }) else { fail("Missing week bars") }
                dash.charts.days[index].performClick(nil)
                await until("Week bar opens the corresponding day") {
                    model.period == .day && model.statsInterval.start == week.days[index] &&
                    model.rangeRecords.count == week.counts[index] && !model.rangeLoading
                }
                dash.picker.segments[i].performClick(nil)
                dash.picker.today.performClick(nil)
            }
            try await shot(main,name)
        }
        let today = model.dates.calendar.component(.day,from:Date())
        if today > 1 {
            dash.charts.days[today-2].performClick(nil)
            await until("Month cell opens yesterday in day view") {
                model.period == .day && model.rangeRecords.count == 1 && !model.rangeLoading
            }
            dash.picker.today.performClick(nil)
            dash.picker.segments[Period.month.rawValue].performClick(nil)
        }
        dash.picker.previous.performClick(nil)
        await until("Previous month") { !model.rangeLoading && dash.picker.next.isEnabled }
        dash.picker.today.performClick(nil)
        await until("Current month") { model.rangeRecords.count == spec.overview[2] && !model.rangeLoading }
        dash.picker.dateButton.performClick(nil)
        await delay(360)
        guard let picker = main.popover?.contentViewController?.view as? CalendarPicker else { fail("Calendar picker") }
        try await shot(main,"09-Date")
        picker.confirm.performClick(nil)
        await delay()
        let savedFrame = main.window.frame
        main.window.setContentSize(main.window.minSize)
        try await shot(main,"10-Compact")
        require(dash.statsTab.frame.maxX < dash.refresh.frame.minX && dash.refresh.frame.maxX < dash.export.frame.minX &&
                dash.export.frame.maxX < dash.filter.frame.minX, "Refresh and export fit at minimum window width")
        require(dash.branch.frame.maxX < dash.terminal.frame.minX && dash.terminalArrow.frame.maxX < dash.editor.frame.minX,
                "Both application menus fit next to the branch at minimum window width")
        main.window.setFrame(savedFrame,display:true)
        try await checkRange(main,spec)
        try await checkProjects(main,spec)
        dash.historyTab.performClick(nil)
        require(dash.export.isHidden,"Export only appears in statistics")
        main.sidebar.search.replace("merchant")
        require(main.sidebar.items.count == 1, "Sidebar search")
        main.sidebar.items.first?.performClick(nil)
        await until("Select another project") { model.path == expectedPaths[1] && model.history.count == 1 }
        require(model.snapshot?.state.changes.isEmpty == true, "Clean project")
        dash.terminal.performClick(nil)
        require(routed.last?.0.path == urls[1].path && routed.last?.1 == main.apps.terminal.current?.url,
                "The chosen terminal follows the active project")
        main.sidebar.search.replace("")
        main.sidebar.items[4].performClick(nil)
        await until("Unborn HEAD with no user email") { model.snapshot != nil && model.activity != nil && !model.filteringSelf }
        require(model.history.isEmpty && model.snapshot?.state.oid == nil,"Empty repository")
        main.sidebar.items[0].performClick(nil)
        await until("Return to develop") { model.snapshot?.state.branch == "develop" && model.activity != nil }
        let original = model.snapshot?.state.changes
        let conflicting = await branches(main,select:"main")
        conflicting.checkout.performClick(nil)
        await until("Block overlapping edits") { main.alert != nil }
        require(main.alert?.informativeText.contains("src/orders.ts") == true && main.alert?.buttons.count == 1,
                "Show the conflicting path")
        try await shot(main,"11-Blocked")
        main.alert?.buttons.first?.performClick(nil)
        await until("Dismiss error") { main.alert == nil && !model.isReading && main.window.attachedSheet == nil }
        require(model.snapshot?.state.branch == "develop" && model.snapshot?.state.changes == original,"Kept branch and edits")
        let first = await branches(main,select:"feature/order")
        first.checkout.performClick(nil)
        await until("Ask before carrying edits") { main.alert?.buttons.count == 2 }
        guard let statusMenu = (NSApp.delegate as? AssistantDelegate)?.statusMenu else { fail("Status menu") }
        statusMenu.update()
        require(statusMenu.items[0].isEnabled && !statusMenu.items[1].isEnabled && !statusMenu.items[3].isEnabled,
                "Menu bar protects unfinished branch switches")
        try await shot(main,"12-Confirm")
        main.alert?.buttons.last?.performClick(nil)
        await until("Cancelled switch") { main.alert == nil && !model.isSwitching && !model.isReading }
        require(model.snapshot?.state.branch == "develop" && model.snapshot?.state.changes == original,"Cancel preserved edits")
        let second = await branches(main,select:"feature/order")
        second.checkout.performClick(nil)
        await until("Second switch confirmation") { main.alert?.buttons.count == 2 }
        main.alert?.buttons.first?.performClick(nil)
        await until("Switch and update history") {
            !model.isSwitching && model.snapshot?.state.branch == "feature/order" &&
            model.history.first?.title == "添加订单号快捷筛选" && model.activity != nil
        }
        require(model.snapshot?.state.changes == original && model.preview == nil,
                "Retained all staged, unstaged and untracked edits")
        try await shot(main,"06-Switched")
        main.activation(true)
        await delay(500)
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/touch")
        process.arguments = [urls[0].appendingPathComponent("new-file.txt").path]
        try process.run()
        await until("FSEvents detected new untracked file") { model.snapshot?.state.changes.count == 4 }
        let previousTerminal = main.apps.terminal.current
        if let editor = main.apps.editor.candidates.last {
            model.chooseApplication(editor.url,for:.editor)
            dash.editor.performClick(nil)
            require(routed.last?.1.path == editor.url.path && main.apps.terminal.current == previousTerminal,
                    "Changing the editor leaves the terminal alone")
        }
        let saved = try Library.load(from:file)
        require(saved == model.library,"Persist selection, projects, author, editor and terminal")
        model.showAllProjects()
        require(dash.terminal.isHidden && dash.terminalArrow.isHidden,"Hide the terminal picker outside a single project")
        model.setStatisticsProjects([expectedPaths[4]])
        model.remove(expectedPaths[4])
        await until("Removing the only checked project during aggregation restores all remaining projects") {
            model.projectSubset == nil && model.projectGroups.count == 4 && !model.isReading && dash.export.isEnabled
        }
        require(model.library.paths.count == 4 && FileManager.default.fileExists(atPath:expectedPaths[4]),"Remove from list only")
        model.setStatisticsProjects([expectedPaths[2]])
        await until("Statistics can also cover just one checked project") {
            model.projectGroups.map(\.path) == [expectedPaths[2]] && dash.export.isEnabled
        }
        model.select(expectedPaths[0])
        model.showAllProjects()
        await until("Returning to cross-project statistics defaults to all projects") {
            model.projectSubset == nil && model.projectGroups.count == 4 && dash.export.isEnabled
        }
        try await checkCommitRefresh(main,folder:urls[1])
    }
}
#endif

#if GA_VERIFY
extension Verification {
    static func checkPanelPosition(_ menu:RecentPanel, under button:NSStatusBarButton) {
        guard let host = button.window, let screen = host.screen else { fail("Missing menu-bar screen") }
        let edge = floor(min(host.frame.minY,screen.visibleFrame.maxY))
        let gap = edge - menu.panel.frame.maxY
        require(menu.panel.isVisible && gap == 6, "Menu panel gap is 6 pt (measured \(gap) pt)")
    }

    static func checkPanelShortcut(_ main:MainWindow, _ menu:RecentPanel, _ button:NSStatusBarButton) async throws {
        main.showSettings()
        guard let view = main.dialog as? SettingsView else { fail("Missing settings") }
        let buttons = view.subviews.compactMap { $0 as? ActionButton }
        guard let key = buttons.first(where:{ $0.identifier?.rawValue == "修改菜单栏面板快捷键" }),
              let reset = buttons.first(where:{ $0.identifier?.rawValue == "恢复默认" }) else {
            fail("Missing editable menu panel shortcut")
        }
        require(key.title == "⌃⌥G","Panel shortcut defaults to Control-Option-G")
        let defaultAvailable = main.shortcuts.panelWarning == nil
        require(view.keyViews.first(where:{ ($0.identifier?.rawValue ?? "").hasPrefix("修改") }) === key,
                "Tab visits the global key before the local shortcuts")
        let legacyFile = root.appendingPathComponent("legacy-shortcuts.json")
        let legacyFlags: NSEvent.ModifierFlags = [.control,.option]
        let legacyJSON = #"{"find":{"key":"g","modifierBits":\#(legacyFlags.rawValue)}}"#
        try Data(legacyJSON.utf8).write(to:legacyFile)
        let legacy = readShortcuts(legacyFile)
        legacy.registerPanel {}
        require(legacy[.find] == "⌃⌥G" && legacy.panelWarning?.contains("find") == true,
                "Keep a pre-existing local binding when it conflicts with the new global default")
        try await shot(main,"PanelShortcut")
        func warning(_ text:String) -> Bool {
            view.subviews.contains { ($0 as? NSTextField)?.stringValue.contains(text) == true &&
                ($0 as? NSTextField)?.textColor == Ink.pink }
        }
        key.performClick(nil)
        sendKey(main,"f",code:3,flags:.command)
        require(warning("搜索项目"),"Global key cannot replace a local menu command")
        sendKey(main,"K",code:40,flags:[.control,.option,.shift])
        let file = root.appendingPathComponent("shortcuts.json")
        func savedKey() -> String? {
            readShortcuts(file).overrides["panel"]?.label
        }
        require(key.title == "⌃⌥⇧K" && savedKey() == key.title,"New global key survives reload")
        var reserved: EventHotKeyRef?
        let modifiers = UInt32(controlKey | optionKey | shiftKey)
        let other = EventHotKeyID(signature:0x51415453,id:2)
        var probe: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_K),modifiers,other,GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive),&probe)
        if let probe { UnregisterEventHotKey(probe) }
        require(result == eventHotKeyExistsErr, "macOS reserves the newly recorded physical key")
        guard RegisterEventHotKey(UInt32(kVK_ANSI_J),modifiers,other,GetApplicationEventTarget(),
                                  OptionBits(kEventHotKeyExclusive),&reserved) == noErr, let reserved else {
            fail("Cannot reserve test shortcut")
        }
        defer { UnregisterEventHotKey(reserved) }
        key.performClick(nil)
        sendKey(main,"J",code:38,flags:[.control,.option,.shift])
        require(warning("占用") && savedKey() == "⌃⌥⇧K","Occupied global key leaves the saved shortcut intact")
        sendKey(main,"\u{1b}",code:53,flags:[])
        reset.performClick(nil)
        if defaultAvailable {
            require(key.title == "⌃⌥G" && savedKey() == nil,"Restore default panel shortcut")
            reset.performClick(nil)
            require(key.title == "⌃⌥⇧K" && savedKey() == key.title,"Undo restores custom panel key")
        } else {
            // A running installation can already own the default combination.
            require(warning("占用") && savedKey() == "⌃⌥⇧K","Keep the working key when reset is unavailable")
        }

        // Send only to this QA process, never synthesize keystrokes into other applications.
        func hotKey(_ kind:Int) {
            var event: EventRef?
            var id = EventHotKeyID(signature:0x47415354,id:1)
            guard CreateEvent(nil,OSType(kEventClassKeyboard),UInt32(kind),GetCurrentEventTime(),0,&event) == noErr,
                  let event else { fail("Cannot create hot key event") }
            defer { ReleaseEvent(event) }
            guard SetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),
                                    MemoryLayout<EventHotKeyID>.size,&id) == noErr,
                  SendEventToEventTarget(event,GetApplicationEventTarget()) == noErr else { fail("Unhandled panel key") }
        }
        key.performClick(nil)
        hotKey(kEventHotKeyPressed)
        hotKey(kEventHotKeyReleased)
        await delay()
        require(!menu.panel.isVisible && key.title == "⌃⌥⇧K","Recording the current global key keeps settings open")
        view.closeButton.performClick(nil)
        main.window.performClose(nil)
        await until("Hide main window") { !main.isVisible }
        hotKey(kEventHotKeyPressed)
        hotKey(kEventHotKeyPressed)
        await until("One global key press opens the panel despite auto-repeat") {
            menu.panel.isVisible && !menu.loading && menu.snapshot.entries.count == 10
        }
        checkPanelPosition(menu,under:button)
        require(!main.isVisible && main.model.readsSuspended,"Shortcut leaves the main window hidden")
        hotKey(kEventHotKeyReleased)
        hotKey(kEventHotKeyPressed)
        hotKey(kEventHotKeyReleased)
        await until("Pressing the global key again closes the panel") { !menu.panel.isVisible }
    }

    static func checkRecentPanel(_ main:MainWindow, _ delegate:AssistantDelegate) async throws {
        guard let button = delegate.statusItem?.button else { fail("Missing status item") }
        let menu = delegate.recentPanel, view = menu.view, model = main.model
        let prior = (model.path, model.history, model.projectSubset, model.filteringSelf)
        func picture(_ name:String) async throws {
            await delay()
            checkPanelPosition(menu, under:button)
            let image = capture(menu.panel,view:view)
            let quarter = image.pixelsWide / 4
            let flatTop = [quarter, 2*quarter, 3*quarter].allSatisfy {
                (image.colorAt(x:$0,y:3)?.alphaComponent ?? 0) > 0.95
            }
            require(flatTop, "Recent panel has a flat top edge without a pointer or blank strip")
            try image.representation(using:.png,properties:[:])?.write(to:root.appendingPathComponent("Preview/\(name).png"))
            print("VIEW", name, image.pixelsWide,image.pixelsHigh)
        }
        let oldDestination = menu.exportDestination
        let oldCopy = model.clipboard.copyToClipboard
        defer {
            menu.exportDestination = oldDestination
            model.clipboard.copyToClipboard = oldCopy
        }
        button.performClick(nil)
        await until("Left click merges at most ten commits across all projects") {
            menu.panel.isVisible && !menu.loading && menu.snapshot.entries.count == 10 && view.export.isEnabled
        }
        let entries = menu.snapshot.entries
        require(main.isVisible && entries.map(\.commit.date) == entries.map(\.commit.date).sorted(by:>) &&
                menu.snapshot.skipped.count == 1 && menu.snapshot.mineOnly, "Menu is independent and skips a missing email")
        try await picture("26-Recent")
        let file = root.appendingPathComponent("recent-ten.xlsx")
        menu.exportDestination = { name in
            require(name.contains("10条") && name.hasSuffix(".xlsx"),"Menu export uses the visible row count")
            return file
        }
        view.export.performClick(nil)
        await until("Save recent ten from the panel") { !menu.saving && FileManager.default.fileExists(atPath:file.path) }
        view.projects.performClick(nil)
        guard let picker = menu.picker else { fail("Missing menu project picker") }
        picker.all.performClick(nil)
        require(!picker.confirm.isEnabled, "Cannot apply an empty menu selection")
        picker.rows[0].performClick(nil)
        picker.rows[1].performClick(nil)
        picker.rows[2].performClick(nil)
        try await picture("27-RecentPicker")
        picker.search.replace("merchant")
        require(picker.rows.filter { !$0.isHidden }.count == 1,"Menu supports project search")
        picker.rows[0].performClick(nil)
        picker.confirm.performClick(nil)
        let selected = Array(model.library.paths[1...2])
        await until("Filter before limiting and retain checks outside the search") {
            menu.picker == nil && !menu.loading && menu.snapshot.entries.count == 2 &&
            Set(menu.snapshot.entries.map(\.path)) == Set(selected)
        }
        var copied = ""
        model.clipboard.copyToClipboard = { copied = $0; return true }
        view.rows[0].performClick(nil)
        await until("Copy an unabridged commit ID and message directly in the panel") {
            copied.hasPrefix(menu.snapshot.entries[0].commit.oid + "\nfeat: 新增列表页\n\n项目 ")
        }
        let two = root.appendingPathComponent("recent-two.xlsx")
        menu.exportDestination = { name in
            require(name.contains("2条"),"Fewer than ten commits use the actual count")
            return two
        }
        view.export.performClick(nil)
        await until("Save filtered recent rows only") { !menu.saving && FileManager.default.fileExists(atPath:two.path) }
        view.author.performClick(nil)
        await until("Switch the menu to all authors independently") { !menu.loading && !menu.snapshot.mineOnly }
        click(button)
        await until("Clicking the squirrel dismisses a populated panel") { !menu.panel.isVisible && !menu.loading }
        require(menu.snapshot.entries.isEmpty && menu.snapshot.skipped.isEmpty && view.rows.isEmpty,
                "Closing the menu releases commits and rows")
        click(button)
        await until("Reopen restores the independent project and author selection") {
            menu.panel.isVisible && !menu.loading && menu.snapshot.entries.count == 2 &&
            !menu.snapshot.mineOnly && model.library.recentPaths == selected
        }
        try await picture("28-RecentFiltered")
        view.projects.performClick(nil)
        guard let pending = menu.picker else { fail("Missing project choices after reopening the panel") }
        pending.all.performClick(nil)
        pending.dismiss.performClick(nil)
        require(menu.panel.isVisible && menu.picker == nil && model.library.recentPaths == selected,
                "Cancel preserves menu checks and leaves the panel open")
        view.refresh.performClick(nil)
        require(menu.loading && !view.export.isEnabled,"Menu cannot export stale results during refresh")
        await until("Manual menu refresh finishes") { !menu.loading }
        require(menu.panel.isVisible, "The menu stays open while the refresh completes")
        require(menu.snapshot.entries.count == 2 && Set(menu.snapshot.entries.map(\.path)) == Set(selected) &&
                view.export.isEnabled, "Manual menu refresh restores just the matching rows")
        require(model.path == prior.0 && model.history == prior.1 && model.projectSubset == prior.2 &&
                model.filteringSelf == prior.3 && main.pendingExports == 0, "Menu changes leave window state and exports alone")
        view.projects.performClick(nil)
        menu.picker?.all.performClick(nil)
        menu.picker?.confirm.performClick(nil)
        await until("Menu select all restores automatic project inclusion") { !menu.loading && model.library.recentPaths == nil }
        view.author.performClick(nil)
        menu.panel.cancelOperation(nil)
        require(!menu.panel.isVisible && !menu.loading,"Escape dismisses panel and cancels outstanding reads")
    }
}
#endif
