import AppKit
import GitCore

/// The popover is drawn in its own nonactivating panel. Its list can scroll on short screens.
final class RecentPanelView: Surface {
    static let width: CGFloat = 422
    static let rowHeight: CGFloat = 51
    static let headerHeight: CGFloat = 92
    static let chrome: CGFloat = headerHeight + 50
    let projects = ActionButton("筛选项目")
    let author = ActionButton("仅自己")
    let refresh = ActionButton("刷新最近提交")
    let export = ActionButton("导出 Excel")
    let open = ActionButton("打开 Git Assistant")
    let settings = ActionButton("设置")
    private(set) var rows = [ActionButton]()
    private let list = Surface()
    private lazy var scroll = NSScrollView.list(list)
    private let empty = NSTextField(labelWithString:"")
    private let status = NSTextField(labelWithString:"")
    private var count = "…"
    var copy: (RecentSnapshot.Entry) -> Void = { _ in }

    init() {
        super.init(frame:box(0,0,Self.width,Self.chrome+Self.rowHeight*10))
        refresh.symbol("arrow.clockwise",size:17)
        refresh.toolTip = "重新读取所选项目的本地提交"
        export.configure("导出 Excel",icon:"square.and.arrow.up",size:12.5,color:Ink.accent)
        export.toolTip = "仅导出面板中显示的提交，最多 10 条"
        projects.toolTip = "自定义菜单栏的项目范围"
        settings.symbol("gearshape",size:17)
        settings.toolTip = "设置"
        open.renderer = { _,_ in
            Draw.logo(box(7,6,21,21))
            Draw.text("打开 Git Assistant",box(36,0,113,33),Fonts.ui(13,.medium))
            Draw.icon("arrow.up.right",box(152,10,13,13),Ink.muted,weight:.semibold)
        }
        empty.textColor = Ink.muted
        empty.alignment = .center
        empty.font = Fonts.ui(13)
        status.alignment = .right
        status.font = Fonts.ui(11.5)
        status.lineBreakMode = .byTruncatingTail
        [projects,author,refresh,export,open,settings,scroll,empty,status].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        refresh.frame = box(w-44,10,32,32)
        export.frame = box(w-154,10,106,32)
        projects.frame = box(18,48,112,28)
        author.frame = box(138,48,99,28)
        scroll.frame = box(8,Self.headerHeight,w-16,h-Self.chrome)
        empty.frame = box(15,scroll.frame.midY-12,w-30,24)
        open.frame = box(10,h-40,174,33)
        settings.frame = box(w-43,h-39,32,32)
        status.frame = box(185,h-32,w-235,18)
        list.frame = box(0,0,scroll.contentSize.width,max(scroll.contentSize.height,Self.rowHeight*CGFloat(rows.count)))
        for (i,row) in rows.enumerated() {
            row.frame = box(0,CGFloat(i)*Self.rowHeight,list.bounds.width,Self.rowHeight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        Draw.rect(bounds,Ink.panel,17.5,stroke:Ink.border)
        Draw.text("最近提交",box(18,7,75,38),Fonts.ui(17,.semibold))
        Draw.rect(box(95,17,28,19),Ink.overlay.withAlphaComponent(0.085),7)
        Draw.text(count,box(95,17,28,19),Fonts.ui(12,.medium),Ink.body,.center)
        Draw.line(1,Self.headerHeight-4.5,w-1,Self.headerHeight-4.5)
        Draw.line(1,h-46.5,w-1,h-46.5)
    }

    private func filter(_ button:ActionButton, _ label:String, _ symbol:String, _ arrow:String) {
        button.setLabel(label)
        button.renderer = { r,hot in
            Draw.rect(r,Ink.overlay.withAlphaComponent(hot ? 0.11 : 0.075),7,stroke:Ink.overlay.withAlphaComponent(0.055))
            Draw.icon(symbol,box(9,6,15,16),Ink.body)
            Draw.text(label,box(29,0,r.width-52,r.height),Fonts.ui(12.5,.medium),Ink.text,.center)
            Draw.icon(arrow,box(r.width-20,8,11,12),Ink.muted,weight:.semibold)
        }
        button.needsDisplay = true
    }

    func filters(total:Int, selected:Int?, mine:Bool) {
        filter(projects,selected.map { "\($0) 个项目" } ?? "全部项目","square.3.layers.3d","chevron.down")
        filter(author,mine ? "仅自己" : "所有人",mine ? "person" : "person.2","arrow.left.arrow.right")
        projects.isEnabled = total > 0
        author.toolTip = mine ? "切换到所有人" : "切换到仅自己"
    }

    func message(_ text:String, detail:String? = nil, error:Bool = false) {
        status.stringValue = text
        status.textColor = error ? Ink.pink : Ink.muted
        status.toolTip = detail ?? text
    }

    func display(_ snapshot:RecentSnapshot, loading:Bool, hint:String = "") {
        count = loading ? "…" : String(snapshot.entries.count)
        export.isEnabled = !loading && !snapshot.entries.isEmpty
        refresh.isEnabled = !loading
        empty.stringValue = loading ? "正在读取本地提交…" : hint
        empty.isHidden = !snapshot.entries.isEmpty
        rows.forEach { $0.removeFromSuperview() }
        rows = snapshot.entries.enumerated().map { i,entry in
            let commit = entry.commit
            let subject = commit.subject.isEmpty ? "（无提交说明）" : commit.subject
            let time = Self.relativeTime(commit.date)
            let info = [entry.name, snapshot.mineOnly ? nil : commit.author, String(commit.oid.prefix(7))]
                .compactMap { $0 }.joined(separator:"  ·  ")
            let row = ActionButton("\(entry.name)，\(subject)，\(commit.author)，\(time)")
            row.toolTip = "\(subject)\n\(entry.name) · \(commit.author) · \(commit.date.formatted(date:.abbreviated,time:.shortened))\n单击复制提交号和说明，⌥ 单击仅复制提交号"
            row.handler = { [weak self] in self?.copy(entry) }
            row.renderer = { r,hot in
                let content = r.insetBy(dx:10,dy:0)
                let timeFrame = box(content.maxX-64,0,64,r.height)
                let textWidth = timeFrame.minX - content.minX - 3
                if i > 0 && !hot { Draw.line(content.minX,0.5,content.maxX,0.5) }
                Draw.text(subject,box(content.minX,6,textWidth,21),Fonts.ui(13.5,.medium))
                Draw.text(info,box(content.minX,26,textWidth,18),Fonts.ui(11.5),Ink.muted,.left,mode:.byTruncatingMiddle)
                Draw.text(time,timeFrame,Fonts.ui(11.5),Ink.muted,.right)
            }
            list.addSubview(row)
            return row
        }
        needsDisplay = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        scroll.toTop()
    }

    private static func relativeTime(_ date:Date) -> String {
        let seconds = Int(-date.timeIntervalSinceNow)
        if seconds < -60 { return date.formatted(.dateTime.month().day()) }
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds/60) 分钟前" }
        if seconds < 86400 { return "\(seconds/3600) 小时前" }
        if seconds < 86400*7 { return "\(seconds/86400) 天前" }
        let parts = Calendar.current.dateComponents([.month,.day],from:date)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }
}
