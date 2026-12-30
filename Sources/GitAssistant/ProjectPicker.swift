import AppKit

/// Search only changes row visibility. Keep pending checks until Apply, including hidden rows.
final class ProjectPicker: DialogContent {
    override var keyViews: [NSView] { [search.input,all] + rows + [dismiss,confirm] }
    let search = SearchBox("搜索项目")
    let all = ActionButton("全选")
    private(set) var rows: [ActionButton] = []
    let dismiss = ActionButton("取消")
    let confirm = ActionButton("应用")
    var select: (Set<String>) -> Void = { _ in }
    var cancel: () -> Void = {}
    private let paths: [String]
    private let list = Surface()
    private lazy var scroll = NSScrollView.list(list)
    private let empty = NSTextField(labelWithString:"没有匹配的项目")
    private let warning = NSTextField(labelWithString:"请至少选择一个项目")
    private var count = ""
    private let compact: Bool

    init(projects: [(path:String, name:String)], subset: Set<String>?, compactHeight: CGFloat? = nil) {
        paths = projects.map(\.path)
        compact = compactHeight != nil
        super.init(frame:box(0,0,compact ? 332 : 454,compactHeight ?? 542))
        if !compact { heading("选择统计项目",subtitle:"只统计勾选的项目，导出时按项目分组。") }
        search.frame = box(25,92,404,34)
        search.input.setAccessibilityLabel(compact ? "搜索菜单栏项目" : "搜索统计项目")
        search.changed = { [weak self] _ in self?.filter() }
        search.escape = { [weak self] in self?.cancel() }
        search.enter = { [weak self] in self?.confirm.performClick(nil) }

        all.frame = box(25,139,404,43)
        all.setButtonType(.switch)
        all.allowsMixedState = true
        all.toolTip = "选择或取消所有项目，包括搜索结果以外的项目"
        all.handler = { [weak self] in self?.toggleAll() }
        all.renderer = { [weak self] rect,_ in
            guard let self else { return }
            Draw.icon("square.3.layers.3d",box(15,12,20,19),Ink.body)
            Draw.text("全选",box(47,0,100,43),Fonts.ui(14,.medium))
            if !compact { Draw.text(count,box(150,0,209,43),Fonts.ui(12.5),Ink.muted,.right) }
            Self.checkbox(all)
        }
        scroll.frame = box(25,182,404,287)
        empty.font = Fonts.ui(13)
        empty.textColor = Ink.muted
        empty.alignment = .center
        empty.frame = box(25,207,404,22)
        for (index,project) in projects.enumerated() {
            let row = ActionButton(project.name)
            row.setButtonType(.switch)
            row.title = project.name
            row.state = (subset?.contains(project.path) ?? true) ? .on : .off
            row.toolTip = project.path
            row.setAccessibilityHelp(project.path)
            row.handler = { [weak self] in self?.updateSelection() }
            row.renderer = { [weak row] rect,_ in
                guard let row else { return }
                if row.frame.minY > 0 {
                    Draw.line(47,0.5,rect.width-14,0.5,color:Self.separator)
                }
                Draw.projectIcon(row.title,index:index,in:box(14,9.5,22,22))
                Draw.text(row.title,box(47,0,rect.width-92,41),Fonts.ui(14),Ink.text,.left,mode:.byTruncatingMiddle)
                Self.checkbox(row)
            }
            rows.append(row)
            list.addSubview(row)
        }
        warning.font = Fonts.ui(12)
        warning.textColor = Ink.pink
        warning.frame = box(23,498,206,20)
        [search,all,scroll,empty,warning].forEach { addSubview($0) }
        footer(dismiss,"取消",primary:false) { [weak self] in self?.cancel() }
        footer(confirm,"应用") { [weak self] in
            guard let self else { return }
            select(Set(zip(paths,rows).compactMap { path,row in row.state == .on ? path : nil }))
        }
        if let height = compactHeight {
            search.frame = box(14,42,304,30)
            all.frame = box(14,74,304,43)
            scroll.frame = box(14,117,304,height-172)
            empty.frame = box(14,126,304,22)
            warning.frame = box(14,height-37,152,20)
            dismiss.frame = box(176,height-42,66,29)
            confirm.frame = box(251,height-42,66,29)
        }
        filter()
        updateSelection()
    }
    required init?(coder:NSCoder) { fatalError() }

    private func filter() {
        let query = search.query
        var y: CGFloat = 0
        for (path,row) in zip(paths,rows) {
            row.isHidden = !query.isEmpty && !row.title.localizedCaseInsensitiveContains(query)
                && !path.localizedCaseInsensitiveContains(query)
            if row.isHidden { continue }
            row.frame = box(0,y,scroll.contentSize.width,41)
            row.needsDisplay = true
            y += 41
        }
        empty.isHidden = y > 0
        list.frame = box(0,0,scroll.contentSize.width,max(y,scroll.contentSize.height))
        scroll.toTop()
    }

    private func toggleAll() {
        let clear = rows.allSatisfy { $0.state == .on }
        for row in rows { row.state = clear ? .off : .on }
        updateSelection()
    }

    private func updateSelection() {
        let selected = rows.filter { $0.state == .on }.count
        all.state = selected == 0 ? .off : (selected == rows.count ? .on : .mixed)
        count = "已选 \(selected) / \(rows.count) 个项目"
        if compact { needsDisplay = true }
        all.setAccessibilityLabel("全选，"+count)
        all.needsDisplay = true
        warning.isHidden = selected > 0
        confirm.isEnabled = selected > 0
        confirm.needsDisplay = true
    }

    private static func checkbox(_ button: NSButton) {
        let rect = box(button.bounds.width-31,button.bounds.midY-8.5,17,17)
        if button.state == .off {
            Draw.rect(rect,Ink.overlay.withAlphaComponent(0.07),5,stroke:Ink.overlay.withAlphaComponent(0.22))
        } else {
            Draw.rect(rect,Ink.strong,5)
            Draw.icon(button.state == .mixed ? "minus" : "checkmark",rect.insetBy(dx:2,dy:2),.white,weight:.bold)
        }
    }

    override func draw(_ dirtyRect:NSRect) {
        if compact {
            Draw.rect(bounds,Ink.panel,14,stroke:Ink.border)
            Draw.text("筛选项目",box(16,0,126,42),Fonts.ui(14,.semibold))
            Draw.text(count,box(144,0,172,42),Fonts.ui(12),Ink.muted,.right)
            Draw.line(14,116.5,318,116.5,color:Self.separator)
            Draw.line(14,bounds.height-54.5,318,bounds.height-54.5,color:Self.separator)
            return
        }
        group(box(25,139,404,330))
        Draw.line(25,181.5,429,181.5,color:Self.separator)
    }
}
