import Foundation

/// The preview and the XLSX writer use the same snapshot, including sheet order.
public struct CommitWorkbook: Sendable {
    public let project: String
    public let branch: String
    public let mineOnly: Bool
    public let start: String
    public let end: String
    public let timeZone: TimeZone
    public let groups: [ProjectCommits]
    public let skipped: [String]
    public let sheetNames: [String]
    public let count: Int

    init(project: String, branch: String, mineOnly: Bool, start: String, end: String,
         timeZone: TimeZone, projects: [ProjectCommits]) {
        self.project = project
        self.branch = branch
        self.mineOnly = mineOnly
        self.start = start
        self.end = end
        self.timeZone = timeZone
        groups = projects.filter { $0.issue == nil && !$0.records.isEmpty }
        skipped = projects.filter { $0.issue != nil }.map(\.name)
        count = groups.reduce(0) { $0 + $1.records.count }
        sheetNames = Self.names(for: groups)
    }

    public var scope: String {
        "\(start) 至 \(end)   ·   \(branch)   ·   \(mineOnly ? "仅自己" : "所有人")"
    }

    private static func names(for groups: [ProjectCommits]) -> [String] {
        var used: Set<String> = ["汇总", "history"]
        let separators = CharacterSet(charactersIn: "[]:*?/\\'").union(.controlCharacters)
        return ["汇总"] + groups.map { group in
            let name = group.name.components(separatedBy: separators).joined(separator: "-")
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

    public func write(to url: URL) throws {
        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent("GitAssistant-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temp) }
        let package = XLSXPackage(root: temp)
        try package.prepare(sheetNames: sheetNames)
        try writeSummary(to: package.sheet(1))
        for (i, group) in groups.enumerated() {
            try writeDetails(group, to: package.sheet(i + 2))
        }
        try package.save(to: url)
    }

    private func excelDate(_ date: Date) -> Double {
        let local = date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))
        return local / 86400 + 25569
    }

    private func writeSummary(to url: URL) throws {
        let sheet = try XLSXSheet(url: url, title: "\(project) · 提交汇总    \(groups.count) 个项目    \(count) 次提交",
                                  subtitle: "\(scope)   ·   \(timeZone.identifier)",
                                  headers: ["项目", "提交次数", "最近提交时间", "筛选邮箱", "工作表"],
                                  widths: [36, 14, 26, 38, 34])
        for (i, group) in groups.enumerated() {
            let latest = group.records.max(by: { $0.date < $1.date })!
            try sheet.row([.text(group.name), .number(group.records.count), .date(excelDate(latest.date)),
                           .text(mineOnly ? group.email ?? "—" : "所有人"), .link(sheetNames[i + 1])])
        }
        for name in skipped {
            try sheet.row([.text(name), .text("已跳过"), .text("—"), .text("—"), .text("—")])
        }
        try sheet.finish()
    }

    private func writeDetails(_ group: ProjectCommits, to url: URL) throws {
        let email = mineOnly ? group.email.map { "（\($0)）" } ?? "" : ""
        let sheet = try XLSXSheet(url: url, title: "\(group.name) · 提交明细    \(group.records.count) 次提交",
                                  subtitle: "\(scope)\(email)   ·   \(timeZone.identifier)",
                                  headers: ["提交时间", "作者", "提交标题", "邮箱", "提交 ID"],
                                  widths: [25, 22, 72, 36, 50])
        for record in group.records {
            try sheet.row([.date(excelDate(record.date)), .text(record.author), .text(record.subject),
                           .text(record.email), .id(record.oid)])
        }
        try sheet.finish()
    }
}
