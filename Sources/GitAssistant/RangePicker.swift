import AppKit

final class RangePicker: DialogContent {
    override var keyViews: [NSView] { [start,end,last7,last30,dismiss,confirm] }
    let start = NSDatePicker()
    let end = NSDatePicker()
    let last7 = ActionButton("近 7 天")
    let last30 = ActionButton("近 30 天")
    let dismiss = ActionButton("取消")
    let confirm = ActionButton("查看")
    let detail = NSTextField(labelWithString:"")
    var select: (Date,Date) -> Void = { _,_ in }
    var cancel: () -> Void = {}
    private let calendar: Calendar

    init(interval:DateInterval, calendar:Calendar) {
        self.calendar = calendar
        super.init(frame:box(0,0,456,256))
        heading("自选日期范围",subtitle:"统计包含开始和结束日期当天的提交。")
        detail.font = Fonts.ui(12)
        detail.alignment = .right
        detail.frame = box(280,55,153,20)
        addSubview(detail)

        // The query ends at the next midnight. Show the last included date.
        configure(start,title:"开始日期",date:interval.start,y:114)
        configure(end,title:"结束日期",date:interval.end.addingTimeInterval(-1),y:160)
        last7.frame = box(18,204,57,31)
        last30.frame = box(74,204,67,31)
        for (preset,days) in [(last7,7),(last30,30)] {
            preset.configure("近 \(days) 天",size:13,color:Ink.accent)
            preset.handler = { [weak self] in
                guard let self else { return }
                let last = calendar.startOfDay(for:Date())
                guard let first = calendar.date(byAdding:.day,value:1-days,to:last) else { return }
                start.dateValue = first
                end.dateValue = last
                datesChanged()
            }
            addSubview(preset)
        }
        footer(dismiss,"取消",primary:false) { [weak self] in self?.cancel() }
        footer(confirm,"查看") { [weak self] in self?.applySelection() }
        datesChanged()
    }
    required init?(coder:NSCoder) { fatalError() }

    private func configure(_ picker: NSDatePicker, title: String, date: Date, y: CGFloat) {
        let today = Date()
        picker.datePickerStyle = .textField
        picker.datePickerElements = .yearMonthDay
        picker.datePickerMode = .single
        picker.presentsCalendarOverlay = true
        picker.calendar = calendar
        picker.locale = Locale(identifier:"zh_CN")
        picker.timeZone = calendar.timeZone
        picker.maxDate = today
        picker.dateValue = calendar.startOfDay(for:min(date,today))
        picker.isBezeled = false
        picker.isBordered = false
        picker.drawsBackground = false
        picker.font = Fonts.ui(13)
        picker.textColor = Ink.text
        picker.setAccessibilityLabel(title)
        picker.target = self
        picker.action = #selector(datesChanged)
        picker.isContinuous = true
        picker.sizeToFit()
        picker.frame.origin = NSPoint(x:390-picker.frame.width,y:floor(y-picker.frame.height/2))
        addSubview(picker)
        let icon = ActionButton("选择"+title)
        icon.frame = box(390,y-14,27,28)
        icon.symbol("calendar",size:14,color:Ink.text)
        icon.handler = { [weak picker] in picker?.window?.makeFirstResponder(picker) }
        addSubview(icon)
    }

    private var firstDay: Date { calendar.startOfDay(for:start.dateValue) }
    private var lastDay: Date { calendar.startOfDay(for:end.dateValue) }

    @objc private func datesChanged() {
        let days = calendar.dateComponents([.day],from:firstDay,to:lastDay).day ?? 0
        detail.textColor = days < 0 ? Ink.pink : Ink.muted
        detail.stringValue = days < 0 ? "开始日不能晚于结束日" : "共 \(days+1) 天"
        confirm.isEnabled = days >= 0
        confirm.needsDisplay = true
    }
    private func applySelection() {
        guard firstDay <= lastDay else { datesChanged(); return }
        select(firstDay,lastDay)
    }
    override func draw(_ dirtyRect:NSRect) {
        group(box(25,91,406,92))
        Draw.line(39,137.5,417,137.5,color:Self.separator)
        for (title,picker) in [("开始日期",start),("结束日期",end)] {
            let y = picker.frame.midY
            Draw.text(title,box(39,y-12,100,24),Fonts.ui(14,.medium))
            Draw.rect(box(picker.frame.minX-7,y-14.5,picker.frame.width+34,29),NSColor.white.withAlphaComponent(0.07),6)
        }
    }
}
