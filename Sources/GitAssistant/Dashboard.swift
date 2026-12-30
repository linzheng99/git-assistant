import AppKit
import GitCore

final class Dashboard: Surface {
    // Only the title area needs a bitmap. The canvas behind the scroll view
    // is a solid layer color, even on a high-resolution external display.
    private final class Header: Surface {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            (superview as? Dashboard)?.paintHeader()
        }
    }
    private let header = Header()
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = Ink.canvas.cgColor }

    fileprivate enum Destination: Equatable { case all, project(String) }
    struct Bookmark {
        fileprivate let current: Destination?
        fileprivate let past: [Destination]
        fileprivate let future: [Destination]
        fileprivate let charts: Charts.Bookmark
        fileprivate let timeline: Timeline.Bookmark?
    }

    let model: Workspace
    let apps: ExternalApps
    let goBack = ActionButton("后退")
    let goForward = ActionButton("前进")
    let refresh = ActionButton("刷新")
    private var current: Destination?
    private var past = [Destination]()
    private var future = [Destination]()
    private var knownPaths = [String]()
    let branch = ActionButton("选择分支")
    let changes = ActionButton("查看未提交的文件")
    let terminal = ActionButton("终端")
    let terminalArrow = ActionButton("选择终端")
    let editor = ActionButton("打开编辑器")
    let editorArrow = ActionButton("选择编辑器")
    let historyTab = ActionButton("提交记录")
    let statsTab = ActionButton("提交统计")
    let filter = ActionButton("筛选作者")
    let projectFilter = ActionButton("筛选项目")
    let export = ActionButton("导出")
    let skipped = ActionButton("查看跳过的项目")
    let back = ActionButton("返回当前分支")
    let overview: Overview
    let picker: PeriodPicker
    let charts: Charts
    let timeline: Timeline
    let marker = Marker()
    let start = ActionButton("添加项目")
    let remove = ActionButton("从列表移除")
    var branchOpen = false { didSet { branch.needsDisplay = true } }
    var add: () -> Void = {}
    var chooseApp: (AppKind) -> Void = { _ in }
    private var lastTab: Bool?
    private var projectWidth: CGFloat = 0
    private var branchName = ""
    private var statusText = ""
    private var normal: Bool { model.snapshot != nil || model.allProjects }
    private var projectTitle: String { model.path?.folderName ?? "" }
    private var contentTop: CGFloat { model.allProjects ? 164 : (model.preview == nil ? 145 : 185) }
    private var coverage: String {
        if model.rangeLoading { return "正在统计 \(model.statisticsProjectCount) 个项目…" }
        let count = model.projectGroups.count - model.skippedProjects.count
        return "已统计 \(count) 个项目  ·  全部本地分支"
    }
    private var pad: CGFloat { min(30,max(17,round((bounds.width - 640)*0.21))) }
    private func toolWidth(_ kind: AppKind) -> CGFloat {
        let label = apps[kind].current?.name ?? kind.rawValue
        return min(bounds.width < 740 ? 112 : 145, max(84,Draw.width(label,Fonts.ui(14,.medium))+55))
    }

    init(_ model:Workspace, apps:ExternalApps) {
        self.model = model
        self.apps = apps
        overview = Overview(model)
        picker = PeriodPicker(model)
        charts = Charts(model)
        timeline = Timeline(model)
        super.init(frame:.zero)
        wantsLayer = true
        addSubview(header)
        [branch,changes,terminal,terminalArrow,editor,editorArrow,historyTab,statsTab,filter,export,back,overview,picker,charts,timeline,
         marker,start,remove,skipped,projectFilter,goBack,goForward,refresh].forEach { addSubview($0) }
        goBack.symbol("chevron.left",size:15,color:Ink.text)
        goForward.symbol("chevron.right",size:15,color:Ink.text)
        goBack.handler = { [weak self] in self?.navigate(forward:false) }
        goForward.handler = { [weak self] in self?.navigate(forward:true) }
        goBack.hoverRadius = 16
        goForward.hoverRadius = 16
        refresh.hoverRadius = 17
        refresh.handler = { [weak model] in
            guard let model else { return }
            model.refresh(all:model.allProjects,force:true)
        }
        start.handler = { [weak self] in
            guard let self else { return }
            if self.model.problem == nil { self.add() }
            else { self.model.refresh(all:true,force:true) }
        }
        remove.configure("从列表移除",size:13,color:Ink.muted)
        remove.handler = { [weak model] in if let path = model?.path { model?.remove(path) } }
        configureApplication(.terminal,button:terminal,arrow:terminalArrow)
        configureApplication(.editor,button:editor,arrow:editorArrow)
        branch.showHover = false
        branch.renderer = { [weak self] r,hot in
            guard let self else { return }
            Draw.rect(r,hot ? Ink.buttonHover : Ink.button,16,
                      stroke:self.branchOpen ? Ink.accent : Ink.border,width:self.branchOpen ? 1.6 : 1)
            Draw.icon("git-branch",box(13,r.midY-8.5,17,17),Ink.text)
            Draw.text(self.branchName,box(38,0,r.width-68,r.height),Fonts.ui(14,.medium),Ink.text,.left,mode:.byTruncatingMiddle)
            Draw.icon("chevron.down",box(r.width-23,r.midY-6,12,12),Ink.body)
        }
        changes.dimWhenDisabled = false
        changes.renderer = { [weak self] r,_ in
            guard let self else { return }
            let dirty = self.model.snapshot?.state.changes.isEmpty == false
            let busy = self.model.isSwitching
            let color = busy ? Ink.accent : (dirty ? Ink.pink : Ink.good)
            Draw.dot(10,r.midY,4.5,color)
            Draw.text(self.statusText,box(24,0,r.width-38,r.height),Fonts.ui(14,.medium),color)
            if dirty && !busy { Draw.icon("chevron.right",box(r.width-14,r.midY-6,11,12),Ink.muted) }
        }
        historyTab.handler = { [weak model] in model?.showStatistics(false) }
        statsTab.handler = { [weak model] in model?.showStatistics(true) }
        for (i,button) in [historyTab,statsTab].enumerated() {
            button.renderer = { [weak model] r,_ in
                let active = model?.displayStats == (i == 1)
                Draw.text(i==0 ? "提交记录" : "提交统计",r,Fonts.ui(16,active ? .semibold : .medium),active ? Ink.text : Ink.muted,.center)
            }
        }
        filter.renderer = { [weak model] r,_ in
            let mine = model?.filteringSelf == true
            if model?.allProjects == true {
                Self.filterRow(r,projects:false,value:mine ? "仅自己" : "所有人")
                return
            }
            Draw.icon(mine ? "person" : "person.2",box(8,r.midY-9,18,18),Ink.body)
            Draw.text(mine ? "仅自己" : "所有人",box(34,0,50,r.height),Fonts.ui(14,.medium),Ink.body)
            Draw.icon("chevron.down",box(r.width-17,r.midY-6,12,12),Ink.body)
        }
        filter.handler = { [weak self] in self?.authorsMenu() }
        projectFilter.toolTip = "勾选参与统计和导出的项目"
        projectFilter.renderer = { [weak model] r,_ in
            guard let model else { return }
            let value = model.projectSubset == nil ? "全部项目" : "已选 \(model.statisticsProjectCount) 个项目"
            Self.filterRow(r,projects:true,value:value)
        }
        export.configure("导出",icon:"square.and.arrow.up",style:.outlined,size:13)
        export.hoverRadius = 16
        skipped.toolTip = "查看未计入统计的项目和原因"
        skipped.handler = { [weak model] in
            guard let model else { return }
            let reasons = model.skippedProjects.map { "\($0.name) · \($0.issue ?? "")" }
            model.onError("已跳过 \(reasons.count) 个项目", reasons.joined(separator:"\n"))
        }
        back.handler = { [weak model] in model?.viewBranch(nil) }
        back.configure("返回当前分支",icon:"arrow.uturn.backward",size:12,color:Ink.accent)
    }
    required init?(coder:NSCoder) { fatalError() }

    var bookmark: Bookmark {
        Bookmark(current:current, past:past, future:future, charts:charts.bookmark, timeline:timeline.bookmark)
    }

    func restore(_ bookmark: Bookmark) {
        current = bookmark.current
        past = bookmark.past
        future = bookmark.future
        // The first update revalidates both stacks against the current project list.
        charts.bookmark = bookmark.charts
        timeline.bookmark = bookmark.timeline
    }

    private static func filterRow(_ r:NSRect, projects:Bool, value:String) {
        let icon = box(14,r.midY-11.5,23,23)
        Draw.gradient(icon,from:projects ? Ink.palette.highlight : NSColor(0xB184FF),
                      to:projects ? Ink.strong : NSColor(0x804DF2),radius:6)
        Draw.icon(projects ? "square.3.layers.3d" : "person.fill",icon.insetBy(dx:3.5,dy:3.5),.white)
        Draw.text(projects ? "统计项目" : "提交作者",box(47,0,105,r.height),Fonts.ui(14,.medium))
        Draw.text(value,box(154,0,r.width-189,r.height),Fonts.ui(13.5),Ink.muted,.right)
        Draw.icon(projects ? "chevron.right" : "chevron.up.chevron.down",box(r.width-28,r.midY-7,13,14),Ink.muted)
    }
    private func updateNavigation() {
        guard !model.library.paths.isEmpty else {
            current = nil
            knownPaths = []
            past.removeAll()
            future.removeAll()
            return
        }
        let next: Destination = model.path.map(Destination.project) ?? .all
        if next != current {
            if let current { past.append(current) }
            if past.count > 100 { past.removeFirst() }
            current = next
            future.removeAll()
        }
        if knownPaths != model.library.paths {
            knownPaths = model.library.paths
            let valid = Set(knownPaths)
            func invalid(_ entry:Destination) -> Bool {
                if case let .project(path) = entry { return !valid.contains(path) }
                return false
            }
            past.removeAll(where:invalid)
            future.removeAll(where:invalid)
        }
        while past.last == next { past.removeLast() }
        while future.last == next { future.removeLast() }
        goBack.isEnabled = !past.isEmpty && !model.blocksActions
        goForward.isEnabled = !future.isEmpty && !model.blocksActions
    }
    private func navigate(forward:Bool) {
        guard !model.blocksActions, let current,
              let target = forward ? future.popLast() : past.popLast() else { return }
        if forward { past.append(current) } else { future.append(current) }
        self.current = target
        switch target {
        case .all: model.showAllProjects()
        case let .project(path): model.select(path)
        }
    }
    private func configureApplication(_ kind:AppKind,button:ActionButton,arrow:ActionButton) {
        button.handler = { [weak self] in self?.open(kind) }
        button.renderer = { [weak self] r,_ in
            guard let choice = self?.apps[kind] else { return }
            choice.drawIcon(in:box(12,r.midY-10.5,21,21))
            Draw.text(choice.current?.name ?? kind.rawValue,box(40,0,r.width-48,r.height),Fonts.ui(14,.medium))
        }
        arrow.symbol("chevron.down",size:12)
        arrow.handler = { [weak self,weak button] in
            guard let self, let button else { return }
            let anchor = NSPoint(x:button.frame.minX,y:button.frame.maxY+2)
            self.applicationMenu(kind).popUp(positioning:nil,at:anchor,in:self)
        }
        arrow.toolTip = "选择其他\(kind.rawValue)"
    }
    func open(_ kind:AppKind) {
        guard let snapshot = model.snapshot, !model.blocksActions else { return }
        guard apps[kind].current != nil else { chooseApp(kind); return }
        apps.open(folder:snapshot.repository.root,with:kind)
    }
    func chooseApplication(_ url:URL,for kind:AppKind) {
        guard model.snapshot != nil, !model.blocksActions else { return }
        model.chooseApplication(url,for:kind)
        open(kind)
    }
    private func authorsMenu() {
        guard normal else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let mine = MenuAction("仅自己",image:"person",checked:model.filteringSelf) { [weak model] in model?.setMine(true) }
        mine.isEnabled = model.allProjects || model.snapshot?.email != nil
        menu.addItem(mine)
        menu.addItem(MenuAction("所有人",image:"person.2",checked:!model.filteringSelf) { [weak model] in model?.setMine(false) })
        menu.addItem(.separator())
        let email = model.allProjects ? "按各项目的 Git 用户邮箱筛选" : (model.snapshot?.email ?? "未设置 Git 用户邮箱")
        let note = NSMenuItem(title:email,action:nil,keyEquivalent:"")
        note.isEnabled = false
        menu.addItem(note)
        menu.popUp(positioning:nil,at:NSPoint(x:model.allProjects ? filter.frame.maxX - menu.size.width : filter.frame.minX,y:filter.frame.maxY+2),in:self)
    }
    func applicationMenu(_ kind:AppKind) -> NSMenu {
        apps[kind].menu { [weak self] url in
            if let url { self?.chooseApplication(url,for:kind) }
            else { self?.chooseApp(kind) }
        }
    }
    func update() {
        apps.terminal.select(model.library.terminal)
        apps.editor.select(model.library.editor)
        let busy = model.blocksActions
        let showStats = model.displayStats
        [branch,changes,terminal,terminalArrow,editor,editorArrow,historyTab,statsTab,marker].forEach { $0.isHidden = model.snapshot == nil }
        updateNavigation()
        goBack.isHidden = !normal && model.problem == nil
        goForward.isHidden = goBack.isHidden
        let refreshing = model.isReading || model.rangeLoading || (model.pageLoading && model.history.isEmpty)
        refresh.isHidden = !normal
        refresh.isEnabled = !busy && !refreshing
        if model.allProjects {
            refresh.showHover = true
            refresh.symbol("arrow.clockwise",size:17,color:Ink.text)
            refresh.setLabel("刷新全部项目")
        } else {
            refresh.configure(refreshing ? "刷新中" : "刷新",icon:refreshing ? nil : "arrow.clockwise",style:.outlined,size:13)
            refresh.setLabel(refreshing ? "正在刷新提交记录" : "刷新当前仓库的提交记录")
        }
        filter.isHidden = !normal
        projectFilter.isHidden = !model.allProjects
        if model.allProjects {
            let all = model.projectSubset == nil
            let title = all ? "全部项目" : "已选 \(model.statisticsProjectCount)/\(model.library.paths.count)"
            projectFilter.needsDisplay = true
            projectFilter.toolTip = "勾选参与统计和导出的项目\n" + coverage
            projectFilter.setLabel("筛选项目，\(title)")
            projectFilter.isEnabled = !busy
        }
        timeline.isHidden = !normal
        skipped.isHidden = !model.allProjects || model.skippedProjects.isEmpty
        if !skipped.isHidden {
            skipped.configure("已跳过 \(model.skippedProjects.count) 个项目",icon:"exclamationmark.circle",size:13,color:Ink.accent)
        }
        [branch,terminal,terminalArrow,editor,editorArrow,historyTab,statsTab,filter,back].forEach { $0.isEnabled = !busy }
        overview.isHidden = !normal || showStats
        picker.isHidden = !normal || !showStats
        export.isHidden = !normal || !showStats
        export.isEnabled = model.canExport
        export.toolTip = model.allProjects ? "按项目分组导出当前筛选的提交（Excel 或 TXT）" : "导出当前范围和作者的提交（Excel 或 TXT）"
        charts.isHidden = !normal || !showStats
        back.isHidden = !normal || model.preview == nil
        let waiting = model.path != nil && model.problem == nil && !normal
        start.isHidden = normal || waiting
        remove.isHidden = normal || model.problem == nil
        start.isEnabled = !busy
        header.needsDisplay = true
        needsLayout = true
        guard normal else {
            // A reopened window validates its repository before restoring the scroll position.
            if !waiting || timeline.bookmark == nil { timeline.reset() }
            let failed = model.problem != nil
            start.configure(failed ? "重新读取" : (model.isAdding ? "正在添加…" : "添加项目"),
                            icon:failed ? "arrow.clockwise" : "plus",style:.primary)
            toolTip = model.problem
            return
        }
        toolTip = nil
        filter.setLabel(model.filteringSelf ? "仅自己" : "所有人")
        filter.needsDisplay = true
        if showStats { picker.update(); charts.update() }
        else { overview.update() }
        if !model.readsSuspended { timeline.update() }
        guard let snapshot = model.snapshot else {
            filter.toolTip = "按各项目的 Git 作者邮箱筛选"
            return
        }
        for (kind,button) in [(AppKind.terminal,terminal),(.editor,editor)] {
            let name = apps[kind].current?.name ?? kind.rawValue
            button.setLabel("使用 \(name) 打开项目")
            button.needsDisplay = true
        }
        branchName = snapshot.state.title.oneLine
        branch.setLabel("当前工作分支 \(branchName)，选择分支")
        branch.needsDisplay = true
        let count = snapshot.state.changes.count
        statusText = model.isSwitching ? "正在切换分支…" : (count == 0 ? "工作区干净" : "\(count) 个文件未提交")
        changes.setLabel(statusText)
        changes.toolTip = count > 0 ? "查看工作区和暂存区的文件" : nil
        changes.isEnabled = !busy && count>0
        changes.needsDisplay = true
        filter.toolTip = snapshot.email.map { "按 Git 作者邮箱筛选 · \($0)" } ?? "项目未设置 Git 用户邮箱，显示所有人"
        historyTab.setAccessibilityValue(showStats ? "" : "已选中")
        statsTab.setAccessibilityValue(showStats ? "已选中" : "")
        historyTab.needsDisplay = true
        statsTab.needsDisplay = true
    }
    func updateShortcutHints(_ keys:Shortcuts) {
        refresh.toolTip = (model.allProjects ? "刷新全部项目" : "刷新当前仓库的本地提交记录") + "  \(keys[.refresh])"
        historyTab.toolTip = "提交记录  \(keys[.history])"
        statsTab.toolTip = "提交统计  \(keys[.stats])"
        branch.toolTip = "当前工作分支 · \(branchName)  \(keys[.branches])"
        terminal.toolTip = "用 \(apps.terminal.current?.name ?? "终端") 打开项目根目录  \(keys[.terminal])"
        editor.toolTip = "用 \(apps.editor.current?.name ?? "编辑器") 打开项目根目录  \(keys[.editor])"
    }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let x = pad, width = w-2*x
        let center = h*0.48
        if !normal && model.problem == nil && model.path != nil {
            header.frame = box(0,h/2-18,w,36)
        } else {
            header.frame = box(0,0,w,normal ? contentTop + 1 : h)
        }
        start.frame = box(bounds.midX-77,center+53,154,39)
        remove.frame = box(bounds.midX-73,center+103,146,32)
        goBack.frame = box(x,20,36,33)
        goForward.frame = box(x+37,20,36,33)
        guard normal else { return }
        overview.frame = box(x,contentTop+14,width,87)
        picker.frame = box(x,contentTop,width,66)
        let graphHeight = min(233,max(168,round((h-contentTop-66)*0.44)))
        charts.frame = box(x,picker.frame.maxY,width,graphHeight)
        let top = model.displayStats ? charts.frame.maxY+(model.allProjects ? 0 : 13) : overview.frame.maxY+18
        timeline.frame = box(x,top,width,h-top-12)
        if model.allProjects {
            export.frame = box(w-x-81,20,81,33)
            refresh.frame = box(export.frame.minX-43,20,33,33)
            skipped.frame = box(refresh.frame.minX-151,20,140,33)
            projectFilter.frame = box(x,72,width,46)
            filter.frame = box(x,118,width,46)
            lastTab = nil
            return
        }
        filter.frame = box(w-x-101,103,103,34)
        export.frame = box(filter.frame.minX-91,103,81,33)
        refresh.frame = box((model.displayStats ? export.frame.minX : filter.frame.minX)-91,103,81,33)
        editorArrow.frame = box(w-x-32,20,32,33)
        editor.frame = box(editorArrow.frame.minX-toolWidth(.editor),20,toolWidth(.editor),33)
        terminalArrow.frame = box(editor.frame.minX-42,20,32,33)
        terminal.frame = box(terminalArrow.frame.minX-toolWidth(.terminal),20,toolWidth(.terminal),33)
        let titleX = goForward.frame.maxX+14
        let available = terminal.frame.minX-titleX-10
        let labelWidth = Draw.width(projectTitle,Fonts.ui(20,.semibold))+2
        let branchDesired = max(116,Draw.width(branchName,Fonts.ui(14,.medium))+73)
        let bw = min(branchDesired,max(122,min(265,available*0.49)))
        projectWidth = min(labelWidth,available-bw-12)
        branch.frame = box(titleX+projectWidth+12,20,bw,33)
        changes.frame = box(x-2,61,Draw.width(statusText,Fonts.ui(14,.medium))+45,28)
        historyTab.frame = box(x-1,101,86,36)
        statsTab.frame = box(x+97,101,86,36)
        let markerX = model.displayStats ? statsTab.frame.minX : historyTab.frame.minX
        marker.place(box(markerX,142,86,3),animate:lastTab != nil && lastTab != model.displayStats)
        lastTab = model.displayStats
        back.frame = box(w-x-118,152,118,31)
    }
    private func paintHeader() {
        if !goBack.isHidden {
            Draw.rect(goBack.frame.union(goForward.frame), Ink.button, 16.5, stroke:Ink.border)
            let x = goBack.frame.maxX+0.5
            Draw.line(x,30,x,43,color:Ink.overlay.withAlphaComponent(0.17))
        }
        guard normal else { paintWelcome(); return }
        let titleX = goForward.frame.maxX+14
        if model.allProjects {
            Draw.text("全部项目统计",box(titleX,18,181,37),Fonts.ui(20,.semibold))
            Draw.rect(refresh.frame,Ink.button,16.5,stroke:Ink.border)
            Draw.rect(projectFilter.frame.union(filter.frame),Ink.panel,13,stroke:Ink.border)
            Draw.line(pad+47,117.5,bounds.width-pad-15,117.5,color:Ink.rule)
            return
        }
        Draw.text(projectTitle,box(titleX,18,projectWidth,37),Fonts.ui(20,.semibold))
        for (button,arrow) in [(terminal,terminalArrow),(editor,editorArrow)] {
            Draw.rect(button.frame.union(arrow.frame),Ink.button,16.5,stroke:Ink.border)
            Draw.line(arrow.frame.minX+0.5,27,arrow.frame.minX+0.5,46,color:Ink.border)
        }
        Draw.line(pad,144.5,bounds.width-pad,144.5,color:Ink.border)
        if let branch = model.previewBranch {
            let w = bounds.width-2*pad
            Draw.rect(box(pad,152,w,31),Ink.selection.withAlphaComponent(0.7),7)
            Draw.icon("eye",box(pad+10,159,18,16),Ink.accent)
            Draw.text("预览  "+branch.name.oneLine,box(pad+36,152,w-164,31),Fonts.ui(13,.medium),Ink.body)
        }
    }
    private func paintWelcome() {
        let m = bounds.midX, y = bounds.height*0.48
        if model.path != nil && model.problem == nil {
            Draw.text(model.isSwitching ? "正在切换分支…" : "正在读取 \(projectTitle)…",header.bounds.insetBy(dx:26,dy:0),Fonts.ui(15),Ink.muted,.center)
            return
        }
        if model.problem == nil {
            let center = NSPoint(x:m,y:y-79)
            let glow = NSGradient(starting:Ink.brand.withAlphaComponent(0.18),ending:Ink.brand.withAlphaComponent(0))
            glow?.draw(fromCenter:center,radius:0,toCenter:center,radius:82,options:[])
            Draw.logo(box(m-35,y-114,70,70))
        } else {
            Draw.icon("folder.badge.questionmark",box(m-30,y-110,60,60),Ink.accent)
        }
        let title = model.problem == nil ? "添加第一个 Git 项目" : "无法读取 \(projectTitle)"
        Draw.text(title,box(32,y-30,bounds.width-64,37),Fonts.ui(22,.semibold),Ink.text,.center)
        let subtitle = model.problem?.oneLine ?? "选择本地仓库，或把项目文件夹拖到这里"
        Draw.text(subtitle,box(33,y+11,bounds.width-66,26),Fonts.ui(14),Ink.muted,.center)
    }
}
