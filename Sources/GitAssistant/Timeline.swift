import AppKit
import GitCore

final class CommitRow: Surface {
    let copy = ActionButton("复制提交 ID 和提交信息")
    private(set) var record: Commit?
    private var time = ""
    private var timeWidth: CGFloat = 73
    private var first = false
    private var last = false
    private var grouped = false
    private var showAuthor = false
    private var copied = false
    private var reset: DispatchWorkItem?
    var onCopy: (Commit, Bool) -> Void = { _,_ in }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(copy)
        copy.toolTip = "复制完整提交 ID 和提交信息，按住 ⌥ 只复制 ID"
        copy.renderer = { [weak self] r, hot in
            guard let self, let commit = self.record else { return }
            let text = copied ? "已复制" : String(commit.oid.prefix(7))
            let color = copied ? Ink.good : (hot ? Ink.accent : (grouped ? Ink.muted : Ink.body))
            let label = grouped ? r : box(5,0,r.width-29,r.height)
            Draw.text(text, label, copied ? Fonts.ui(12) : Fonts.mono(grouped ? 11.5 : 13), color, .right)
            if !grouped || hot || copied {
                let x: CGFloat = grouped ? 1 : r.width-20
                Draw.icon(copied ? "checkmark" : "doc.on.doc", box(x,r.midY-7,14,14), color)
            }
        }
        copy.handler = { [weak self] in
            self?.copyRecord(onlyID: NSApp.currentEvent?.modifierFlags.contains(.option) == true)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }
    func copyRecord(onlyID: Bool) {
        if let record { onCopy(record, onlyID) }
    }
    func didCopy(_ commit: Commit) {
        guard record == commit else { return }
        reset?.cancel()
        copied = true
        copy.needsDisplay = true
        let undo = DispatchWorkItem { [weak self] in
            self?.copied = false
            self?.copy.needsDisplay = true
        }
        reset = undo
        DispatchQueue.main.asyncAfter(deadline: .now()+1.2, execute: undo)
    }
    func populate(_ record: Commit, time: String, first: Bool, last: Bool, showAuthor: Bool, grouped: Bool) {
        if record != self.record {
            reset?.cancel()
            copied = false
        }
        self.record = record
        self.time = time
        self.grouped = grouped
        timeWidth = grouped ? (time.count > 11 ? 120 : 85) : 73
        needsLayout = true
        self.first = first
        self.last = last
        self.showAuthor = showAuthor
        toolTip = "\(record.subject)\n\(record.author) <\(record.email)>\n\(record.oid)"
        setAccessibilityLabel("\(time)，\(record.author)，\(record.subject)")
        copy.setLabel("复制提交 \(record.oid.prefix(7)) 的完整 ID 和信息，按住 Option 只复制 ID")
        copy.needsDisplay = true
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        let width: CGFloat = grouped ? 70 : 94
        let right = bounds.width - timeWidth - (grouped ? 27 : 44)
        copy.frame = box(right-width,bounds.midY-14,width,28)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let record else { return }
        let b = bounds, y = b.midY
        if grouped {
            Draw.line(15,0.5,b.width-16,0.5)
        } else {
            if !first { Draw.line(11.5,0,11.5,y,color: Ink.muted) }
            if !last { Draw.line(11.5,y,11.5,b.height,color: Ink.muted) }
            Draw.dot(11.5, y, 4.6, Ink.canvas, ring: Ink.body, width: 1.5)
            Draw.line(32,b.height-0.5,b.width,b.height-0.5)
        }
        let tag = record.kind
        let color = Ink.category(tag)
        let tfont = Fonts.ui(11.5,.medium)
        let tw = max(grouped ? 42 : 53, Draw.width(tag,tfont)+13)
        let tile = box(grouped ? 15 : 39,y-9.5,tw,19)
        Draw.rect(tile,color.withAlphaComponent(0.15),5)
        Draw.text(tag,tile,tfont,color.blended(withFraction: 0.28, of: .white) ?? color,.center)
        let authorWidth: CGFloat = showAuthor ? min(128,max(76,b.width*0.145)) : 0
        let start = grouped ? tile.maxX+11 : max(119,tile.maxX+10)
        Draw.text(record.title.oneLine,box(start,0,copy.frame.minX-start-6-authorWidth,b.height),Fonts.ui(grouped ? 13 : 14))
        if showAuthor {
            Draw.text(record.author.oneLine,box(copy.frame.minX-4-authorWidth,0,authorWidth-8,b.height),Fonts.ui(12),Ink.muted,.right)
        }
        Draw.text(time,box(b.width-timeWidth-(grouped ? 16 : 7),0,timeWidth,b.height),
                  Fonts.ui(grouped ? 12 : 13),grouped ? Ink.muted : Ink.body,.right)
    }
}

private struct TimelineSlot {
    let index: Int
    let y: CGFloat
    let first: Bool
    let last: Bool
}

private struct ProjectCard {
    let path: String
    let indices: Range<Int>
    let header: ActionButton
    var y: CGFloat = 0
    var height: CGFloat = 0
}

private struct DateHeading {
    let y: CGFloat
    let title: String
    let count: String
    var compact = false
}

private final class TimelineDocument: Surface {
    var headings = [DateHeading]()
    var cards = [ProjectCard]()
    var message = ""
    var messageY: CGFloat = 0
    override func draw(_ dirtyRect: NSRect) {
        for card in cards where card.y+card.height >= dirtyRect.minY && card.y < dirtyRect.maxY {
            Draw.rect(box(0,card.y,bounds.width,card.height),Ink.panel,13,stroke:Ink.border)
        }
        for head in headings where head.y+39 >= dirtyRect.minY && head.y < dirtyRect.maxY {
            if head.compact {
                let font = Fonts.ui(13,.semibold)
                let w = min(bounds.width-160,Draw.width(head.title,font)+1)
                Draw.text(head.title,box(1,head.y,w,30),font,Ink.body)
                Draw.text(head.count,box(w+11,head.y,145,30),Fonts.ui(12),Ink.muted)
                continue
            }
            let f = Fonts.ui(17,.semibold)
            let w = Draw.width(head.title,f)+1
            Draw.text(head.title,box(1,head.y,w,34),f)
            Draw.text(head.count,box(w+13,head.y+1,145,34),Fonts.ui(13,.medium),Ink.muted)
            Draw.line(1,head.y+38.5,bounds.width,head.y+38.5,color: Ink.border)
        }
        if !message.isEmpty {
            Draw.text(message,box(14,messageY,bounds.width-28,36),Fonts.ui(13),Ink.muted,.center)
        }
    }
}

/// Only materialize views near the viewport. A long history retains data, not a
/// stack of thousands of NSViews, tracking areas or accessibility elements.
final class Timeline: Surface {
    let model: Workspace
    private let doc = TimelineDocument()
    private(set) lazy var scroll = NSScrollView.list(doc)
    let more = ActionButton("加载更早的提交")
    private(set) var visibleRows: [Int: CommitRow] = [:]
    private(set) var expandedProjects = Set<String>()
    var projectButtons: [ActionButton] { doc.cards.map(\.header) }
    private var slots = [TimelineSlot]()
    private var records = [Commit]()
    private var documentHeight: CGFloat = 0
    private var version = -1
    private var lastKey = ""
    private var rowHeight: CGFloat = 40
    private var presentingStats = false
    private var grouped = false
    private var showYear = false
    private var updating = false
    private static let titleHeight: CGFloat = 53
    private static let headerHeight: CGFloat = 42
    private var copyTask: Task<Void, Never>?
    var copyToClipboard: (String) -> Bool = { id in
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(id, forType: .string)
    }

    init(_ model: Workspace) {
        self.model = model
        super.init(frame: .zero)
        addSubview(scroll)
        doc.addSubview(more)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        more.handler = { [weak self] in
            guard let self else { return }
            if self.model.displayStats || self.model.historyFailure != nil { self.model.refresh(all: false, force: true) }
            else { self.model.loadPage() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func copyCommit(_ commit: Commit, index: Int, row: CommitRow?, onlyID: Bool) {
        copyTask?.cancel()
        if onlyID {
            if copyToClipboard(commit.oid) { row?.didCopy(commit) }
            return
        }
        let path = grouped ? doc.cards.first { $0.indices.contains(index) }?.path : model.path
        let changeCount = NSPasteboard.general.changeCount
        copyTask = Task { [weak self, weak row] in
            var text = commit.oid + (commit.subject.isEmpty ? "" : "\n" + commit.subject)
            if let path, let full = try? await Worker.run({
                try Repository.reopen(path).clipboardText(oid: commit.oid)
            }) { text = full }
            guard !Task.isCancelled, NSPasteboard.general.changeCount == changeCount else { return }
            if self?.copyToClipboard(text) == true { row?.didCopy(commit) }
        }
    }

    private func buildCards() {
        let tiles = Dictionary(uniqueKeysWithValues: model.library.paths.enumerated().map { ($0.element, $0.offset) })
        var offset = 0
        for group in model.projectGroups where !group.records.isEmpty {
            let name = group.name, path = group.path, count = "\(group.records.count) 次提交"
            let tile = tiles[path] ?? 0
            let button = ActionButton("\(name)，\(count)")
            button.toolTip = path
            button.hoverRadius = 13
            button.handler = { [weak self] in
                guard let self else { return }
                if !expandedProjects.insert(path).inserted { expandedProjects.remove(path) }
                documentHeight = arrangeCards() + 10
                doc.needsDisplay = true
                needsLayout = true
            }
            button.renderer = { [weak self] r,_ in
                let open = self?.expandedProjects.contains(path) == true
                Draw.projectIcon(name,index:tile,in:box(15,r.midY-10.5,21,21))
                Draw.text(name,box(45,0,r.width-177,r.height),Fonts.ui(14,.semibold))
                Draw.text(count,box(r.width-125,0,87,r.height),Fonts.ui(12.5),Ink.muted,.right)
                Draw.icon(open ? "chevron.down" : "chevron.right",box(r.width-29,r.midY-7,14,14),Ink.muted)
            }
            doc.addSubview(button)
            let indices = offset..<(offset + group.records.count)
            doc.cards.append(ProjectCard(path:path,indices:indices,header:button))
            offset = indices.upperBound
        }
        if let first = doc.cards.first { expandedProjects.insert(first.path) }
    }

    // Folding changes only the visible slots. Their indices always refer to the full report.
    private func arrangeCards() -> CGFloat {
        slots.removeAll(keepingCapacity: true)
        var y: CGFloat = 0
        for i in doc.cards.indices {
            let card = doc.cards[i]
            let open = expandedProjects.contains(card.path)
            card.header.setAccessibilityValue(open ? "已展开" : "已收起")
            card.header.needsDisplay = true
            doc.cards[i].y = y
            y += Self.headerHeight
            if open {
                for index in card.indices {
                    slots.append(TimelineSlot(index:index,y:y,first:index == card.indices.lowerBound,
                                              last:index == card.indices.upperBound-1))
                    y += rowHeight
                }
                y += 3
            }
            doc.cards[i].height = y - doc.cards[i].y
            y += 11
        }
        return y
    }

    func update() {
        let stats = model.displayStats
        let calendar = model.dates.calendar
        let now = calendar.startOfDay(for: Date())
        let span = model.statsInterval
        let singleDay = calendar.isDate(span.start,inSameDayAs:span.end.addingTimeInterval(-1))
        let commits = stats ? model.rangeRecords : model.history
        let error = stats ? model.rangeFailure : model.historyFailure
        let loading = stats ? model.rangeLoading : model.pageLoading
        let hasMore = !stats && model.hasMore
        let key = "\(model.contentVersion)-\(stats)-\(span)-\(now)-\(calendar.timeZone.identifier)-\(commits.count)-\(loading)-\(hasMore)-\(error ?? "")-\(model.filteringSelf)"
        guard key != lastKey else { return }
        // Removing focused headers and resetting the clip view can trigger scrolling synchronously.
        updating = true
        defer { updating = false }
        let reset = version != model.contentVersion || presentingStats != stats || stats
        lastKey = key
        presentingStats = stats
        grouped = model.allProjects
        showYear = grouped && !calendar.isDate(span.start,equalTo:span.end.addingTimeInterval(-1),toGranularity:.year)
        version = model.contentVersion
        records = commits
        rowHeight = grouped ? 38 : (stats ? 34 : 40)
        doc.cards.forEach { $0.header.removeFromSuperview() }
        doc.cards.removeAll(keepingCapacity: true)
        expandedProjects.removeAll(keepingCapacity: true)
        doc.headings = []
        slots.removeAll(keepingCapacity: true)
        var y: CGFloat = 0
        var index = 0
        if stats && !grouped {
            let title = dateCaption(span,calendar,year: !calendar.isDate(span.start,equalTo:now,toGranularity:.year))
            let amount = !loading && error == nil ? "\(commits.count) 次提交" : ""
            doc.headings.append(DateHeading(y: 0, title: title, count: amount))
            y = 39
        }
        if grouped {
            buildCards()
            y = arrangeCards()
        } else if stats && singleDay {
            for i in commits.indices {
                slots.append(TimelineSlot(index:i,y: y, first: i == 0, last: i == commits.count-1))
                y += rowHeight
            }
        } else {
            while index < commits.count {
                let start = index
                let date = commits[start].date
                let dayStart = calendar.startOfDay(for: date)
                index += 1
                // Range records are sorted by commit time. History can follow a different Git order.
                while index < commits.count &&
                        (stats ? commits[index].date >= dayStart : calendar.isDate(date, inSameDayAs: commits[index].date)) {
                    index += 1
                }
                let caption: String
                if stats { caption = shortDay(date,calendar,year: !calendar.isDate(date,equalTo: now,toGranularity: .year)) }
                else if dayStart == now { caption = "今天" }
                else if calendar.isDateInYesterday(date) { caption = "昨天" }
                else { caption = shortDay(date,calendar,year: !calendar.isDate(date,equalTo: now,toGranularity: .year)) }
                if stats { y += start == 0 ? 5 : 12 }
                else if start > 0 { y += 23 }
                let extra = stats ? " 次提交" : (index == commits.count && hasMore ? "+" : "")
                doc.headings.append(DateHeading(y: y,title: caption,count: "\(index-start)\(extra)",compact:stats))
                y += stats ? 30 : 39
                for i in start..<index {
                    slots.append(TimelineSlot(index:i,y: y, first: i == start, last: i == index-1))
                    y += rowHeight
                }
            }
        }
        doc.message = ""
        more.isHidden = true
        doc.toolTip = error
        if loading || error != nil || commits.isEmpty {
            doc.messageY = y + (commits.isEmpty ? 32 : 8)
            if loading { doc.message = "正在读取提交…" }
            else if let error { doc.message = error.oneLine }
            else if stats { doc.message = singleDay ? "当天没有提交" : "所选范围内没有提交" }
            else if model.filteringSelf { doc.message = "没有匹配当前邮箱的提交，可在右上角选择「所有人」" }
            else { doc.message = "此分支还没有提交" }
            y = doc.messageY + 44
        }
        if !loading && (hasMore || error != nil) {
            more.configure(error == nil ? "加载更早的提交" : "重试", icon: error == nil ? "chevron.down" : "arrow.clockwise",
                           size: 13, color: Ink.accent)
            more.isHidden = false
            y += 57
        }
        documentHeight = y+10
        visibleRows.values.forEach { $0.removeFromSuperview() }
        visibleRows.removeAll(keepingCapacity: true)
        doc.needsDisplay = true
        if reset { scroll.toTop() }
        needsDisplay = true
        needsLayout = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard grouped else { return }
        Draw.text("提交记录",box(2,6,135,Self.titleHeight-6),Fonts.ui(15,.semibold))
        Draw.text("按项目分组",box(bounds.width-137,6,135,Self.titleHeight-6),Fonts.ui(12.5),Ink.muted,.right)
    }
    override func layout() {
        super.layout()
        updating = true
        let top: CGFloat = grouped ? Self.titleHeight : 0
        scroll.frame = box(0,top,bounds.width,bounds.height-top)
        doc.frame = box(0,0,scroll.contentSize.width,max(documentHeight,scroll.contentSize.height))
        for card in doc.cards {
            card.header.frame = box(0,card.y,doc.bounds.width,Self.headerHeight)
        }
        more.frame = box(doc.bounds.midX-88,documentHeight-54,176,33)
        updating = false
        scrolled()
    }
    @objc private func scrolled() {
        guard !updating, !bounds.isEmpty else { return }
        let view = scroll.contentView.bounds.insetBy(dx: 0, dy: -60)
        var lo = 0, hi = slots.count
        while lo < hi {
            let m = (lo+hi)/2
            if slots[m].y + rowHeight < view.minY { lo = m+1 } else { hi = m }
        }
        var end = lo
        while end < slots.count && slots[end].y <= view.maxY { end += 1 }
        let active = Set(slots[lo..<end].map(\.index))
        var pool = [CommitRow]()
        for (i,row) in visibleRows where !active.contains(i) {
            visibleRows.removeValue(forKey: i)
            pool.append(row)
        }
        for slot in slots[lo..<end] {
            let i = slot.index
            let row: CommitRow
            if let existing = visibleRows[i] { row = existing }
            else {
                row = pool.popLast() ?? CommitRow(frame: .zero)
                if row.superview == nil { doc.addSubview(row) }
                visibleRows[i] = row
                row.onCopy = { [weak self, weak row] commit, onlyID in
                    self?.copyCommit(commit, index: i, row: row, onlyID: onlyID)
                }
                let date = records[i].date, calendar = model.dates.calendar
                var time = timeOfDay(date,calendar)
                if grouped {
                    let year = showYear ? "\(calendar.component(.year,from:date))/" : ""
                    time = year + String(format:"%02d/%02d ",calendar.component(.month,from:date),
                                         calendar.component(.day,from:date)) + time
                }
                row.populate(records[i], time: time,
                             first: slot.first, last: slot.last, showAuthor: !model.filteringSelf, grouped: grouped)
            }
            row.frame = box(0,slot.y,doc.bounds.width,rowHeight)
        }
        pool.forEach { $0.removeFromSuperview() }
    }
}
