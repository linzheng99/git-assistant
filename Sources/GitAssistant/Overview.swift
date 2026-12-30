import AppKit
import GitCore

final class Overview: Surface {
    private let model: Workspace
    private(set) var cards = [ActionButton]()
    private var data: [ActivitySummary]?
    init(_ model: Workspace) {
        self.model = model
        super.init(frame: .zero)
        for period in Period.allCases {
            let card = ActionButton(period.currentName+"提交") { [weak model] in
                model?.showStatistics(true, period: period)
            }
            card.renderer = { [weak self] r, _ in self?.paint(period,r) }
            addSubview(card)
            cards.append(card)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    func update() {
        data = model.activity?.overview(on: Date(), dates: model.dates)
        for (i,card) in cards.enumerated() {
            let title = Period.allCases[i].currentName+"提交"
            let count = data.map { "\($0[i].total) 次" } ?? (model.activityFailure == nil ? "统计中" : "读取失败")
            card.setLabel(title+" "+count)
            card.toolTip = model.activityFailure ?? "查看\(title)统计"
            card.needsDisplay = true
        }
    }
    override func layout() {
        super.layout()
        let w = bounds.width/3
        for (i,card) in cards.enumerated() {
            let x = (w*CGFloat(i)).rounded()
            card.frame = box(x+2,2,(w*CGFloat(i+1)).rounded()-x-4,bounds.height-4)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        Draw.rect(bounds,Ink.surface,13,stroke: Ink.border)
        for i in 1...2 {
            let x = (bounds.width*CGFloat(i)/3).rounded()+0.5
            Draw.line(x,14,x,bounds.height-14,color: Ink.border)
        }
    }
    private func paint(_ period: Period, _ b: NSRect) {
        let pad = min(20,round(b.width*0.073))
        Draw.text(period.currentName+"提交",box(pad,8,b.width-2*pad,23),Fonts.ui(13,.medium),Ink.body)
        guard let values = data?[period.rawValue] else {
            Draw.text(model.activityFailure == nil ? "—" : "无法统计",box(pad,33,b.width-2*pad,40),
                      Fonts.ui(model.activityFailure == nil ? 22 : 14,.semibold),Ink.muted)
            return
        }
        let string = "\(values.total)"
        let font = Fonts.ui(string.count > 5 ? 23 : 30,.semibold)
        let width = Draw.width(string,font) + 2
        Draw.text(string,box(pad,31,width,45),font)
        let x = max(pad+width+12,b.width*0.34)
        let r = box(x,42,b.width-x-pad,26)
        let now = Date()
        let count: Int
        if period == .day {
            let span = model.dates.interval(.day,at:now)
            count = Int(now.timeIntervalSince(span.start) / 3600)+1
        } else { count = values.days.prefix(while: { $0 <= now }).count }
        spark(Array(values.series.prefix(count)),in:r)
    }
    private func spark(_ series: [Int], in r: NSRect) {
        guard r.width >= 26, !series.isEmpty else { return }
        let values = series.count == 1 ? [0,series[0]] : series
        let peak = CGFloat(max(1,values.max() ?? 0))
        let path = NSBezierPath()
        var previous = NSPoint(x:0,y:0)
        for (i,value) in values.enumerated() {
            let pt = NSPoint(x: r.minX + CGFloat(i)*r.width/CGFloat(values.count-1),
                             y: r.maxY - 2 - (r.height-4)*CGFloat(value)/peak)
            if i == 0 { path.move(to:pt) }
            else {
                let half = (previous.x+pt.x)/2
                path.curve(to:pt,controlPoint1:NSPoint(x:half,y:previous.y),controlPoint2:NSPoint(x:half,y:pt.y))
            }
            previous = pt
        }
        if let fill = path.copy() as? NSBezierPath {
            fill.line(to:NSPoint(x:r.maxX,y:r.maxY+3))
            fill.line(to:NSPoint(x:r.minX,y:r.maxY+3))
            fill.close()
            NSGradient(starting:Ink.strong.withAlphaComponent(0.39),ending:Ink.strong.withAlphaComponent(0.01))?.draw(in:fill,angle:90)
        }
        Ink.accent.setStroke()
        path.lineWidth = 1.8
        path.lineCapStyle = .round
        path.stroke()
    }
}

final class PeriodPicker: Surface {
    let model: Workspace
    let marker = Marker()
    private(set) var segments = [ActionButton]()
    let previous = ActionButton("上一期")
    let next = ActionButton("下一期")
    let dateButton = ActionButton("选择日期")
    let today = ActionButton("今天")
    var pickDate: () -> Void = {}
    var pickRange: () -> Void = {}
    let custom = ActionButton("自选日期范围")
    private let dateFont = Fonts.ui(14,.medium)
    private var selection: Int { model.customRange == nil ? model.period.rawValue : segments.count-1 }
    private var current: Int?
    private var tabs: NSRect {
        // A range spanning two calendar years needs room for both year numbers.
        let width = min(243,max(180,bounds.width-Draw.width(caption(),dateFont)-150))
        return box(0,round(bounds.midY-14.5),width,29)
    }
    init(_ model: Workspace) {
        self.model = model
        super.init(frame: .zero)
        marker.fill = NSColor(light:0xFFFFFF,dark:0x67676C)
        marker.radius = 7
        addSubview(marker)
        for p in Period.allCases {
            let segment = ActionButton("按\(p.name)统计") { [weak model] in model?.choosePeriod(p) }
            segment.renderer = { r, _ in Draw.text(p.name,r,Fonts.ui(13,.medium),Ink.text,.center) }
            segments.append(segment)
            addSubview(segment)
        }
        custom.handler = { [weak self] in self?.pickRange() }
        custom.renderer = { r, _ in Draw.text("自选",r,Fonts.ui(13,.medium),Ink.text,.center) }
        segments.append(custom)
        addSubview(custom)
        previous.symbol("chevron.left", size: 14)
        next.symbol("chevron.right", size: 14)
        previous.handler = { [weak self] in self?.move(-1) }
        next.handler = { [weak self] in self?.move(1) }
        dateButton.handler = { [weak self] in
            guard let self else { return }
            if model.customRange != nil { pickRange() } else { pickDate() }
        }
        today.handler = { [weak model] in
            guard let model else { return }
            model.jump(to: Date(), period: model.customRange == nil ? model.period : .day)
        }
        [previous,next,dateButton,today].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    private func move(_ step: Int) {
        guard let range = model.customRange else { model.move(step); return }
        let calendar = model.dates.calendar
        let last = calendar.startOfDay(for:range.end.addingTimeInterval(-1))
        let today = calendar.startOfDay(for:Date())
        guard let days = calendar.dateComponents([.day],from:range.start,to:range.end).day,
              let remaining = calendar.dateComponents([.day],from:last,to:today).day else { return }
        let offset = min(step*days,remaining)
        guard let start = calendar.date(byAdding:.day,value:offset,to:range.start),
              let end = calendar.date(byAdding:.day,value:offset,to:last) else { return }
        model.chooseRange(from:start,through:end)
    }
    private func caption() -> String {
        let calendar = model.dates.calendar
        let date = model.selectedDate
        if let range = model.customRange { return dateCaption(range,calendar) }
        switch model.period {
        case .day: return shortDay(date,calendar,year:true)
        case .week: return dateCaption(model.statsInterval,calendar)
        case .month: return "\(calendar.component(.year,from:date))年\(calendar.component(.month,from:date))月"
        }
    }
    func update() {
        let p = model.period
        let isCustom = model.customRange != nil
        let index = selection
        for (i,segment) in segments.enumerated() {
            segment.setAccessibilityValue(i == index ? "已选中" : "")
            segment.needsDisplay = true
        }
        let title = caption()
        let action = isCustom ? "修改日期范围" : "选择日期"
        dateButton.setLabel("\(action)，\(title)")
        dateButton.toolTip = "\(action) · \(title)"
        let font = dateFont
        dateButton.renderer = { r,_ in
            Draw.icon("calendar",box(4,r.midY-8,16,16),Ink.muted)
            Draw.text(title,box(27,0,r.width-30,r.height),font,Ink.text,.center)
        }
        dateButton.needsDisplay = true
        next.isEnabled = model.statsInterval.end <= Date()
        let reset = isCustom || p == .day ? "今天" : p.currentName
        today.configure(reset,size:13,color:Ink.accent)
        previous.setLabel(isCustom ? "上一区间" : "上一\(p.name)")
        next.setLabel(isCustom ? "下一区间" : "下一\(p.name)")
        needsLayout = true
        needsDisplay = true
    }
    override func layout() {
        super.layout()
        let area = tabs.insetBy(dx:2,dy:2)
        let step = area.width/CGFloat(segments.count)
        for (i,v) in segments.enumerated() {
            let left = round(CGFloat(i)*step), right = round(CGFloat(i+1)*step)
            v.frame = box(area.minX+left,area.minY,right-left,area.height)
        }
        let index = selection
        marker.place(segments[index].frame,animate: current != nil && current != index && !isHidden)
        current = index
        let y = round(bounds.midY)-15
        let width = min(bounds.width-area.maxX-113,Draw.width(caption(),dateFont)+32)
        next.frame = box(bounds.width-24,y,24,30)
        dateButton.frame = box(next.frame.minX-width-6,y,width,30)
        previous.frame = box(dateButton.frame.minX-30,y,24,30)
        today.frame = box(previous.frame.minX-48,y,42,30)
    }
    override func draw(_ dirtyRect: NSRect) {
        let r = tabs
        Draw.rect(r,Ink.overlay.withAlphaComponent(0.075),9,stroke:Ink.overlay.withAlphaComponent(0.06),width:0.6)
        let step = (r.width-4)/CGFloat(segments.count)
        let index = selection
        for i in 1..<segments.count where index != i && index != i-1 {
            let x = round(2+step*CGFloat(i))+0.5
            Draw.line(x,r.midY-6.5,x,r.midY+6.5,color:Ink.overlay.withAlphaComponent(0.125))
        }
    }
}
