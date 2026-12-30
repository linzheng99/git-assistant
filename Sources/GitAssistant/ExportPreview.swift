import AppKit
import GitCore

enum ReportFile: Sendable {
    case excel(CommitWorkbook)
    case text(String)

    func write(to url: URL) throws {
        switch self {
        case .excel(let workbook): try workbook.write(to: url)
        case .text(let value): try value.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

final class ExportPreview: DialogContent, NSTableViewDataSource, NSTableViewDelegate {
    let format = NSSegmentedControl(labels: ["Excel", "TXT"], trackingMode: .selectOne, target: nil, action: nil)
    let sheets = NSPopUpButton(frame: .zero, pullsDown: false)
    let table = NSTableView()
    let text: NSTextView
    let dismiss = ActionButton("取消")
    let confirm = ActionButton("导出")
    override var keyViews: [NSView] { [format,sheets,table,text,dismiss,confirm] }

    private let report: CommitExport
    private let book: CommitWorkbook
    private let grid = NSScrollView()
    private let plain = NSTextView.scrollableTextView()
    private let save: (ReportFile, String) -> Void
    private let stamp = DateFormatter()
    private var preparation: Task<Void, Never>?
    private var preparedText: String?
    private var excel: Bool { format.selectedSegment == 0 }
    private var group: ProjectCommits?
    private var gridArea: NSRect { box(25,130,bounds.width-50,bounds.height-204) }
    private var textArea: NSRect { box(25,91,bounds.width-50,bounds.height-165) }

    init(report: CommitExport, cancel: @escaping () -> Void, save: @escaping (ReportFile, String) -> Void) {
        self.report = report
        self.book = report.workbook
        self.save = save
        text = plain.documentView as! NSTextView
        let mostRows = max(book.groups.count + book.skipped.count,book.groups.map { $0.records.count }.max() ?? 0)
        super.init(frame:box(0,0,722,240 + 35 * CGFloat(min(8,max(4,mostRows)))))
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = book.timeZone
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        heading("导出提交记录",subtitle:book.scope)
        format.frame = box(bounds.width-188,20,164,30)
        format.setWidth(79,forSegment:0)
        format.setWidth(73,forSegment:1)
        format.selectedSegment = 0
        format.target = self
        format.action = #selector(changeFormat)
        format.setAccessibilityLabel("导出格式")
        addSubview(format)

        sheets.frame = box(73,87,212,28)
        sheets.addItems(withTitles:book.sheetNames)
        sheets.setAccessibilityLabel("预览工作表")
        sheets.target = self
        sheets.action = #selector(changeSheet)
        addSubview(sheets)
        grid.frame = gridArea.insetBy(dx:5,dy:5)
        grid.drawsBackground = false
        grid.hasHorizontalScroller = true
        grid.hasVerticalScroller = true
        grid.autohidesScrollers = true
        grid.borderType = .noBorder
        table.style = .plain
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = true
        table.usesAutomaticRowHeights = false
        table.rowHeight = 32
        table.intercellSpacing = NSSize(width:3,height:2)
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = false
        table.target = self
        table.doubleAction = #selector(openRow)
        table.delegate = self
        grid.documentView = table
        addSubview(grid)
        changeSheet()

        plain.frame = textArea.insetBy(dx:5,dy:9)
        plain.drawsBackground = false
        plain.borderType = .noBorder
        plain.isHidden = true
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = true
        text.textContainerInset = NSSize(width:6,height:2)
        text.textContainer?.widthTracksTextView = true
        text.font = Fonts.mono(12)
        text.textColor = Ink.body
        text.setAccessibilityLabel("TXT 文本预览")
        addSubview(plain)
        footer(dismiss,"取消",primary:false,action:cancel)
        footer(confirm,"导出") { [weak self] in
            guard let self else { return }
            if excel { save(.excel(book),report.workbookFilename) }
            else if let preparedText { save(.text(preparedText),report.filename) }
        }
    }
    required init?(coder:NSCoder) { fatalError() }
    deinit { preparation?.cancel() }

    @objc private func changeFormat() {
        sheets.isHidden = !excel
        grid.isHidden = !excel
        plain.isHidden = excel
        confirm.isEnabled = excel || preparedText != nil
        confirm.needsDisplay = true
        needsDisplay = true
        guard !excel, preparedText == nil, preparation == nil else { return }
        text.string = "正在准备预览…"
        preparation = Task { [weak self, report] in
            guard let value = try? await Worker.run({ report.text() }), let self else { return }
            preparedText = value
            // Keep AppKit layout bounded even for a report with many thousands of rows.
            let excerpt = String(value.prefix(64_000))
            let visible = excerpt.utf8.count == value.utf8.count ? value : excerpt + "\n… 预览已截短，导出包含全部记录。"
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 4
            style.lineBreakMode = .byCharWrapping
            text.textStorage?.setAttributedString(NSAttributedString(string:visible,attributes:[
                .font:Fonts.mono(12), .foregroundColor:Ink.body, .paragraphStyle:style
            ]))
            text.scrollRangeToVisible(NSRange(location:0,length:0))
            confirm.isEnabled = true
            confirm.needsDisplay = true
        }
    }

    @objc private func openRow() {
        guard group == nil, book.groups.indices.contains(table.clickedRow) else { return }
        sheets.selectItem(at:table.clickedRow+1)
        changeSheet()
    }

    @objc private func changeSheet() {
        // AppKit can ask for old rows while column widths are changing.
        table.deselectAll(nil)
        table.dataSource = nil
        let index = sheets.indexOfSelectedItem - 1
        group = book.groups.indices.contains(index) ? book.groups[index] : nil
        let columns: [(String,CGFloat)] = group == nil
            ? [("项目",138),("提交次数",72),("最近提交时间",148),("筛选邮箱",155),("工作表",131)]
            : [("提交时间",148),("作者",108),("提交标题",315),("邮箱",205),("提交 ID",364)]
        for (i, definition) in columns.enumerated() {
            if i == table.numberOfColumns {
                table.addTableColumn(NSTableColumn(identifier:NSUserInterfaceItemIdentifier(String(i))))
            }
            let column = table.tableColumns[i]
            column.title = definition.0
            column.width = definition.1
        }
        table.setAccessibilityLabel(sheets.titleOfSelectedItem ?? "工作表")
        table.dataSource = self
        table.reloadData()
        // The pinned header occupies the top of the clip view at a negative offset.
        if table.numberOfRows > 0 {
            table.scrollColumnToVisible(0)
            table.scrollRowToVisible(0)
        }
        needsDisplay = true
    }

    func numberOfRows(in tableView:NSTableView) -> Int {
        group?.records.count ?? (book.groups.count + book.skipped.count)
    }

    private func value(row:Int, column:Int) -> String {
        if let group {
            let commit = group.records[row]
            switch column {
            case 0: return stamp.string(from:commit.date)
            case 1: return commit.author
            case 2: return commit.subject
            case 3: return commit.email
            default: return commit.oid
            }
        }
        guard row < book.groups.count else {
            return column == 0 ? book.skipped[row-book.groups.count] : (column == 1 ? "已跳过" : "—")
        }
        let project = book.groups[row]
        switch column {
        case 0: return project.name
        case 1: return String(project.records.count)
        case 2: return project.records.first.map { stamp.string(from:$0.date) } ?? "—"
        case 3: return book.mineOnly ? project.email ?? "—" : "所有人"
        default: return book.sheetNames[row+1]
        }
    }

    func tableView(_ tableView:NSTableView, viewFor tableColumn:NSTableColumn?, row:Int) -> NSView? {
        guard (0..<numberOfRows(in:tableView)).contains(row),
              let id = tableColumn?.identifier, let column = Int(id.rawValue) else { return nil }
        let cell = tableView.makeView(withIdentifier:id,owner:self) as? NSTableCellView ?? NSTableCellView()
        cell.identifier = id
        let label = cell.textField ?? NSTextField(labelWithString:"")
        if cell.textField == nil {
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
            cell.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:3),
                label.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-3),
                label.centerYAnchor.constraint(equalTo:cell.centerYAnchor)
            ])
        }
        label.stringValue = value(row:row,column:column)
        label.toolTip = label.stringValue
        label.lineBreakMode = .byTruncatingTail
        label.alignment = group == nil && column == 1 ? .center : .left
        label.font = column == (group == nil ? 2 : 0) || (group != nil && column == 4) ? Fonts.mono(11) : Fonts.ui(12)
        label.textColor = group == nil && column == 4 && row < book.groups.count ? Ink.accent : Ink.body
        return cell
    }

    override func draw(_ dirtyRect:NSRect) {
        Draw.rect(excel ? gridArea : textArea,NSColor(light:.white,dark:NSColor(0x1A1A1F,alpha:0.53)),12)
        if excel {
            Draw.text("工作表",box(25,87,47,28),Fonts.ui(13),Ink.body)
            let total = group.map { "\($0.records.count) 次提交" } ?? "\(book.groups.count) 个项目 · \(book.count) 次提交"
            Draw.text(total,box(302,87,bounds.width-327,28),Fonts.ui(13,.medium),Ink.body,.right)
        }
        let info = excel ? "Excel 工作簿 (.xlsx)  ·  共 \(book.sheetNames.count) 张表" : "TXT 文本 (.txt)  ·  UTF-8"
        Draw.icon(excel ? "tablecells" : "doc.text",box(26,bounds.height-45,17,17),excel ? Ink.good : Ink.muted)
        Draw.text(info,box(51,bounds.height-52,355,31),Fonts.ui(12),Ink.muted)
    }
}
