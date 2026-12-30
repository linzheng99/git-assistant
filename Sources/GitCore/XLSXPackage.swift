import Foundation

private let declaration = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
private let spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
private let relations = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
private let packageRelations = "http://schemas.openxmlformats.org/package/2006/relationships"
private let literalEscape = try! NSRegularExpression(pattern: "_(?=[xX][0-9A-Fa-f]{4}_)")

/// Escape XML and SpreadsheetML's own _xHHHH_ notation. All user-supplied
/// strings are inline text, including messages that begin with '=' or '+'.
private func xml(_ value: String) -> String {
    var string = value
    if string.contains("_") {
        string = literalEscape.stringByReplacingMatches(in: string, range: NSRange(location: 0, length: string.utf16.count),
                                                       withTemplate: "_x005F_")
    }
    var output = ""
    output.reserveCapacity(string.utf8.count)
    for c in string.unicodeScalars {
        switch c.value {
        case 38: output += "&amp;"
        case 60: output += "&lt;"
        case 62: output += "&gt;"
        case 34: output += "&quot;"
        case 0..<9, 11...31, 0xFFFE, 0xFFFF: output += String(format: "_x%04X_", c.value)
        default: output.unicodeScalars.append(c)
        }
    }
    return output
}

private enum WorkbookError: LocalizedError {
    case zip, tooManyRows, longCell
    var errorDescription: String? {
        switch self {
        case .zip: return "无法压缩 Excel 工作簿，请检查可用磁盘空间。"
        case .tooManyRows: return "单张工作表超过 Excel 行数限制，请缩短日期范围或改用 TXT。"
        case .longCell: return "有单元格超过 Excel 的 32767 字符限制，请改用 TXT 保留完整内容。"
        }
    }
}

/// Minimal Open XML package. The system ZIP utility receives only fixed names,
/// never repository strings, destination paths or shell commands.
struct XLSXPackage {
    let root: URL

    static func names(for groups: [String], first: String) -> [String] {
        var used: Set<String> = [first.lowercased(), "history"]
        let separators = CharacterSet(charactersIn: "[]:*?/\\'").union(.controlCharacters)
        return [first] + groups.map { group in
            let name = group.components(separatedBy: separators).joined(separator: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var base = name.isEmpty ? "项目" : String(name.prefix(31))
            var n = 1
            while true {
                let suffix = n == 1 ? "" : " (\(n))"
                while base.utf16.count + suffix.utf16.count > 31 { base.removeLast() }
                let candidate = (base.isEmpty ? "项目" : base) + suffix
                if used.insert(candidate.lowercased()).inserted { return candidate }
                n += 1
            }
        }
    }

    static func write(to url: URL, sheetNames: [String], fill: (XLSXPackage) throws -> Void) throws {
        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent("GitAssistant-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temp) }
        let package = XLSXPackage(root: temp)
        try package.prepare(sheetNames: sheetNames)
        try fill(package)
        try package.save(to: url)
    }

    func sheet(_ index: Int) -> URL {
        root.appendingPathComponent("xl/worksheets/sheet\(index).xml")
    }

    func prepare(sheetNames: [String]) throws {
        for dir in ["_rels", "xl/_rels", "xl/worksheets"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        func part(_ name: String, _ source: String) throws {
            try (declaration + source).write(to: root.appendingPathComponent(name), atomically: false, encoding: .utf8)
        }
        let mime = "application/vnd.openxmlformats-officedocument.spreadsheetml"
        var types = "", rels = "", sheets = ""
        for (i, name) in sheetNames.enumerated() {
            let id = i + 1
            let path = "worksheets/sheet\(id).xml"
            types += #"<Override PartName="/xl/\#(path)" ContentType="\#(mime).worksheet+xml"/>"#
            rels += #"<Relationship Id="rId\#(id)" Type="\#(relations)/worksheet" Target="\#(path)"/>"#
            sheets += #"<sheet name="\#(xml(name))" sheetId="\#(id)" r:id="rId\#(id)"/>"#
        }
        try part("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="\(mime).sheet.main+xml"/>
          <Override PartName="/xl/styles.xml" ContentType="\(mime).styles+xml"/>
          \(types)
        </Types>
        """)
        try part("_rels/.rels", """
        <Relationships xmlns="\(packageRelations)">
          <Relationship Id="rId1" Type="\(relations)/officeDocument" Target="xl/workbook.xml"/>
        </Relationships>
        """)
        try part("xl/workbook.xml", """
        <workbook xmlns="\(spreadsheet)" xmlns:r="\(relations)">
          <bookViews><workbookView activeTab="0"/></bookViews>
          <sheets>\(sheets)</sheets>
        </workbook>
        """)
        try part("xl/_rels/workbook.xml.rels", """
        <Relationships xmlns="\(packageRelations)">
          \(rels)
          <Relationship Id="styles" Type="\(relations)/styles" Target="styles.xml"/>
        </Relationships>
        """)
        try part("xl/styles.xml", Self.styles)
    }

    func save(to url: URL) throws {
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.environment = ["PATH": "/usr/bin:/bin"]
        zip.arguments = ["-qXr", "report.xlsx", "[Content_Types].xml", "_rels", "xl"]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw WorkbookError.zip }
        let archive = try Data(contentsOf: root.appendingPathComponent("report.xlsx"), options: .mappedIfSafe)
        try archive.write(to: url, options: .atomic)
    }

    private static let styles: String = {
        let colors = ["152C50", "E5EEF9", "2464AD", "F1F6FC"]
        let fills = colors.map { #"<fill><patternFill patternType="solid"><fgColor rgb="FF\#($0)"/><bgColor indexed="64"/></patternFill></fill>"# }.joined()
        func style(_ font: Int, _ fill: Int, _ format: Int = 0, wrap: Bool = false) -> String {
            #"<xf numFmtId="\#(format)" fontId="\#(font)" fillId="\#(fill)" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1" applyNumberFormat="1"><alignment vertical="center" wrapText="\#(wrap ? 1 : 0)"/></xf>"#
        }
        // Normal, title, scope, heading. Each body kind then has a plain and a tinted row style.
        var formats = style(0, 0) + style(1, 2) + style(0, 3) + style(2, 4)
        for (font, number) in [(0, 0), (0, 164), (3, 0), (4, 0)] {
            formats += style(font, 0, number) + style(font, 5, number)
        }
        formats += style(0, 0, wrap: true) + style(0, 5, wrap: true)
        return """
        <styleSheet xmlns="\(spreadsheet)">
          <numFmts count="1"><numFmt numFmtId="164" formatCode="yyyy-mm-dd hh:mm:ss"/></numFmts>
          <fonts count="5">
            <font><sz val="11"/><color rgb="FF213450"/><name val="Calibri"/></font>
            <font><b/><sz val="15"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
            <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
            <font><sz val="10"/><color rgb="FF435878"/><name val="Consolas"/></font>
            <font><u/><sz val="11"/><color rgb="FF145DAF"/><name val="Calibri"/></font>
          </fonts>
          <fills count="6"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>\(fills)</fills>
          <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
          <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
          <cellXfs count="14">\(formats)</cellXfs>
          <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }()
}

/// Stream each five-column worksheet to disk instead of retaining a second
/// in-memory copy of the report as XML.
final class XLSXSheet {
    enum Cell {
        case text(String), message(String), number(Int), date(Double), id(String), link(String)
    }

    private let output: FileHandle
    private let columns = ["A", "B", "C", "D", "E"]
    private var buffer = ""
    private var links = ""
    private var index = 3

    init(url: URL, title: String, subtitle: String, headers: [String], widths: [Int]) throws {
        try Data().write(to: url)
        output = try FileHandle(forWritingTo: url)
        buffer = declaration + """
        <worksheet xmlns="\(spreadsheet)">
          <sheetViews><sheetView workbookViewId="0" showGridLines="0">
            <pane ySplit="3" topLeftCell="A4" activePane="bottomLeft" state="frozen"/>
            <selection pane="bottomLeft" activeCell="A4" sqref="A4"/>
          </sheetView></sheetViews>
          <sheetFormatPr defaultRowHeight="21"/>
          <cols>
        """
        for (i, width) in widths.enumerated() {
            buffer += #"<col min="\#(i + 1)" max="\#(i + 1)" width="\#(width)" customWidth="1"/>"#
        }
        buffer += #"</cols><sheetData><row r="1" ht="34" customHeight="1">"#
        try text(title, at: "A1", style: 1)
        buffer += #"</row><row r="2" ht="25" customHeight="1">"#
        try text(subtitle, at: "A2", style: 2)
        buffer += #"</row><row r="3" ht="26" customHeight="1">"#
        for (column, name) in zip(columns, headers) { try text(name, at: column + "3", style: 3) }
        buffer += "</row>"
    }

    private func text(_ value: String, at cell: String, style: Int) throws {
        guard value.utf16.count <= 32767 else { throw WorkbookError.longCell }
        buffer += #"<c r="\#(cell)" s="\#(style)" t="inlineStr"><is><t xml:space="preserve">\#(xml(value))</t></is></c>"#
    }

    func row(_ values: [Cell], height: Int? = nil) throws {
        index += 1
        guard index <= 1_048_576 else { throw WorkbookError.tooManyRows }
        let size = height.map { #" ht="\#($0)" customHeight="1""# } ?? ""
        buffer += #"<row r="\#(index)"\#(size)>"#
        let stripe = index % 2
        for (column, value) in zip(columns, values) {
            let cell = column + String(index)
            switch value {
            case .text(let str): try text(str, at: cell, style: 4 + stripe)
            case .message(let str): try text(str, at: cell, style: 12 + stripe)
            case .number(let n): buffer += #"<c r="\#(cell)" s="\#(4 + stripe)"><v>\#(n)</v></c>"#
            case .date(let time): buffer += #"<c r="\#(cell)" s="\#(6 + stripe)"><v>\#(time)</v></c>"#
            case .id(let oid): try text(oid, at: cell, style: 8 + stripe)
            case .link(let name):
                try text(name, at: cell, style: 10 + stripe)
                links += #"<hyperlink ref="\#(cell)" location="'\#(xml(name))'!A1"/>"#
            }
        }
        buffer += "</row>"
        if buffer.utf8.count >= 256 * 1024 { try flush() }
    }

    private func flush() throws {
        try output.write(contentsOf: Data(buffer.utf8))
        buffer.removeAll(keepingCapacity: true)
    }

    func finish() throws {
        buffer += """
        </sheetData>
        <autoFilter ref="A3:E\(index)"/>
        <mergeCells count="2"><mergeCell ref="A1:E1"/><mergeCell ref="A2:E2"/></mergeCells>
        """
        if !links.isEmpty { buffer += "<hyperlinks>\(links)</hyperlinks>" }
        buffer += "</worksheet>"
        try flush()
        try output.close()
    }
}
