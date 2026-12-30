import AppKit
import GitCore

final class CommitRow: Surface {
    // Short commit IDs use only hexadecimal digits in two fixed monospaced fonts.
    private struct IDLabel {
        let font: NSFont
        let height: CGFloat

        init(_ size: CGFloat) {
            font = Fonts.mono(size)
            height = ceil(("0000000" as NSString).size(withAttributes: [.font: font]).height)
        }
    }
    private static let regularID = IDLabel(13)
    private static let groupedID = IDLabel(11.5)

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
            let id = grouped ? Self.groupedID : Self.regularID
            Draw.text(text, label, copied ? Fonts.ui(12) : id.font, color, .right,
                      measuredHeight: copied ? nil : id.height)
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
            self?.reset = nil
        }
        reset = undo
        DispatchQueue.main.asyncAfter(deadline: .now()+1.2, execute: undo)
    }
    func extendDay() {
        last = false
        needsDisplay = true
    }
    func discard() {
        reset?.cancel()
        reset = nil
        record = nil
        toolTip = nil
        removeFromSuperview()
    }
    func populate(_ record: Commit, time: String, first: Bool, last: Bool, showAuthor: Bool, grouped: Bool) {
        if record != self.record {
            reset?.cancel()
            reset = nil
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
        Draw.rect(tile,color.withAlphaComponent(0.11),5)
        Draw.text(tag,tile,tfont,color,.center)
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

// A contiguous run of commits shares a row height. Only the viewport needs individual slots.
private struct TimelineSection {
    var indices: Range<Int>
    let y: CGFloat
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
    var count: String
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
        var lo = 0, hi = headings.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if headings[mid].y + 39 < dirtyRect.minY { lo = mid+1 } else { hi = mid }
        }
        for head in headings[lo...] {
            if head.y >= dirtyRect.maxY { break }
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
    struct Bookmark {
        let version: Int
        let span: DateInterval?
        let expanded: Set<String>
        let origin: NSPoint
    }
    private struct LayoutKey: Equatable {
        let version: Int
        let span: DateInterval?
        let today: Date
        let zone: TimeZone
        let grouped: Bool
        let mine: Bool
    }
    private struct State: Equatable {
        let key: LayoutKey
        let count: Int
        let loading: Bool
        let hasMore: Bool
        let error: String?
    }
    let model: Workspace
    private let doc = TimelineDocument()
    private(set) lazy var scroll = NSScrollView.list(doc)
    let more = ActionButton("加载更早的提交")
    private(set) var visibleRows: [Int: CommitRow] = [:]
    private(set) var expandedProjects = Set<String>()
    var projectButtons: [ActionButton] { doc.cards.map(\.header) }
    private var sections = [TimelineSection]()
    private var state: State?
    var bookmark: Bookmark?
    private var rowsBottom: CGFloat = 0
    private var documentHeight: CGFloat = 0
    private var rowHeight: CGFloat = 40
    private var grouped: Bool { state?.key.grouped == true }
    private var showYear = false
    private var updating = false
    #if GA_VERIFY
    var slotCount: Int { sections.reduce(0) { $0 + $1.indices.count } }
    var headingCounts: [String] { doc.headings.map(\.count) }
    private(set) var indexedHistoryCount = 0
    #endif
    private static let titleHeight: CGFloat = 53
    private static let headerHeight: CGFloat = 42
    private var rowCopyTask: Task<Void, Never>?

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

    deinit {
        NotificationCenter.default.removeObserver(self)
        rowCopyTask?.cancel()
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
                rowsBottom = arrangeCards()
                documentHeight = rowsBottom + 10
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
        if let bookmark { expandedProjects = bookmark.expanded.intersection(doc.cards.lazy.map(\.path)) }
        else if let first = doc.cards.first { expandedProjects.insert(first.path) }
    }

    // Folding changes only the visible slots. Their indices always refer to the full report.
    private func arrangeCards() -> CGFloat {
        sections.removeAll(keepingCapacity: true)
        var y: CGFloat = 0
        for i in doc.cards.indices {
            let card = doc.cards[i]
            let open = expandedProjects.contains(card.path)
            card.header.setAccessibilityValue(open ? "已展开" : "已收起")
            card.header.needsDisplay = true
            doc.cards[i].y = y
            y += Self.headerHeight
            if open {
                sections.append(TimelineSection(indices:card.indices, y:y))
                y += CGFloat(card.indices.count) * rowHeight + 3
            }
            doc.cards[i].height = y - doc.cards[i].y
            y += 11
        }
        return y
    }

    private func clearLayout() {
        rowCopyTask?.cancel()
        rowCopyTask = nil
        state = nil
        visibleRows.values.forEach { $0.discard() }
        visibleRows = [:]
        doc.cards.forEach { $0.header.removeFromSuperview() }
        doc.cards = []
        expandedProjects = []
        doc.headings = []
        sections = []
        rowsBottom = 0
        documentHeight = 0
        doc.message = ""
        doc.messageY = 0
        doc.toolTip = nil
        more.isHidden = true
    }

    func reset() {
        bookmark = nil
        discardPresentation()
    }

    func suspend() {
        if bookmark == nil, let state, state.count > 0 {
            bookmark = Bookmark(version:state.key.version, span:state.key.span,
                                expanded:expandedProjects, origin:scroll.contentView.bounds.origin)
        }
        discardPresentation()
    }

    private func discardPresentation() {
        guard state != nil else { return }
        updating = true
        clearLayout()
        #if GA_VERIFY
        indexedHistoryCount = 0
        #endif
        scroll.toTop()
        needsLayout = true
        doc.needsDisplay = true
        needsDisplay = true
        updating = false
    }

    func update() {
        guard !model.readsSuspended else { return }
        guard model.snapshot != nil || model.allProjects else { reset(); return }
        let stats = model.displayStats
        let calendar = model.dates.calendar
        let span = stats ? model.statsInterval : nil
        let key = LayoutKey(version:model.contentVersion, span:span, today:calendar.startOfDay(for:Date()),
                            zone:calendar.timeZone, grouped:model.allProjects, mine:model.filteringSelf)
        // Borrow the workspace array only during this synchronous pass. Keeping a copy here
        // would force every subsequent append to copy all previously loaded commits.
        let commits = stats ? model.rangeRecords : model.history
        let loading = stats ? model.rangeLoading : (model.pageLoading || model.restoringHistory)
        let next = State(key:key, count:commits.count, loading:loading,
                         hasMore:!stats && model.hasMore, error:stats ? model.rangeFailure : model.historyFailure)
        guard next != state else { return }

        // Removing focused headers and resetting the clip view can trigger scrolling synchronously.
        updating = true
        defer { updating = false }
        // On reopening there can be an empty snapshot before loading starts.
        // Keep the position until the matching page is published and laid out.
        let finishedEmpty = state?.loading == true && !next.loading && commits.isEmpty
        if let bookmark, bookmark.version != key.version || bookmark.span != span || finishedEmpty || next.error != nil {
            self.bookmark = nil
        }
        #if GA_VERIFY
        if state?.key != key { indexedHistoryCount = 0 }
        #endif
        var singleDay = false
        if let previous = state, previous.key == key, !stats, previous.count <= commits.count {
            state = next
            if previous.count != commits.count || previous.hasMore != next.hasMore {
                appendDays(commits, from:previous.count, key:key, hasMore:next.hasMore)
            }
        } else {
            let toTop = state?.key.version != key.version || state?.key.span != span || stats
            clearLayout()
            state = next
            rowHeight = grouped ? 38 : (stats ? 34 : 40)
            if let span {
                let end = span.end.addingTimeInterval(-1)
                singleDay = calendar.isDate(span.start, inSameDayAs:end)
                showYear = grouped && !calendar.isDate(span.start,equalTo:end,toGranularity:.year)
                if !grouped {
                    let title = dateCaption(span,calendar,year: !calendar.isDate(span.start,equalTo:key.today,toGranularity:.year))
                    let amount = !next.loading && next.error == nil ? "\(commits.count) 次提交" : ""
                    doc.headings.append(DateHeading(y: 0, title: title, count: amount))
                    rowsBottom = 39
                }
            }
            if grouped {
                buildCards()
                rowsBottom = arrangeCards()
            } else if singleDay {
                if !commits.isEmpty {
                    sections.append(TimelineSection(indices:commits.indices, y:rowsBottom))
                    rowsBottom += CGFloat(commits.count) * rowHeight
                }
            } else {
                appendDays(commits, from:0, key:key, hasMore:next.hasMore)
            }
            if toTop { scroll.toTop() }
            needsDisplay = true
        }
        updateFooter(next, singleDay:singleDay)
        doc.needsDisplay = true
        needsLayout = true
    }

    private func appendDays(_ commits: [Commit], from start: Int, key: LayoutKey, hasMore: Bool) {
        let calendar = model.dates.calendar
        let stats = key.span != nil
        #if GA_VERIFY
        if !stats { indexedHistoryCount += commits.count - start }
        #endif
        var index = start
        // Git can return non-monotonic dates. Extend only the adjacent run, with
        // a half-open local day (also correct on 23- and 25-hour days).
        if start > 0, let tail = sections.last {
            let day = model.dates.interval(.day, at:commits[start-1].date)
            while index < commits.count && commits[index].date >= day.start && commits[index].date < day.end {
                index += 1
            }
            if index > start {
                visibleRows[start-1]?.extendDay()
                sections[sections.count-1].indices = tail.indices.lowerBound..<index
                rowsBottom += CGFloat(index-start) * rowHeight
            }
            let extra = index == commits.count && hasMore ? "+" : ""
            doc.headings[doc.headings.count-1].count = "\(index-tail.indices.lowerBound)\(extra)"
        }
        while index < commits.count {
            let first = index
            let date = commits[first].date
            let day = model.dates.interval(.day, at:date)
            index += 1
            if stats {
                // Range records are newest first. Skip the rest of a busy day in logarithmic time.
                var end = commits.count
                while index < end {
                    let mid = (index + end) / 2
                    if commits[mid].date >= day.start { index = mid + 1 } else { end = mid }
                }
            } else {
                while index < commits.count && commits[index].date >= day.start && commits[index].date < day.end {
                    index += 1
                }
            }
            let caption: String
            if !stats && day.start == key.today { caption = "今天" }
            else if !stats && day.end == key.today { caption = "昨天" }
            else { caption = shortDay(date,calendar,year: !calendar.isDate(date,equalTo:key.today,toGranularity:.year)) }
            if stats { rowsBottom += first == 0 ? 5 : 12 }
            else if first > 0 { rowsBottom += 23 }
            let extra = stats ? " 次提交" : (index == commits.count && hasMore ? "+" : "")
            doc.headings.append(DateHeading(y:rowsBottom,title:caption,count:"\(index-first)\(extra)",compact:stats))
            rowsBottom += stats ? 30 : 39
            sections.append(TimelineSection(indices:first..<index,y:rowsBottom))
            rowsBottom += CGFloat(index-first) * rowHeight
        }
    }

    private func updateFooter(_ next: State, singleDay: Bool) {
        var y = rowsBottom
        doc.message = ""
        more.isHidden = true
        doc.toolTip = next.error
        if next.loading || next.error != nil || next.count == 0 {
            doc.messageY = y + (next.count == 0 ? 32 : 8)
            if next.loading { doc.message = "正在读取提交…" }
            else if let error = next.error { doc.message = error.oneLine }
            else if next.key.span != nil { doc.message = singleDay ? "当天没有提交" : "所选范围内没有提交" }
            else if next.key.mine { doc.message = "没有匹配当前邮箱的提交，可在右上角选择「所有人」" }
            else { doc.message = "此分支还没有提交" }
            y = doc.messageY + 44
        }
        if !next.loading && (next.hasMore || next.error != nil) {
            more.configure(next.error == nil ? "加载更早的提交" : "重试", icon: next.error == nil ? "chevron.down" : "arrow.clockwise",
                           size: 13, color: Ink.accent)
            more.isHidden = false
            y += 57
        }
        documentHeight = y+10
    }
    override func draw(_ dirtyRect: NSRect) {
        guard grouped else { return }
        Draw.text("提交记录",box(2,6,135,Self.titleHeight-6),Fonts.ui(15,.semibold))
        Draw.text("按项目分组",box(bounds.width-137,6,135,Self.titleHeight-6),Fonts.ui(12.5),Ink.muted,.right)
    }
    override func layout() {
        super.layout()
        guard !updating else { return }
        updating = true
        let top: CGFloat = grouped ? Self.titleHeight : 0
        scroll.frame = box(0,top,bounds.width,bounds.height-top)
        doc.frame = box(0,0,scroll.contentSize.width,max(documentHeight,scroll.contentSize.height))
        for card in doc.cards {
            card.header.frame = box(0,card.y,doc.bounds.width,Self.headerHeight)
        }
        more.frame = box(doc.bounds.midX-88,documentHeight-54,176,33)
        if let bookmark, let state, state.count > 0, !bounds.isEmpty {
            let clip = scroll.contentView
            clip.scroll(to: bookmark.origin)
            scroll.reflectScrolledClipView(clip)
            self.bookmark = nil
        }
        updating = false
        scrolled()
    }
    private func slots(in view: NSRect) -> [TimelineSlot] {
        var lo = 0, hi = sections.count
        while lo < hi {
            let m = (lo+hi)/2
            let section = sections[m]
            if section.y + CGFloat(section.indices.count) * rowHeight < view.minY { lo = m+1 } else { hi = m }
        }
        var slots = [TimelineSlot]()
        for section in sections[lo...] {
            if section.y > view.maxY { break }
            let range = section.indices
            let offset = max(0,Int(ceil((view.minY-section.y) / rowHeight))-1)
            var i = range.lowerBound + offset
            var y = section.y + CGFloat(offset) * rowHeight
            while i < range.upperBound && y <= view.maxY {
                slots.append(TimelineSlot(index:i,y:y,first:i == range.lowerBound,last:i == range.upperBound-1))
                i += 1
                y += rowHeight
            }
        }
        return slots
    }
    @objc private func scrolled() {
        guard !updating, !bounds.isEmpty, !model.readsSuspended, let state,
              state.key.version == model.contentVersion else { return }
        let records = state.key.span != nil ? model.rangeRecords : model.history
        guard records.count == state.count else { return }
        let slots = slots(in:scroll.contentView.bounds.insetBy(dx: 0, dy: -60))
        let active = Set(slots.lazy.map(\.index))
        var pool = [CommitRow]()
        for i in visibleRows.keys.filter({ !active.contains($0) }) {
            if let row = visibleRows.removeValue(forKey:i) { pool.append(row) }
        }
        for slot in slots {
            let i = slot.index
            let row: CommitRow
            if let existing = visibleRows[i] { row = existing }
            else {
                row = pool.popLast() ?? CommitRow(frame: .zero)
                if row.superview == nil { doc.addSubview(row) }
                visibleRows[i] = row
                row.onCopy = { [weak self, weak row] commit, onlyID in
                    guard let self else { return }
                    let path = grouped ? doc.cards.first { $0.indices.contains(i) }?.path : model.path
                    rowCopyTask = model.clipboard.copyCommit(commit, path:path, onlyID:onlyID) { [weak row] in
                        row?.didCopy(commit)
                    }
                }
                let date = records[i].date, calendar = model.dates.calendar
                var time = timeOfDay(date,calendar)
                if grouped {
                    let year = showYear ? "\(calendar.component(.year,from:date))/" : ""
                    time = year + String(format:"%02d/%02d ",calendar.component(.month,from:date),
                                         calendar.component(.day,from:date)) + time
                }
                row.populate(records[i], time: time,
                             first: slot.first, last: slot.last, showAuthor: !state.key.mine, grouped: grouped)
            }
            let frame = box(0,slot.y,doc.bounds.width,rowHeight)
            if row.frame != frame { row.frame = frame }
        }
        pool.forEach { $0.discard() }
    }
}
