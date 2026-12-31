import AppKit
import UniformTypeIdentifiers
import GitCore

final class DialogOverlay: Surface {
    let content: DialogContent
    let dismiss: () -> Void

    init(content: DialogContent, dismiss: @escaping () -> Void) {
        self.content = content
        self.dismiss = dismiss
        super.init(frame:.zero)
        addSubview(content)
        setAccessibilityRole(.group)
        setAccessibilityLabel(content.accessibilityLabel() ?? "对话框")
    }
    required init?(coder:NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        content.setFrameOrigin(NSPoint(x:floor(bounds.midX-content.bounds.midX),
                                       y:floor(bounds.midY-content.bounds.midY)))
    }
    override func draw(_ dirtyRect: NSRect) {
        Draw.rect(bounds, NSColor(light:NSColor(0x142033,alpha:0.20),dark:NSColor(0x08080C,alpha:0.41)))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width:0,height:-13)
        shadow.shadowBlurRadius = 35
        shadow.shadowColor = NSColor(light:.black.withAlphaComponent(0.23),dark:.black.withAlphaComponent(0.61))
        shadow.set()
        let base = NSColor(light:0xF1F2F6,dark:0x303034)
        Draw.rect(content.frame, base, 23)
        NSGraphicsContext.restoreGraphicsState()
        Draw.gradient(content.frame,from:NSColor(light:0xFAFAFC,dark:0x414145),to:base,radius:23)
        Draw.rect(content.frame,.clear,23,stroke:NSColor(light:.black.withAlphaComponent(0.13),dark:.white.withAlphaComponent(0.24)))
    }
    override func mouseDown(with event: NSEvent) {
        if !content.frame.contains(convert(event.locationInWindow,from:nil)) { dismiss() }
    }
    override func cancelOperation(_ sender: Any?) { dismiss() }
}

private final class WorkspaceWindow: NSWindow {
    private var overlay: DialogOverlay? { (contentView as? WorkspaceView)?.overlay }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if let overlay, let view = responder as? NSView,
           !view.isDescendant(of:overlay), (view as? NSTextView)?.isFieldEditor != true {
            return false
        }
        return super.makeFirstResponder(responder)
    }
    override func cancelOperation(_ sender: Any?) {
        if let overlay { overlay.dismiss() } else { super.cancelOperation(sender) }
    }
}

final class WorkspaceView: Surface {
    private let material = NSVisualEffectView()
    var overlay: DialogOverlay?
    let sidebar: Sidebar
    let dashboard: Dashboard
    var add: ([URL]) -> Void = { _ in }
    init(model: Workspace, apps: ExternalApps) {
        sidebar = Sidebar(model)
        dashboard = Dashboard(model,apps:apps)
        super.init(frame:box(0,0,1056,758))
        material.material = .sidebar
        material.blendingMode = .behindWindow
        addSubview(material)
        addSubview(sidebar)
        addSubview(dashboard)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder:NSCoder) { fatalError() }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redrawColors()
    }
    func redrawColors() {
        func redraw(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(redraw)
        }
        redraw(self)
    }
    override func layout() {
        super.layout()
        let width = min(302,max(230,round(bounds.width * 0.254)))
        sidebar.frame = box(0,0,width,bounds.height)
        material.frame = sidebar.frame
        overlay?.frame = bounds
        dashboard.frame = box(width,0,bounds.width-width,bounds.height)
    }
    private func urls(_ sender:NSDraggingInfo) -> [URL] {
        guard overlay == nil, !sidebar.model.blocksActions, window?.attachedSheet == nil else { return [] }
        let opts: [NSPasteboard.ReadingOptionKey:Any] = [
            .urlReadingFileURLsOnly:true, .urlReadingContentsConformToTypes:[UTType.folder.identifier]
        ]
        return sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:opts) as? [URL] ?? []
    }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation {
        urls(sender).isEmpty ? [] : .copy
    }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool {
        let paths = urls(sender)
        if paths.isEmpty { return false }
        add(paths)
        return true
    }
}

@MainActor
final class MainWindow: NSObject, NSWindowDelegate, NSPopoverDelegate {
    // Only show() constructs views. Background callbacks must never recreate a closed window.
    private(set) var window: NSWindow!
    private(set) var root: WorkspaceView!
    private var bookmark: (frame: NSRect, sidebar: Sidebar.Bookmark, dashboard: Dashboard.Bookmark)?
    var isVisible: Bool { window?.isVisible == true }
    var isPresented: Bool { isVisible && window?.isMiniaturized == false }
    let model: Workspace
    let apps: ExternalApps
    let shortcuts: Shortcuts
    private let loginItem: LoginItem
    let monitor = ProjectMonitor()
    var sidebar: Sidebar { root.sidebar }
    var dash: Dashboard { root.dashboard }
    private(set) var popover: NSPopover?
    var dialog: DialogContent? { root?.overlay?.content }
    private var settingsView: SettingsView? { dialog as? SettingsView }
    private(set) var alert: NSAlert?
    private var messages: [(String,String)] = []
    private var started = false
    private var inForeground = true
    private var popupProject: String?
    #if GA_VERIFY
    var exportDestination: (String) -> URL? = { _ in nil }
    #endif

    init(file:URL, shortcuts:Shortcuts, loginItem:LoginItem = LoginItem()) {
        let model = Workspace(file:file)
        let apps = ExternalApps()
        self.model = model
        self.apps = apps
        self.shortcuts = shortcuts
        self.loginItem = loginItem
        super.init()
        model.onUpdate = { [weak self] in self?.render() }
        model.onPageUpdate = { [weak self] in self?.root?.dashboard.timeline.update() }
        model.onError = { [weak self] title,message in self?.report(title,message) }
        apps.report = model.onError
        shortcuts.onChange = { [weak self] in self?.updateShortcutHints() }
        model.confirm = { [weak self] plan in await self?.confirm(plan) ?? false }
        monitor.refresh = { [weak self] in self?.model.refresh(all:false) }
    }

    private func buildWindow() {
        root = WorkspaceView(model:model,apps:apps)
        let style: NSWindow.StyleMask = [.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView]
        let rect = bookmark.map { NSWindow.contentRect(forFrameRect:$0.frame, styleMask:style) } ?? root.bounds
        window = WorkspaceWindow(contentRect:rect,styleMask:style,backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width:916,height:624)
        window.title = "Git Assistant"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = root
        window.collectionBehavior = [.fullScreenPrimary]
        if bookmark == nil { window.center() }
        #if !GA_VERIFY
        window.setFrameAutosaveName("GitAssistantMain")
        #endif
        window.delegate = self
        sidebar.onAdd = { [weak self] in self?.addProjects() }
        sidebar.settings.handler = { [weak self] in self?.showSettings() }
        dash.add = sidebar.onAdd
        root.add = { [weak self] paths in self?.importFolders(paths) }
        dash.chooseApp = { [weak self] in self?.chooseApp($0) }
        dash.branch.handler = { [weak self] in self?.branches() }
        dash.changes.handler = { [weak self] in self?.showChanges() }
        dash.picker.pickDate = { [weak self] in self?.showCalendar() }
        dash.picker.pickRange = { [weak self] in self?.showRange() }
        dash.projectFilter.handler = { [weak self] in self?.showProjectFilter() }
        dash.export.handler = { [weak self] in self?.exportRecords() }
        if let bookmark {
            window.setFrame(window.constrainFrameRect(bookmark.frame, to:window.screen), display:false)
            sidebar.restore(bookmark.sidebar)
            dash.restore(bookmark.dashboard)
            self.bookmark = nil
        }
        updateShortcutHints()
    }

    func show() {
        let rebuilding = window == nil
        let editorSelection = bookmark?.sidebar.editorSelection
        if !started {
            buildWindow()
            started = true
            model.start()
            NSApp.appearance = model.appearance.appKitAppearance
        } else if rebuilding {
            // showWindow activates the app immediately after show(). This read
            // already covers that activation even if Git finishes first.
            inForeground = true
            model.resumeReads()
            buildWindow()
            render()
        } else {
            model.resumeReads()
        }
        window.makeKeyAndOrderFront(nil)
        if let editorSelection, NSMaxRange(editorSelection) <= sidebar.search.input.stringValue.utf16.count {
            sidebar.search.focus()
            sidebar.search.input.currentEditor()?.selectedRange = editorSelection
        } else if rebuilding {
            window.makeFirstResponder(nil)
        }
        monitorIfVisible()
        presentNext()
    }

    func activation(_ active:Bool) {
        if active { settingsView?.refresh() }
        else { settingsView?.stopRecording() }
        let shouldRefresh = active && !inForeground
        inForeground = active
        monitorIfVisible()
        if shouldRefresh && started && isPresented {
            if model.readsSuspended { model.resumeReads(); return }
            model.refreshForeground()
        }
    }

    func suspendReads() {
        settingsView?.stopRecording()
        monitor.stop()
        model.suspendReads()
        root?.dashboard.timeline.suspend()
    }
    func windowWillMiniaturize(_ notification:Notification) { suspendReads() }
    func windowDidResignKey(_ notification:Notification) { settingsView?.stopRecording() }
    func windowDidDeminiaturize(_ notification:Notification) {
        model.resumeReads()
        monitorIfVisible()
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if dialog != nil { closePopup(); return false }
        guard !model.blocksActions else { NSSound.beep(); return false }
        return true
    }
    func windowWillClose(_ notification:Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        closePopup()
        suspendReads()
        bookmark = (window.frame, sidebar.bookmark, dash.bookmark)
        model.releaseClosedWindowData()
        window.delegate = nil
        #if !GA_VERIFY
        window.setFrameAutosaveName("")
        #endif
        window.makeFirstResponder(nil)
        window.contentView = nil
        root = nil
        self.window = nil
    }
    private func monitorIfVisible() {
        // A commit often happens in a terminal beside an inactive, visible window.
        let enabled = isPresented && !model.isSwitching && !model.readsSuspended
        monitor.update(enabled ? model.snapshot : nil)
    }
    private func updateShortcutHints() {
        guard root != nil else { return }
        sidebar.plus.toolTip = "添加项目  \(shortcuts[.add])"
        sidebar.add.toolTip = sidebar.plus.toolTip
        sidebar.settings.toolTip = "设置  \(shortcuts[.settings])"
        sidebar.search.toolTip = "搜索项目  \(shortcuts[.find])"
        sidebar.search.input.toolTip = sidebar.search.toolTip
        dash.updateShortcutHints(shortcuts)
    }
    private func render() {
        guard root != nil else { return }
        if popover != nil || dialog != nil, settingsView == nil,
           popupProject != model.path || (model.snapshot == nil && !model.allProjects) || model.blocksActions {
            closePopup()
        }
        sidebar.update()
        dash.update()
        settingsView?.updateApplications()
        dash.updateShortcutHints(shortcuts)
        monitorIfVisible()
        if !model.isSwitching { presentNext() }
    }
    func importFolders(_ urls:[URL]) {
        guard root != nil, !model.blocksActions else { return }
        closePopup()
        sidebar.search.replace("")
        model.add(urls)
    }
    func addProjects() {
        guard let window, window.attachedSheet == nil, !model.blocksActions else { return }
        closePopup()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "添加项目"
        panel.message = "选择一个或多个本地 Git 项目文件夹"
        panel.beginSheetModal(for:window) { [weak self, weak window] result in
            guard let self, let window, window === self.window else { return }
            if result == .OK { importFolders(panel.urls) }
            presentNext()
        }
    }
    private func chooseApp(_ kind:AppKind, fromSettings:Bool = false) {
        guard let window, window.attachedSheet == nil, !model.blocksActions else { return }
        if !fromSettings { closePopup() }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath:"/Applications",isDirectory:true)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = fromSettings ? "选择" : "选择并打开"
        panel.message = kind == .terminal ? "请选择支持打开项目文件夹的终端应用" : "选择用于打开项目文件夹的编辑器"
        panel.beginSheetModal(for:window) { [weak self, weak window] result in
            guard let self, let window, window === self.window else { return }
            if result == .OK, let url = panel.url {
                if fromSettings { model.chooseApplication(url,for:kind) }
                else { dash.chooseApplication(url,for:kind) }
            }
            presentNext()
        }
    }

    private func presentDialog(_ content: DialogContent) {
        closePopup()
        window.makeFirstResponder(nil)
        let overlay = DialogOverlay(content:content) { [weak self] in self?.closePopup() }
        popupProject = model.path
        overlay.frame = root.bounds
        root.overlay = overlay
        root.addSubview(overlay)
        root.layoutSubtreeIfNeeded()
        content.focusControls()
    }
    func closePopup() {
        guard let root, let window else { return }
        if let overlay = root.overlay {
            root.overlay = nil
            window.makeFirstResponder(nil)
            overlay.removeFromSuperview()
            window.recalculateKeyViewLoop()
        }
        let active = popover
        popover = nil
        popupProject = nil
        dash.branchOpen = false
        active?.close()
    }
    func popoverDidClose(_ notification:Notification) {
        if let old = notification.object as? NSPopover, old === popover {
            popover = nil
            popupProject = nil
            dash.branchOpen = false
        }
    }
    private func present(_ view: NSView, at anchor: NSView, edge:NSRectEdge = .maxY) {
        closePopup()
        let popup = NSPopover()
        let controller = NSViewController()
        controller.view = view
        popup.contentViewController = controller
        popup.contentSize = view.frame.size
        popup.behavior = .transient
        popup.delegate = self
        popover = popup
        popupProject = model.path
        dash.branchOpen = anchor === dash.branch
        popup.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:edge)
    }
    func showSettings() {
        guard let window, !model.blocksActions, window.attachedSheet == nil else { return }
        let view = SettingsView(loginItem:loginItem,bindings:shortcuts,apps:apps,appearance:model.appearance) {
            [weak self] in self?.report($0,$1)
        }
        view.chooseAppearance = { [weak self] mode in
            guard let self else { return }
            model.chooseAppearance(mode)
            NSApp.appearance = mode.appKitAppearance
        }
        view.chooseTheme = { [weak self] theme in
            guard let self else { return }
            model.chooseTheme(theme)
            root?.redrawColors()
        }
        view.chooseApplication = { [weak self] kind,url in
            if let url { self?.model.chooseApplication(url,for:kind) }
            else { self?.chooseApp(kind,fromSettings:true) }
        }
        view.closeButton.handler = { [weak self] in self?.closePopup() }
        presentDialog(view)
    }
    func branches() {
        guard let window, !model.blocksActions, window.attachedSheet == nil, let snapshot = model.snapshot else { return }
        if dash.branchOpen { closePopup(); return }
        let view = Branches(snapshot:snapshot,preview:model.preview)
        view.close = { [weak self] in self?.closePopup() }
        view.preview = { [weak self] target in
            self?.closePopup()
            self?.model.viewBranch(target)
        }
        view.switchTo = { [weak self] target in
            self?.closePopup()
            self?.model.switchBranch(target)
        }
        present(view,at:dash.branch)
        view.search.focus()
    }
    private func showChanges() {
        guard let state = model.snapshot?.state, !state.changes.isEmpty else { return }
        present(Changes(state),at:dash.changes)
    }
    private func showCalendar() {
        let view = CalendarPicker(date:model.selectedDate,calendar:model.dates.calendar)
        view.select = { [weak self] date in
            self?.closePopup()
            self?.model.jump(to:date)
        }
        present(view,at:dash.picker.dateButton)
    }

    private func showRange() {
        guard !model.blocksActions, model.displayStats else { return }
        let view = RangePicker(interval:model.statsInterval,calendar:model.dates.calendar)
        view.select = { [weak self] first,last in
            self?.closePopup()
            self?.model.chooseRange(from:first,through:last)
        }
        view.cancel = { [weak self] in self?.closePopup() }
        presentDialog(view)
    }

    private func showProjectFilter() {
        guard model.allProjects, !model.blocksActions, window.attachedSheet == nil else { return }
        let view = ProjectPicker(projects:model.statisticsProjects,subset:model.projectSubset)
        view.select = { [weak self] paths in
            self?.closePopup()
            self?.model.setStatisticsProjects(paths)
        }
        view.cancel = { [weak self] in self?.closePopup() }
        presentDialog(view)
    }

    private func exportRecords() {
        guard model.canExport, window.attachedSheet == nil else { return }
        let report: CommitExport
        if model.allProjects {
            report = CommitExport(projects:model.projectGroups,mineOnly:model.filteringSelf,
                                  interval:model.statsInterval,dates:model.dates,isSubset:model.projectSubset != nil)
        } else if let snapshot = model.snapshot {
            report = CommitExport(project:snapshot.repository.root.lastPathComponent,
                                  branch:model.previewBranch?.name ?? snapshot.state.title,
                                  email:model.filteringSelf ? snapshot.email : nil,
                                  interval:model.statsInterval,dates:model.dates,records:model.rangeRecords)
        } else { return }
        let view = ExportPreview(report:report, cancel:{ [weak self] in self?.closePopup() }) { [weak self] file, filename in
            self?.closePopup()
            self?.save(file,filename:filename)
        }
        presentDialog(view)
    }

    private func save(_ file:ReportFile, filename:String) {
        #if GA_VERIFY
        if let url = exportDestination(filename) { write(file,to:url) }
        #else
        let panel = NSSavePanel()
        panel.title = "导出提交记录"
        panel.prompt = "导出"
        panel.nameFieldStringValue = filename
        switch file {
        case .excel: panel.allowedContentTypes = [UTType(filenameExtension:"xlsx") ?? .data]
        case .text: panel.allowedContentTypes = [.plainText]
        }
        panel.canCreateDirectories = true
        panel.beginSheetModal(for:window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.write(file,to:url)
        }
        #endif
    }

    private(set) var pendingExports = 0

    private func write(_ file:ReportFile, to url:URL) {
        pendingExports += 1
        Task {
            defer { pendingExports -= 1 }
            do {
                try await Worker.run { try file.write(to:url) }
            } catch { self.report("无法导出提交记录",error.localizedDescription) }
        }
    }

    private func details(_ message: String) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = box(0,0,408,134)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isSelectable = true
            text.textContainerInset = NSSize(width:6,height:8)
            text.textContainer?.widthTracksTextView = true
            text.font = Fonts.mono(12)
            text.string = message
            text.scrollRangeToVisible(NSRange(location:0,length:0))
        }
        return scroll
    }
    func report(_ title:String, _ message:String) {
        messages.append((title,message))
        presentNext()
    }
    private func presentNext() {
        guard let window, !messages.isEmpty, alert == nil, window.attachedSheet == nil,
              !model.isSwitching, window.isVisible else { return }
        closePopup()
        let (title,message) = messages.removeFirst()
        let notice = NSAlert()
        notice.alertStyle = .warning
        notice.messageText = title
        if message.count > 210 || message.filter({ $0 == "\n" }).count > 4 {
            let parts = message.split(separator:"\n",maxSplits:1)
            if parts.count == 2 && parts[0].count < 120 {
                notice.informativeText = String(parts[0])
                notice.accessoryView = details(String(parts[1]))
            } else { notice.accessoryView = details(message) }
        } else { notice.informativeText = message }
        notice.addButton(withTitle:"知道了")
        alert = notice
        notice.beginSheetModal(for:window) { [weak self] _ in
            self?.alert = nil
            self?.presentNext()
        }
    }

    private func confirm(_ plan:SwitchPlan) async -> Bool {
        guard let window, window.attachedSheet == nil, window.isVisible else { return false }
        let prompt = NSAlert()
        prompt.messageText = "切换到「\(plan.target.localName)」？"
        prompt.alertStyle = .warning
        var text = [String]()
        if plan.target.remote {
            text.append("将在本地创建同名分支，跟踪 \(plan.target.name)。")
        }
        if plan.state.branch == nil {
            text.append("即将离开分离的 HEAD，未保存到分支的提交可能难以找回。")
        }
        let changes = plan.state.changes
        if !changes.isEmpty {
            text.append("当前有 \(changes.count) 个文件未提交。检查未发现路径冲突，这些改动将保留在工作区。")
            var paths = changes.prefix(300).map { "\($0.label)   \($0.path.oneLine)" }
            if changes.count > paths.count { paths.append("另有 \(changes.count - paths.count) 个文件。") }
            prompt.accessoryView = details(paths.joined(separator:"\n"))
        }
        prompt.informativeText = text.joined(separator:"\n")
        let proceed = prompt.addButton(withTitle: changes.isEmpty ? "切换分支" : "保留改动并切换")
        proceed.keyEquivalent = ""
        let cancel = prompt.addButton(withTitle:"取消")
        cancel.keyEquivalent = "\u{1b}"
        alert = prompt
        let result = await prompt.beginSheetModal(for:window)
        alert = nil
        return result == .alertFirstButtonReturn
    }
}
