import AppKit
import GitCore
import UniformTypeIdentifiers

final class RecentWindow: NSPanel {
    var escape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { escape() }
}

/// Deliberately separate from the main window's selection, refresh loop and range export.
@MainActor
final class RecentPanel {
    let view = RecentPanelView()
    let panel = RecentWindow(contentRect:.zero,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
    private(set) var snapshot = RecentSnapshot(groups:[],mineOnly:true)
    private(set) var picker: ProjectPicker?
    private(set) var saving = false {
        didSet {
            let actions = [view.projects,view.author,view.refresh,view.export,view.open,view.settings]
            (actions + view.rows).forEach { $0.isEnabled = !saving }
        }
    }
    #if GA_VERIFY
    var exportDestination: ((String) -> URL?)?
    #endif
    var loading: Bool { readTask != nil }
    private let model: Workspace
    private var mine: Bool { model.library.recentMineOnly ?? true }
    private var readTask: Task<Void,Never>?
    private var copyTask: Task<Void,Never>?
    private var monitors = [Any]()
    private let shade = ActionButton("取消筛选")
    private weak var anchor: NSStatusBarButton?

    init(model:Workspace, show:@escaping (Bool) -> Void) {
        self.model = model
        panel.contentView = view
        panel.title = "最近提交"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
        panel.escape = { [weak self] in
            guard let self else { return }
            if self.picker != nil { self.dismissPicker() } else { self.close() }
        }
        view.open.handler = { show(false) }
        view.settings.handler = { show(true) }
        view.projects.handler = { [weak self] in self?.showPicker() }
        view.author.handler = { [weak self] in
            guard let self else { return }
            self.model.chooseRecentAuthor(!self.mine)
            self.reload()
        }
        view.copy = { [weak self] in self?.copy($0) }
        view.refresh.handler = { [weak self] in self?.reload() }
        view.export.handler = { [weak self] in self?.save() }
        shade.showHover = false
        shade.renderer = { r,_ in
            Draw.rect(r.insetBy(dx:1,dy:1),NSColor.black.withAlphaComponent(0.22),17)
        }
        shade.handler = { [weak self] in self?.dismissPicker() }
    }

    func toggle(at button:NSStatusBarButton) {
        if panel.isVisible { close(); return }
        anchor = button
        panel.appearance = NSApp.appearance
        position(rows:10)
        // Give a transient menu panel a real resign-key event without activating the client.
        returnFocusToMenuBarOwner()
        panel.makeKeyAndOrderFront(nil)
        monitorClicks()
        reload()
    }

    private func returnFocusToMenuBarOwner() {
        // An accessory app can take foreground activation while the user's regular
        // app still owns the menu bar. A nonactivating panel alone won't end that session.
        let workspace = NSWorkspace.shared
        guard let front = workspace.frontmostApplication, front.activationPolicy == .accessory,
              let owner = workspace.menuBarOwningApplication, owner.activationPolicy == .regular,
              owner != .current, !owner.isHidden else { return }
        if #available(macOS 14.0, *) {
            owner.activate(from:front,options:[])
        } else {
            owner.activate(options:[.activateIgnoringOtherApps])
        }
    }

    private var anchorFrame: NSRect? {
        guard let button = anchor, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds,to:nil))
    }

    private func position(rows:Int) {
        guard let host = anchor?.window, let screen = host.screen ?? NSScreen.main else { return }
        let icon = host.frame
        let screenRect = screen.visibleFrame
        let width = RecentPanelView.width
        let top = floor(min(icon.minY,screenRect.maxY) - 6)
        let height = min(RecentPanelView.chrome+CGFloat(max(3,rows))*RecentPanelView.rowHeight,top-screenRect.minY-8)
        let x = min(max(icon.midX-width/2,screenRect.minX+8),screenRect.maxX-width-8)
        panel.setFrame(box(x,top-height,width,height).integral,display:true)
    }

    private func monitorClicks() {
        removeMonitors()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching:clicks,handler:{ [weak self] event in
            self?.dismissIfOutside(at:event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching:clicks,handler:{ [weak self] event in
            if let self, event.window !== self.panel && event.window !== self.anchor?.window {
                let point = event.window?.convertPoint(toScreen:event.locationInWindow) ?? event.locationInWindow
                self.dismissIfOutside(at:point)
            }
            return event
        }) { monitors.append(local) }
    }

    private func dismissIfOutside(at point:NSPoint) {
        // The menu bar can forward a press without the button's window.
        // Leave this click to the button's mouse-up action so it toggles only once.
        guard anchorFrame?.contains(point) != true else { return }
        #if GA_VERIFY
        print("Menu panel dismissed by an outside mouse press")
        #endif
        close()
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    func close() {
        guard !saving, panel.isVisible || anchor != nil else { return }
        removeMonitors()
        readTask?.cancel()
        readTask = nil
        copyTask?.cancel()
        copyTask = nil
        panel.orderOut(nil)
        dismissPicker()
        anchor = nil
        // The panel lives for the application's lifetime. Its rows capture commits.
        snapshot = RecentSnapshot(groups:[],mineOnly:mine)
        view.display(snapshot,loading:false)
        view.message("")
    }

    private func reload() {
        guard !saving, picker == nil else { return }
        readTask?.cancel()
        readTask = nil
        copyTask?.cancel()
        copyTask = nil
        let all = model.statisticsProjects
        let selected = model.library.recentPaths.map { Set($0) }
        let projects = all.filter { selected?.contains($0.path) ?? true }
        let onlyMine = mine
        snapshot = RecentSnapshot(groups:[],mineOnly:onlyMine)
        view.filters(total:all.count,selected:selected?.count,mine:onlyMine)
        view.message("")
        if model.blocksActions || projects.isEmpty {
            let hint = model.blocksActions ? "仓库正在更新，稍后请刷新" :
                (all.isEmpty ? "打开 Git Assistant 添加项目" : "请重新选择菜单栏项目")
            view.display(snapshot,loading:false,hint:hint)
            position(rows:3)
            return
        }
        view.display(snapshot,loading:true)
        readTask = Task { [weak self] in
            let groups = try? await RecentMenu.read(projects,scope:.localBranches,mine:onlyMine)
            guard let self, !Task.isCancelled else { return }
            self.readTask = nil
            self.snapshot = RecentSnapshot(groups:groups ?? [],mineOnly:onlyMine)
            let issues = groups?.compactMap { group in group.issue.map { "\(group.name) · \($0)" } } ?? []
            let unavailable = groups == nil || issues.count == projects.count
            let hint = unavailable ? "无法读取提交，请检查项目和作者筛选" : "暂无符合条件的提交"
            if self.picker == nil { self.position(rows:self.snapshot.entries.count) }
            self.view.display(self.snapshot,loading:false,hint:hint)
            self.view.message(issues.isEmpty ? "" : "已跳过 \(issues.count) 个项目",detail:issues.joined(separator:"\n"))
        }
    }

    private func showPicker() {
        guard !saving, picker == nil else { return }
        let projects = model.statisticsProjects
        guard !projects.isEmpty else { return }
        let ideal = CGFloat(min(6,projects.count))*41+172
        let pickerTop = RecentPanelView.headerHeight - 8
        let margins = pickerTop + 12
        let rows = Int(ceil((ideal+margins-RecentPanelView.chrome)/RecentPanelView.rowHeight))
        position(rows:max(rows,snapshot.entries.count))
        let height = min(ideal,view.bounds.height-margins)
        let choice = ProjectPicker(projects:projects,subset:model.library.recentPaths.map { Set($0) },compactHeight:height)
        choice.cancel = { [weak self] in self?.dismissPicker() }
        choice.select = { [weak self] selected in
            guard let self, !selected.isEmpty else { return }
            self.model.chooseRecentProjects(selected)
            self.dismissPicker()
            self.reload()
        }
        shade.frame = view.bounds
        view.addSubview(shade)
        choice.setFrameOrigin(NSPoint(x:15,y:pickerTop))
        choice.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 18
        shadow.shadowOffset = NSSize(width:0,height:-5)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        choice.shadow = shadow
        view.addSubview(choice)
        picker = choice
        choice.focusControls()
        choice.search.input.selectText(nil)
    }

    private func dismissPicker() {
        guard let picker else { return }
        panel.makeFirstResponder(nil)
        picker.removeFromSuperview()
        shade.removeFromSuperview()
        self.picker = nil
        panel.recalculateKeyViewLoop()
        if panel.isVisible { position(rows:snapshot.entries.count) }
    }

    private func copy(_ entry:RecentSnapshot.Entry) {
        guard !saving, picker == nil else { return }
        copyTask?.cancel()
        let idOnly = NSEvent.modifierFlags.contains(.option)
        copyTask = Task { [weak self] in
            do {
                let text = try await Worker.run {
                    if idOnly { return entry.commit.oid }
                    return try Repository.reopen(entry.path).clipboardText(oid:entry.commit.oid)
                }
                guard let self, !Task.isCancelled else { return }
                let ok = self.model.clipboard.copyToClipboard(text)
                self.view.message(ok ? (idOnly ? "已复制提交号" : "已复制提交号和说明") : "复制失败",error:!ok)
            } catch {
                if !Task.isCancelled { self?.view.message("读取提交失败",detail:error.localizedDescription,error:true) }
            }
        }
    }

    private func save() {
        guard !loading, !saving, picker == nil, !snapshot.entries.isEmpty else { return }
        let report = snapshot
        let day = Date().formatted(Date.ISO8601FormatStyle(timeZone:.current).year().month().day())
        let filename = "最近提交_\(report.entries.count)条_\(day).xlsx"
        copyTask?.cancel()
        saving = true
        #if GA_VERIFY
        if let exportDestination {
            finishSave(report,to:exportDestination(filename))
            return
        }
        #endif
        let savePanel = NSSavePanel()
        savePanel.title = "导出最近提交"
        savePanel.prompt = "导出"
        savePanel.nameFieldStringValue = filename
        savePanel.allowedContentTypes = [UTType(filenameExtension:"xlsx") ?? .data]
        savePanel.canCreateDirectories = true
        savePanel.beginSheetModal(for:panel) { [weak self] result in
            self?.finishSave(report,to:result == .OK ? savePanel.url : nil)
        }
    }

    private func finishSave(_ report:RecentSnapshot,to url:URL?) {
        guard let url else { saving = false; return }
        view.message("正在导出…")
        Task {
            defer { saving = false }
            do {
                try await Worker.run { try report.writeWorkbook(to:url) }
                view.message("已导出 \(report.entries.count) 条",detail:url.path)
            } catch {
                view.message("导出失败，请重试",detail:error.localizedDescription,error:true)
            }
        }
    }
}
