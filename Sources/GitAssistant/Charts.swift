import AppKit
import GitCore

/// Built once alongside the range records, without retaining their commit messages.
struct RangeSummary: Sendable {
    let index: Activity?
    fileprivate let total: Int
    fileprivate let hours: [Int]
    fileprivate let entries: [(String, Int)]

    init() {
        index = nil
        total = 0
        hours = Array(repeating: 0, count: 8)
        entries = []
    }

    init(records: [Commit], interval: DateInterval, calendar: Calendar, needsIndex: Bool) {
        let days = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 1
        var hours = Array(repeating: 0, count: 8)
        var counts = [String: Int]()
        var seconds = [Int64]()
        if needsIndex { seconds.reserveCapacity(records.count) }
        for record in records {
            counts[record.kind, default: 0] += 1
            if days <= 1 { hours[calendar.component(.hour, from: record.date) / 3] += 1 }
            if needsIndex { seconds.append(Int64(record.date.timeIntervalSince1970)) }
        }
        index = needsIndex ? Activity(seconds: seconds) : nil
        total = records.count
        self.hours = hours

        let order = ["feat","fix","refactor","style","docs","test","perf","chore","ci","build","revert","merge","其他"]
        var sorted = order.compactMap { kind in counts[kind].map { (kind,$0) } }.sorted { $0.1 > $1.1 }
        if sorted.count > 6 {
            let rest = sorted.dropFirst(5).reduce(0) { $0+$1.1 }
            sorted = Array(sorted.prefix(5)) + [("其余",rest)]
        }
        entries = sorted
    }
}

final class Charts: Surface {
    struct Bookmark {
        fileprivate let period: Period?
        fileprivate let showingAlternate: Bool
    }

    private struct Column {
        let label: String
        let title: String
        let count: Int
        var date: Date?
    }

    let model: Workspace
    let toggleStyle = ActionButton("切换图表")
    private(set) var showingAlternate = false
    private(set) var summary: ActivitySummary?
    private var period: Period?
    private var columns = [Column]()
    private var buttons = [ActionButton]()
    var days: [ActionButton] { period == .week || period == .month ? buttons : [] }
    var counts: [Int] { columns.map(\.count) }
    private var entries = [(String,Int)]()
    private var average = ""
    private var selectedIndex = 0
    private var firstWeekday = 0
    private var weeks = 5
    private var unit = 1
    private var peak = 1
    private let weekdays = ["周一","周二","周三","周四","周五","周六","周日"]
    private var monthAside: CGFloat { min(230, max(154, (bounds.width*0.245).rounded())) }
    private var compact: Bool { bounds.height < 195 }
    private var plot: NSRect {
        let right = max(46,Draw.width("\(3*unit)",Fonts.ui(11))+32)
        let top: CGFloat = compact ? 62 : 74
        return box(20,top,bounds.width-20-right,bounds.height-top-(compact ? 33 : 38))
    }
    private var dense: Bool { columns.count > 13 }
    private var usesRecords: Bool { period == .day || period == nil }
    private var message: String? {
        if usesRecords { return model.rangeFailure ?? (model.rangeLoading ? "正在读取提交…" : nil) }
        return summary == nil ? model.activityFailure ?? "正在统计提交…" : nil
    }

    init(_ model: Workspace) {
        self.model = model
        super.init(frame:.zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        toggleStyle.handler = { [weak self] in
            guard let self else { return }
            showingAlternate.toggle()
            update()
        }
        addSubview(toggleStyle)
    }
    required init?(coder:NSCoder) { fatalError() }

    var bookmark: Bookmark {
        get { Bookmark(period:period, showingAlternate:showingAlternate) }
        set {
            period = newValue.period
            showingAlternate = newValue.showingAlternate
        }
    }

    func update() {
        let selection = model.customRange == nil ? model.period : nil
        if period != selection { showingAlternate = false }
        period = selection
        summary = selection.flatMap { model.activity?.summary($0,on:model.selectedDate,dates:model.dates) }
        let calendar = model.dates.calendar
        if let summary, period == .month, let start = summary.days.first {
            selectedIndex = summary.days.firstIndex { calendar.isDate($0,inSameDayAs:model.selectedDate) } ?? 0
            firstWeekday = (calendar.component(.weekday,from:start)+5)%7
            weeks = max(4,(firstWeekday+summary.days.count+6)/7)
        }
        entries = usesRecords && message == nil ? model.rangeSummary.entries : []
        columns = message == nil ? makeColumns() : []
        peak = max(1,counts.max() ?? 0)
        unit = (peak+2)/3
        toolTip = usesRecords ? model.rangeFailure : model.activityFailure
        var label = periodTitle+" \(counts.reduce(0,+)) 次"
        for (kind,count) in entries { label += "，\(kind) \(count) 次" }
        setAccessibilityLabel(message ?? label)

        toggleStyle.isHidden = period == .week || message != nil
        let title = showingAlternate ? "柱状图" : (period == .month ? "月历" : "提交类型")
        let icon = showingAlternate ? "chart.bar" : (period == .month ? "calendar" : "chart.pie")
        toggleStyle.configure(title,icon:icon,size:12,color:Ink.accent)
        toggleStyle.toolTip = "切换至"+title
        updateButtons()
        needsLayout = true
        needsDisplay = true
    }

    private func makeColumns() -> [Column] {
        let span = model.statsInterval
        let calendar = model.dates.calendar
        let duration = calendar.dateComponents([.day],from:span.start,to:span.end).day ?? 1
        if duration <= 1 {
            average = "每 3 小时"
            return model.rangeSummary.hours.enumerated().map { i, count in
                let label = String(format:"%02d:00",i*3)
                return Column(label:label,title:label+String(format:" – %02d:00",i*3+3),count:count)
            }
        }

        let tomorrow = model.dates.interval(.day,at:Date()).end
        let elapsed = calendar.dateComponents([.day],from:span.start,to:min(span.end,tomorrow)).day ?? duration
        let total = summary?.total ?? model.rangeSummary.total
        let mean = (Double(total)*10/Double(max(1,elapsed))).rounded()/10
        average = "日均 "+(mean == floor(mean) ? "\(Int(mean))" : "\(mean)")+" 次"
        func label(_ date: Date) -> String {
            String(format:"%02d/%02d",calendar.component(.month,from:date),calendar.component(.day,from:date))
        }
        if let summary {
            return summary.days.enumerated().map { i, date in
                Column(label:period == .week ? weekdays[i] : label(date),title:shortDay(date,calendar),
                       count:summary.counts[i],date:date)
            }
        }

        // Limit long custom ranges to 31 bars, using calendar boundaries even across DST changes.
        let index = model.activity ?? model.rangeSummary.index
        let step = (duration+30)/31
        return stride(from:0,to:duration,by:step).compactMap { offset in
            guard let start = calendar.date(byAdding:.day,value:offset,to:span.start),
                  let end = calendar.date(byAdding:.day,value:min(duration,offset+step),to:span.start) else { return nil }
            let range = DateInterval(start:start,end:end)
            return Column(label:label(start),title:dateCaption(range,calendar,year:false),
                          count:index?.count(in:range) ?? 0,date:start)
        }
    }

    private func updateButtons() {
        let visible = showingAlternate && usesRecords ? 0 : columns.count
        while buttons.count > visible { buttons.removeLast().removeFromSuperview() }
        while buttons.count < visible {
            let button = ActionButton("提交数量")
            button.showHover = false
            button.dimWhenDisabled = false
            let i = buttons.count
            button.renderer = { [weak self] r,hot in self?.paintColumn(i,r,hot:hot) }
            buttons.append(button)
            addSubview(button)
        }
        for (i,button) in buttons.enumerated() {
            let column = columns[i]
            let title = "\(column.title) · \(column.count) 次提交"
            let enabled = column.date.map { $0 <= Date() } ?? false
            button.isEnabled = enabled
            let description = enabled ? title+" · 查看当日提交" : title
            button.setLabel(description)
            button.toolTip = description
            button.handler = { [weak model] in
                if let date = column.date { model?.jump(to:date,period:.day) }
            }
            button.needsDisplay = true
        }
    }

    private var periodTitle: String {
        guard let period else { return "区间提交" }
        let current = model.statsInterval.contains(Date())
        return (current ? period.currentName : ["当日","当周","当月"][period.rawValue])+"提交"
    }

    override func layout() {
        super.layout()
        if showingAlternate && period == .month {
            toggleStyle.frame = box(12,compact ? 5 : 11,83,25)
            let step = (bounds.width-monthAside-26)/7
            let h = (bounds.height-48)/CGFloat(weeks)
            for (i,day) in buttons.enumerated() {
                let row = CGFloat((i+firstWeekday)/7), col = CGFloat((i+firstWeekday)%7)
                day.frame = box(monthAside+14+round(step*col),35+round(row*h),
                                round(step*(col+1))-round(step*col), round(h*(row+1))-round(h*row))
            }
        } else {
            toggleStyle.frame = box(bounds.width-110,compact ? 12 : 20,98,28)
            let area = plot
            let step = area.width/CGFloat(max(1,buttons.count))
            for (i,button) in buttons.enumerated() {
                let x = round(CGFloat(i)*step)
                button.frame = box(area.minX+x,area.minY-20,round(CGFloat(i+1)*step)-x,area.height+20)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Draw.rect(bounds,Ink.surface,13,stroke:Ink.border)
        if let message {
            Draw.text(message.oneLine,bounds.insetBy(dx:16,dy:0),Fonts.ui(13),Ink.muted,.center)
        } else if showingAlternate {
            if period == .month, let summary { monthChart(summary) }
            else { typeChart() }
        } else { barChart() }
    }

    private func barChart() {
        let total = "\(counts.reduce(0,+))"
        let font = Fonts.ui(compact ? 27 : 32,.semibold)
        let w = Draw.width(total,font)+1
        let top: CGFloat = compact ? 8 : 16
        Draw.text(total,box(20,top,w,38),font)
        Draw.text("次提交",box(26+w,top+5,75,38),Fonts.ui(14,.medium),Ink.body)
        let right = toggleStyle.isHidden ? bounds.width-20 : toggleStyle.frame.minX-8
        Draw.text(average,box(96+w,top,right-96-w,38),Fonts.ui(13),Ink.muted,.right)

        let area = plot
        let rules = NSBezierPath()
        for i in 0...3 {
            let y = floor(area.maxY-area.height*CGFloat(i)/3)-0.5
            if i == 0 {
                Draw.line(area.minX,y,area.maxX,y,color:Ink.overlay.withAlphaComponent(0.22))
            } else {
                rules.move(to:NSPoint(x:area.minX,y:y))
                rules.line(to:NSPoint(x:area.maxX,y:y))
            }
            Draw.text("\(i*unit)",box(area.maxX+4,y-9,bounds.width-area.maxX-25,18),
                      Fonts.ui(11),Ink.muted,.right)
        }
        rules.setLineDash([3,2],count:2,phase:0)
        Ink.overlay.withAlphaComponent(0.125).setStroke()
        rules.stroke()
        let step = area.width/CGFloat(max(1,columns.count))
        let interval = dense ? 5 : (step < 39 ? 2 : 1)
        for i in columns.indices where i % interval == 0 {
            let x = area.minX+(CGFloat(i)+0.5)*step
            Draw.text(columns[i].label,box(x-26,area.maxY+5,52,19),Fonts.ui(dense ? 11 : 12),Ink.muted,.center)
        }
    }

    private func paintColumn(_ i: Int, _ b: NSRect, hot: Bool) {
        guard columns.indices.contains(i) else { return }
        if showingAlternate {
            if let summary, period == .month { paintDay(i,b,summary,hot:hot) }
            return
        }
        let count = columns[i].count
        let height = count == 0 ? 1 : max(2,(b.height-20)*CGFloat(count)/CGFloat(3*unit))
        let width = dense ? round(b.width*0.65) : min(44,round(b.width*0.48))
        let bar = box(round(b.midX-width/2),b.maxY-height,width,height)
        if count > 0 {
            let radius = min(dense ? 3 : 6,height/2)
            let path = NSBezierPath(roundedRect:bar,xRadius:radius,yRadius:radius)
            path.appendRect(box(bar.minX,bar.midY,width,height/2))
            let highlight = Ink.palette.highlight
            let top = hot ? highlight.blended(withFraction:0.22,of:.white) ?? highlight : highlight
            NSGradient(starting:top,ending:hot ? Ink.palette.hover : Ink.strong)?.draw(in:path,angle:90)
        } else { Draw.rect(bar,Ink.muted.withAlphaComponent(0.72),0.5) }
        guard !dense || count > 0 else { return }
        let font = Fonts.ui(dense ? 10 : 12,.medium)
        if Draw.width("\(count)",font) <= b.width {
            Draw.text("\(count)",box(0,bar.minY-20,b.width,16),font,Ink.text,.center)
        }
    }

    private func typeChart() {
        let center = NSPoint(x:round(bounds.width*0.24),y:bounds.midY)
        let diameter = min(bounds.height-31, bounds.width*0.32, 230)
        let thickness = round(diameter*0.14)
        let radius = (diameter-thickness)/2
        let total = model.rangeSummary.total
        let end = bounds.width-25
        let start = round(bounds.width*0.48)
        func arc(_ a:CGFloat,_ b:CGFloat,_ color:NSColor) {
            let p = NSBezierPath()
            p.appendArc(withCenter:center,radius:radius,startAngle:a,endAngle:b,clockwise:false)
            p.lineWidth = thickness
            p.lineCapStyle = .butt
            color.setStroke()
            p.stroke()
        }
        arc(-90,270,Ink.button)
        Draw.text("提交类型",box(start,toggleStyle.frame.minY,end-start,28),Fonts.ui(13,.medium),Ink.body)
        let top = toggleStyle.frame.maxY+3
        if entries.isEmpty {
            let message = model.customRange == nil ? "当天没有提交" : "所选范围内没有提交"
            Draw.text(message,box(start,top,end-start,40),Fonts.ui(14),Ink.muted)
        } else {
            let row = min(40,floor((bounds.height-top-10)/CGFloat(entries.count)))
            var startAngle:CGFloat = -90
            for (i,entry) in entries.enumerated() {
                let (kind,count) = entry
                let part = CGFloat(count)/CGFloat(max(1,total))
                let stop = startAngle+part*360
                let gap = entries.count > 1 ? min(0.8,(stop-startAngle)*0.12) : 0
                let color = Ink.category(kind)
                arc(startAngle+gap,stop-gap,color)
                startAngle = stop
                let y = top+CGFloat(i)*row
                Draw.dot(start+7,y+row/2,5,color)
                Draw.text(kind,box(start+23,y,end-start-146,row),Fonts.ui(13,.medium))
                Draw.text("\(count) 次",box(end-122,y,70,row),Fonts.ui(13,.medium),Ink.text,.right)
                Draw.text("\(Int((part*100).rounded()))%",box(end-48,y,48,row),Fonts.ui(13),Ink.body,.right)
                Draw.line(start,y+row-0.5,end,y+row-0.5)
            }
        }
        let f = Fonts.ui(total >= 10000 ? 22 : total >= 1000 || compact ? 27 : 36,.semibold)
        let w = Draw.width("\(total)",f)+1
        let left = center.x-(w+24)/2
        Draw.text("\(total)",box(left,center.y-36,w,53),f)
        Draw.text("次",box(left+w+5,center.y-16,20,24),Fonts.ui(16,.medium))
        Draw.text(periodTitle,box(center.x-70,center.y+9,140,26),Fonts.ui(13,.medium),Ink.body,.center)
    }

    private func monthChart(_ summary: ActivitySummary) {
        let left:CGFloat = 20
        let amount = "\(summary.total)"
        let f = Fonts.ui(amount.count>4 ? 24 : 32,.semibold)
        let w = Draw.width(amount,f)+1
        let top: CGFloat = compact ? 35 : 48
        Draw.text(amount,box(left,top,w,40),f)
        Draw.text("次",box(left+w+7,top+14,25,25),Fonts.ui(14,.medium))
        Draw.text("活跃 \(summary.activeDays) 天",box(left,top+42,monthAside-left-2,27),Fonts.ui(13),Ink.body)
        Draw.line(monthAside+0.5,15,monthAside+0.5,bounds.height-15,color:Ink.border)
        let y = bounds.height-37
        let width = min(17, (monthAside-79)/5)
        Draw.text("少",box(left,y-4,18,width+8),Fonts.ui(11),Ink.muted)
        for i in 0..<5 {
            Draw.rect(box(left+21+CGFloat(i)*(width+4),y,width,width),heat(i),3)
        }
        Draw.text("多",box(left+24+5*(width+4),y-4,18,width+8),Fonts.ui(11),Ink.muted)
        let step = (bounds.width-monthAside-26)/7
        for i in 0..<7 {
            Draw.text(weekdays[i],box(monthAside+14+step*CGFloat(i),7,step,27),Fonts.ui(12,.medium),Ink.body,.center)
        }
    }

    private func heat(_ level:Int) -> NSColor {
        let fraction: CGFloat = [0,0.35,0.65,0.85,1][min(4,max(0,level))]
        return NSColor(light:0xEBECF1,dark:0x424247).blended(withFraction:fraction,of:Ink.strong) ?? Ink.strong
    }

    private func paintDay(_ i:Int,_ b:NSRect,_ summary: ActivitySummary,hot:Bool) {
        let current = i==selectedIndex
        let future = summary.days[i] > Date()
        let count = summary.counts[i]
        let level = count == 0 ? 0 : Int(ceil(4*CGFloat(count)/CGFloat(peak)))
        let r = b.insetBy(dx:2,dy:compact ? 1 : 2)
        Draw.rect(r,heat(level),6,stroke:current ? Ink.text : (hot ? Ink.accent : nil),width:current ? 1.5 : 1)
        let number = model.dates.calendar.component(.day,from:summary.days[i])
        let color = future ? Ink.muted.withAlphaComponent(0.74) : (level >= 3 ? .white : Ink.text)
        Draw.text("\(number)",r,Fonts.ui(compact ? 12 : 13,current ? .semibold : .medium),color,.center)
    }
}
