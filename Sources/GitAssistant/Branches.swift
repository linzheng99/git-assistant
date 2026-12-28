import AppKit
import GitCore

private enum BranchEntry {
    case header(String)
    case row(Branch)
    var branch: Branch? {
        if case let .row(item) = self { return item }
        return nil
    }
}

private final class BranchCell: Surface {
    var entry: BranchEntry = .header("")
    var selected = false
    var current = false
    func render(_ entry: BranchEntry, selected: Bool, current: Bool) {
        self.entry = entry
        self.selected = selected
        self.current = current
        switch entry {
        case let .header(title):
            toolTip = nil
            setAccessibilityLabel(title)
        case let .row(branch):
            toolTip = "\(branch.name) · \(branch.oid.prefix(10))"
            setAccessibilityLabel([branch.remote ? "远程" : "本地",branch.name,current ? "当前" : ""].joined(separator:" "))
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        let b = bounds
        switch entry {
        case let .header(title):
            if title == "远程分支" { Draw.line(8,0.5,b.width-8,0.5) }
            Draw.text(title,box(8,0,b.width-16,b.height),Fonts.ui(13,.medium),Ink.muted)
        case let .row(branch):
            if selected { Draw.rect(b.insetBy(dx:0,dy:1),Ink.selection,7,stroke:Ink.accent,width:1.4) }
            Draw.icon(branch.remote ? "cloud" : "git-branch",box(11,b.midY-8.5,17,17),Ink.body)
            Draw.text(branch.name,box(40,0,b.width-(current ? 113 : 54),b.height),Fonts.ui(14,selected ? .semibold : .regular))
            if current {
                Draw.icon("checkmark",box(b.width-63,b.midY-7,15,14),Ink.accent,weight:.bold)
                Draw.text("当前",box(b.width-41,0,32,b.height),Fonts.ui(12,.medium),Ink.body)
            }
        }
    }
}

final class Branches: Surface, NSTableViewDataSource, NSTableViewDelegate {
    let search = SearchBox("搜索分支")
    let viewHistory = ActionButton("查看记录")
    let checkout = ActionButton("切换分支")
    private let table = NSTableView()
    private lazy var scroll = NSScrollView.list(table)
    private var entries = [BranchEntry]()
    private var chosen: String?
    private let snapshot: ProjectSnapshot
    private var rebuilding = false
    var close: () -> Void = {}
    var preview: (Branch) -> Void = { _ in }
    var switchTo: (Branch) -> Void = { _ in }
    var selection: Branch? {
        guard entries.indices.contains(table.selectedRow) else { return nil }
        return entries[table.selectedRow].branch
    }

    init(snapshot: ProjectSnapshot, preview: String?) {
        self.snapshot = snapshot
        self.chosen = preview ?? snapshot.state.branch.map { "refs/heads/"+$0 }
        let local = snapshot.branches.contains { !$0.remote }
        let remote = snapshot.branches.contains { $0.remote }
        let rows = snapshot.branches.count + (local ? 1 : 0) + (remote ? 1 : 0)
        let height = 187 + CGFloat(min(8,max(4,rows))) * 38
        super.init(frame:box(0,0,361,height))
        let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier("branches"))
        column.resizingMask = .autoresizingMask
        column.width = 333
        table.addTableColumn(column)
        table.style = .plain
        table.headerView = nil
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.rowHeight = 38
        table.focusRingType = .none
        table.allowsMultipleSelection = false
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openPreview)
        table.setAccessibilityLabel("项目分支")
        [search,scroll,viewHistory,checkout].forEach { addSubview($0) }
        search.changed = { [weak self] _ in self?.reload() }
        search.enter = { [weak self] in self?.openPreview() }
        search.moveSelection = { [weak self] step in self?.move(step) }
        search.escape = { [weak self] in self?.close() }
        viewHistory.configure("查看记录",icon:"list.bullet",style:.outlined)
        viewHistory.handler = { [weak self] in self?.openPreview() }
        viewHistory.toolTip = "只查看提交，不修改工作区  ↩"
        checkout.configure("切换分支",style:.primary)
        checkout.handler = { [weak self] in
            guard let self,let branch = self.selection, self.checkout.isEnabled else { return }
            self.switchTo(branch)
        }
        reload()
    }
    required init?(coder:NSCoder) { fatalError() }
    private func current(_ branch:Branch?) -> Bool {
        guard let branch else { return false }
        return !branch.remote && branch.name == snapshot.state.branch
    }
    private func reload() {
        let query = search.query
        let branches = snapshot.branches.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        var items = [BranchEntry]()
        for remote in [false,true] {
            let group = branches.filter { $0.remote == remote }
            if !group.isEmpty {
                items.append(.header(remote ? "远程分支" : "本地分支"))
                items.append(contentsOf:group.map(BranchEntry.row))
            }
        }
        if items.isEmpty { items.append(.header(query.isEmpty ? "项目还没有分支提交" : "没有匹配的分支")) }
        entries = items
        rebuilding = true
        table.deselectAll(nil)
        table.reloadData()
        rebuilding = false
        if let i = entries.firstIndex(where:{ $0.branch != nil && $0.branch?.ref == chosen }) ??
            entries.firstIndex(where:{ $0.branch != nil }) {
            table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false)
            table.scrollRowToVisible(i)
        }
        sync()
    }
    func move(_ step:Int) {
        var i = table.selectedRow + step
        while entries.indices.contains(i) {
            if entries[i].branch != nil {
                table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false)
                table.scrollRowToVisible(i)
                return
            }
            i += step
        }
    }
    func select(ref:String) {
        if let i = entries.firstIndex(where: { $0.branch?.ref == ref }) {
            table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false)
            table.scrollRowToVisible(i)
            sync()
        }
    }
    @objc private func openPreview() {
        if let selection { preview(selection) }
    }
    func numberOfRows(in tableView:NSTableView) -> Int { entries.count }
    func tableView(_ tableView:NSTableView, shouldSelectRow row:Int) -> Bool { entries[row].branch != nil }
    func tableView(_ tableView:NSTableView, viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("branchRow")
        let cell = tableView.makeView(withIdentifier:id,owner:nil) as? BranchCell ?? BranchCell(frame:.zero)
        cell.identifier = id
        let item = entries[row]
        cell.render(item,selected:tableView.selectedRow == row,current:current(item.branch))
        return cell
    }
    func tableViewSelectionDidChange(_ notification:Notification) {
        if !rebuilding { sync() }
    }
    private func sync() {
        if let selection { chosen = selection.ref }
        viewHistory.isEnabled = selection != nil
        checkout.isEnabled = selection != nil && !current(selection)
        if selection?.remote == true {
            checkout.toolTip = "创建并切换到本地跟踪分支，需先确认"
        } else { checkout.toolTip = current(selection) ? "已在当前分支" : "切换工作区分支" }
        let range = table.rows(in:table.visibleRect)
        if range.location != NSNotFound {
            for row in range.location..<NSMaxRange(range) where entries.indices.contains(row) {
                if let cell = table.view(atColumn:0,row:row,makeIfNecessary:false) as? BranchCell {
                    cell.selected = row == table.selectedRow
                    cell.needsDisplay = true
                }
            }
        }
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        search.frame = box(19,18,bounds.width-38,34)
        scroll.frame = box(13,59,bounds.width-26,bounds.height-183)
        table.tableColumns.first?.width = scroll.contentSize.width
        let width = floor((bounds.width-40)/2)
        viewHistory.frame = box(14,bounds.height-61,width,43)
        checkout.frame = box(bounds.width-14-width,bounds.height-61,width,43)
    }
    override func draw(_ dirtyRect:NSRect) {
        Draw.rect(bounds,Ink.panel)
        let y = bounds.height-116
        Draw.line(20,y+0.5,bounds.width-20,y+0.5,color:Ink.border)
        let count = snapshot.state.changes.count
        let fg = count > 0 ? Ink.pink : Ink.good
        Draw.icon(count > 0 ? "exclamationmark.triangle" : "checkmark.circle",box(21,y+16,18,18),fg)
        let message = count > 0 ? "当前分支有 \(count) 个文件未提交" : "当前工作区干净"
        Draw.text(message,box(49,y+7,bounds.width-65,36),Fonts.ui(13,.medium),fg)
    }
}
