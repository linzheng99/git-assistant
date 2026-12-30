import AppKit
import GitCore

final class MenuAction: NSMenuItem {
    private let body: () -> Void
    init(_ title: String, image symbol: String? = nil, checked: Bool = false, handler: @escaping () -> Void) {
        self.body = handler
        super.init(title: title, action: #selector(call), keyEquivalent: "")
        self.target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if checked { state = .on }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func call() { body() }
}

final class ProjectRow: ActionButton {
    let path: String
    private var active = false
    private var status: SidebarStatus?
    private var tileIndex = -1
    private let name: String
    init(_ path: String) {
        self.path = path
        self.name = path.folderName
        super.init(name)
        showHover = false
        renderer = { [weak self] r, hot in self?.paint(r, hot) }
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ state: SidebarStatus?, index: Int, selected: Bool) {
        guard index != tileIndex || active != selected || state != status else { return }
        status = state
        active = selected
        tileIndex = index
        let branch = state?.branch ?? "读取中…"
        let label = (state?.count).map { $0 == 0 ? "工作区干净" : "\($0) 个文件未提交" } ?? ""
        setLabel([name,branch,label].filter { !$0.isEmpty }.joined(separator: "，"))
        setAccessibilityValue(active ? "已选中" : "")
        toolTip = [path, branch, state?.problem ?? label].filter { !$0.isEmpty }.joined(separator: "\n")
        needsDisplay = true
    }
    private func paint(_ r: NSRect, _ hot: Bool) {
        if active {
            Draw.gradient(r, from:Ink.palette.top, to:Ink.palette.bottom, radius:11)
        } else if hot {
            Draw.rect(r, Ink.overlay.withAlphaComponent(0.07), 11)
        }
        Draw.projectIcon(name, index:tileIndex, in:box(10,r.midY-13.5,27,27))
        let count = status?.count ?? 0
        let badge = count > 999 ? "999+" : String(count)
        let badgeWidth = count > 0 ? Draw.width(badge, Fonts.ui(12,.semibold)) + 8 : (status?.problem == nil ? 0 : 22)
        let width = r.width-57-badgeWidth
        Draw.text(name, box(47,5,width,19), Fonts.ui(14,.semibold), active ? .white : Ink.text)
        Draw.text(status?.branch ?? "读取中…", box(47,24,width,17), Fonts.ui(12),
                  active ? NSColor.white.withAlphaComponent(0.9) : Ink.muted, .left, mode:.byTruncatingMiddle)
        if count > 0 {
            Draw.text(badge, box(r.width-10-badgeWidth,0,badgeWidth,r.height), Fonts.ui(12,.semibold),
                      active ? .white : Ink.pink, .right)
        } else if status?.problem != nil {
            Draw.icon("exclamationmark.circle", box(r.maxX-26,r.midY-8,16,16), active ? .white : Ink.pink)
        }
    }
}

final class Sidebar: Surface {
    struct Bookmark {
        fileprivate let text: String
        fileprivate let selection: String?
        fileprivate let origin: NSPoint
        let editorSelection: NSRange?
    }

    let model: Workspace
    var onAdd: () -> Void = {}
    let search = SearchBox("搜索项目")
    let allProjects = ActionButton("全部项目统计")
    let plus = ActionButton("添加项目")
    let add = ActionButton("添加项目")
    let settings = ActionButton("设置")
    private let doc = Surface()
    private lazy var scroll = NSScrollView.list(doc)
    private(set) var items = [ProjectRow]()
    private var paths = [String]()
    private var lastSelection: String?
    private var projectCount = 0
    private var pendingOrigin: NSPoint?
    private let message = NSTextField(labelWithString: "")

    init(_ model: Workspace) {
        self.model = model
        super.init(frame: .zero)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        allProjects.handler = { [weak self] in
            self?.window?.makeFirstResponder(nil)
            self?.model.showAllProjects()
        }
        allProjects.toolTip = "按日期查看所有已添加项目的本地提交"
        allProjects.showHover = false
        allProjects.renderer = { [weak model] r, hot in
            guard let model else { return }
            if model.allProjects {
                Draw.gradient(r, from:Ink.palette.top, to:Ink.palette.bottom, radius:11)
            } else if hot {
                Draw.rect(r, Ink.overlay.withAlphaComponent(0.07), 11)
            }
            let color: NSColor = model.allProjects ? .white : Ink.text
            Draw.icon("chart.bar.fill",box(13,r.midY-9,19,18),color)
            Draw.text("全部项目统计",box(44,0,r.width-50,r.height),Fonts.ui(14,.semibold),color)
        }
        plus.symbol("plus", size: 14, color: Ink.body)
        plus.handler = { [weak self] in self?.onAdd() }
        settings.symbol("gearshape", size: 19, color: Ink.text)
        add.handler = { [weak self] in self?.onAdd() }
        add.renderer = { r, _ in
            Draw.icon("plus", box(13,r.midY-8,16,16), Ink.text)
            Draw.text("添加项目", box(38,0,r.width-42,r.height), Fonts.ui(13,.medium))
        }
        message.textColor = Ink.muted
        message.font = Fonts.ui(13)
        message.alignment = .center
        [scroll, search, allProjects, plus, add, settings, message].forEach { addSubview($0) }
        search.changed = { [weak self] _ in
            self?.pendingOrigin = nil
            self?.update()
            self?.scroll.toTop()
        }
        search.enter = { [weak self] in
            guard let self, let path = paths.first(where: { $0 == model.path }) ?? paths.first else { return }
            model.select(path)
            window?.makeFirstResponder(nil)
        }
        search.moveSelection = { [weak self] step in self?.move(step) }
    }
    required init?(coder: NSCoder) { fatalError() }

    var bookmark: Bookmark {
        Bookmark(text: search.input.stringValue, selection: lastSelection,
                 origin: pendingOrigin ?? scroll.contentView.bounds.origin,
                 editorSelection: search.input.currentEditor()?.selectedRange)
    }

    func restore(_ bookmark: Bookmark) {
        // Restore the raw text without triggering a second filter pass or scrolling to the top.
        search.input.stringValue = bookmark.text
        search.clear.isHidden = bookmark.text.isEmpty
        search.needsLayout = true
        lastSelection = bookmark.selection
        pendingOrigin = bookmark.origin
    }

    func move(_ step: Int) {
        guard !paths.isEmpty else { return }
        let i = paths.firstIndex(of: model.path ?? "") ?? (step > 0 ? -1 : paths.count)
        let next = min(paths.count-1, max(i+step,0))
        model.select(paths[next])
    }
    func update() {
        let filter = search.query
        let visible = model.library.paths.filter {
            filter.isEmpty || $0.folderName.localizedCaseInsensitiveContains(filter) ||
                ($0 as NSString).abbreviatingWithTildeInPath.localizedCaseInsensitiveContains(filter)
        }
        if visible != paths {
            items.forEach { $0.removeFromSuperview() }
            paths = visible
            items = paths.map { path in
                let item = ProjectRow(path)
                item.handler = { [weak self] in
                    self?.window?.makeFirstResponder(nil)
                    self?.model.select(path)
                }
                let menu = NSMenu()
                menu.addItem(MenuAction("在访达中显示", image: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                })
                menu.addItem(.separator())
                menu.addItem(MenuAction("从列表移除", image: "minus.circle") { [weak self] in
                    self?.model.remove(path)
                })
                item.menu = menu
                doc.addSubview(item)
                return item
            }
            needsLayout = true
        }
        let indices = Dictionary(uniqueKeysWithValues: model.library.paths.enumerated().map { ($0.element, $0.offset) })
        for item in items {
            item.update(model.rows[item.path], index: indices[item.path] ?? 0, selected: model.path == item.path)
            item.dimWhenDisabled = false
            item.isEnabled = !model.blocksActions
        }
        add.isEnabled = !model.blocksActions
        allProjects.isEnabled = !model.blocksActions && !model.library.paths.isEmpty
        allProjects.setAccessibilityValue(model.allProjects ? "已选中" : "")
        allProjects.needsDisplay = true
        plus.isEnabled = !model.blocksActions
        settings.isEnabled = !model.blocksActions
        message.isHidden = !items.isEmpty
        message.stringValue = model.library.paths.isEmpty ? (model.isAdding ? "正在添加项目…" : "还没有项目") : "没有匹配的项目"
        if lastSelection != model.path {
            lastSelection = model.path
            pendingOrigin = nil
            layoutSubtreeIfNeeded()
            if let item = items.first(where: { $0.path == model.path }) { doc.scrollToVisible(item.frame) }
        }
        if projectCount != model.library.paths.count {
            projectCount = model.library.paths.count
            needsDisplay = true
        }
    }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        search.frame = box(17,55,w-34,32)
        allProjects.frame = box(13,174,w-26,40)
        plus.frame = box(w-44,231,26,26)
        scroll.frame = box(0,262,w-1,h-325)
        doc.frame = box(0,0,scroll.contentSize.width,max(scroll.contentSize.height,CGFloat(items.count)*49))
        for (i,item) in items.enumerated() { item.frame = box(13,CGFloat(i)*49+2,doc.bounds.width-25,45) }
        if let origin = pendingOrigin, !items.isEmpty, !scroll.contentView.bounds.isEmpty {
            pendingOrigin = nil
            scroll.contentView.scroll(to: origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        message.frame = box(12,275,w-24,26)
        add.frame = box(13,h-48,w-68,36)
        settings.frame = box(w-53,h-48,36,36)
    }
    @objc private func displayOptionsChanged(_ notification: Notification) { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.86
        let colors = Ink.sidebarGradient.map { $0.withAlphaComponent(opacity) }
        NSGradient(colors:colors)?.draw(in:bounds,angle:90)
        Draw.line(bounds.width-0.5,0,bounds.width-0.5,bounds.height,
                  color:NSColor(light:.black.withAlphaComponent(0.12),dark:.black.withAlphaComponent(0.26)))
        Draw.logo(box(21,108,46,46))
        Draw.text("Git Assistant", box(79,108,bounds.width-84,26), Fonts.ui(17,.semibold))
        Draw.text("\(model.library.paths.count) 个本地项目", box(79,134,bounds.width-84,19), Fonts.ui(12), Ink.brand)
        Draw.text("项目", box(23,231,110,26), Fonts.ui(12,.medium), Ink.muted)
        Draw.line(17,bounds.height-59.5,bounds.width-17,bounds.height-59.5,color:Ink.overlay.withAlphaComponent(0.13))
    }
}
