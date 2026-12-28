import AppKit

final class ExportPreview: DialogContent {
    let text: NSTextView
    let dismiss = ActionButton("取消")
    let confirm = ActionButton("导出")
    override var keyViews: [NSView] { [text,dismiss,confirm] }

    init(grouped:Bool, cancel:@escaping () -> Void) {
        let scroll = NSTextView.scrollableTextView()
        text = scroll.documentView as! NSTextView
        super.init(frame:box(0,0,482,464))
        heading("导出提交记录",subtitle:grouped ? "按项目分组 · TXT 文本预览" : "TXT 文本预览")
        scroll.frame = box(28,100,426,282)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = true
        text.textContainerInset = NSSize(width:6,height:2)
        text.textContainer?.widthTracksTextView = true
        text.font = Fonts.mono(12)
        text.textColor = Ink.body
        text.setAccessibilityLabel("TXT 文本预览")
        text.string = "正在准备预览…"
        addSubview(scroll)
        footer(dismiss,"取消",primary:false,action:cancel)
        footer(confirm,"导出") {}
        confirm.isEnabled = false
    }
    required init?(coder:NSCoder) { fatalError() }

    func show(_ value:String, save:@escaping () -> Void) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.lineBreakMode = .byCharWrapping
        text.textStorage?.setAttributedString(NSAttributedString(string:value,attributes:[
            .font:Fonts.mono(12), .foregroundColor:Ink.body, .paragraphStyle:style
        ]))
        text.scrollRangeToVisible(NSRange(location:0,length:0))
        confirm.handler = save
        confirm.isEnabled = true
        confirm.needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        Draw.rect(box(25,91,432,300),NSColor(0x1A1A1F,alpha:0.53),12)
    }
}
