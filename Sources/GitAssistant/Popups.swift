import AppKit
import GitCore

final class Changes: Surface {
    let state: WorkingState
    private let scroll = NSTextView.scrollableTextView()
    private let title = NSTextField(labelWithString:"")
    init(_ state: WorkingState) {
        self.state = state
        let h = min(429,94 + CGFloat(state.changes.count)*51)
        super.init(frame:box(0,0,464,h))
        title.stringValue = "\(state.changes.count) 个文件未提交   ·   \(state.title)"
        title.font = Fonts.ui(15,.semibold)
        title.textColor = Ink.text
        title.lineBreakMode = .byTruncatingMiddle
        title.frame = box(18,16,bounds.width-36,24)
        addSubview(title)
        scroll.frame = box(14,54,bounds.width-28,h-66)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        addSubview(scroll)
        guard let text = scroll.documentView as? NSTextView else { return }
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = true
        text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width:0,height:4)
        text.setAccessibilityLabel("工作区和暂存区的改动")
        let content = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        style.paragraphSpacing = 11
        for (i,item) in state.changes.prefix(2000).enumerated() {
            let label = "\(item.label)   ·   \(item.location)\n"
            let color = item.isConflict || item.code.contains("D") ? Ink.pink : Ink.accent
            content.append(NSAttributedString(string:label,attributes:[.font:Fonts.ui(12,.medium),.foregroundColor:color]))
            let path = (item.previousPath.map { $0.oneLine+"  →  " } ?? "")+item.path.oneLine
            content.append(NSAttributedString(string:path+(i==state.changes.count-1 ? "" : "\n"),
                attributes:[.font:Fonts.mono(13),.foregroundColor:Ink.body,.paragraphStyle:style]))
        }
        if state.changes.count>2000 {
            content.append(NSAttributedString(string:"只展示前 2,000 个文件，其余可在终端运行 git status 查看。",
                attributes:[.font:Fonts.ui(13),.foregroundColor:Ink.muted]))
        }
        text.textStorage?.setAttributedString(content)
        text.scrollRangeToVisible(NSRange(location:0,length:0))
    }
    required init?(coder:NSCoder) { fatalError() }
    override func draw(_ dirtyRect:NSRect) {
        Draw.rect(bounds,Ink.panel)
        Draw.line(18,49.5,bounds.width-18,49.5)
    }
}

final class CalendarPicker: Surface {
    let picker = NSDatePicker()
    let confirm = ActionButton("查看")
    var select: (Date) -> Void = { _ in }
    init(date:Date, calendar:Calendar) {
        super.init(frame:.zero)
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.datePickerMode = .single
        picker.calendar = calendar
        picker.locale = Locale(identifier:"zh_CN")
        picker.timeZone = calendar.timeZone
        picker.maxDate = Date()
        picker.dateValue = min(date,Date())
        picker.drawsBackground = false
        picker.sizeToFit()
        let w = max(228,picker.frame.width+30)
        frame = box(0,0,w,picker.frame.height+72)
        picker.frame.origin = NSPoint(x:(w-picker.frame.width)/2,y:11)
        addSubview(picker)
        confirm.configure("查看",style:.primary,size:13)
        confirm.frame = box(15,bounds.height-46,w-30,32)
        confirm.handler = { [weak self] in
            guard let self else { return }
            select(picker.dateValue)
        }
        addSubview(confirm)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func draw(_ dirtyRect:NSRect) { Draw.rect(bounds,Ink.panel) }
}
