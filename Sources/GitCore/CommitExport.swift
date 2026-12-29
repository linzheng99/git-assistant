import Foundation

public struct ProjectCommits: Equatable, Sendable {
    public let path: String
    public let name: String
    public let email: String?
    public let records: [Commit]
    public let issue: String?

    public init(path: String, name: String, email: String?, records: [Commit], issue: String? = nil) {
        self.path = path
        self.name = name
        self.email = email
        self.records = records
        self.issue = issue
    }
}

/// Snapshot the displayed selection so it stays fixed while the save panel is open.
public struct CommitExport: Sendable {
    private enum Selection: Sendable {
        case single(branch: String, email: String?, records: [Commit])
        case grouped(projects: [ProjectCommits], mineOnly: Bool)
    }

    private let project: String
    private let selection: Selection
    private let timeZone: TimeZone
    private let start: String
    private let end: String

    public init(project: String, branch: String, email: String?, interval: DateInterval,
                dates: LocalDates, records: [Commit]) {
        self.init(project: project, selection: .single(branch: branch, email: email, records: records),
                  interval: interval, dates: dates)
    }

    public init(projects: [ProjectCommits], mineOnly: Bool, interval: DateInterval, dates: LocalDates,
                isSubset: Bool = false) {
        self.init(project: isSubset ? "所选项目" : "全部项目",
                  selection: .grouped(projects: projects, mineOnly: mineOnly),
                  interval: interval, dates: dates)
    }

    private init(project: String, selection: Selection, interval: DateInterval, dates: LocalDates) {
        self.project = Self.field(project)
        self.selection = selection
        timeZone = dates.calendar.timeZone
        let day = Self.formatter("yyyy-MM-dd", timeZone)
        start = day.string(from: interval.start)
        // Git timestamps have second precision and the interval ends at the following midnight.
        end = day.string(from: interval.end.addingTimeInterval(-1))
    }

    private static func field(_ value: String) -> String {
        String(value.map { $0.isNewline || $0 == "\t" ? " " : $0 })
    }

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    public var filename: String { filename(extension: "txt") }
    public var workbookFilename: String { filename(extension: "xlsx") }

    private func filename(extension ext: String) -> String {
        let suffix = "_\(start)_\(end).\(ext)"
        let separators = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        var name = project.components(separatedBy: separators).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
        while name.utf8.count + suffix.utf8.count > 255 { name.removeLast() }
        return (name.isEmpty ? "提交记录" : name) + suffix
    }

    public var workbook: CommitWorkbook {
        switch selection {
        case let .single(branch, email, records):
            let group = ProjectCommits(path: "", name: project, email: email, records: records)
            return CommitWorkbook(project: project, branch: Self.field(branch), mineOnly: email != nil,
                                  start: start, end: end, timeZone: timeZone, projects: [group])
        case let .grouped(projects, mineOnly):
            return CommitWorkbook(project: project, branch: "全部本地分支", mineOnly: mineOnly,
                                  start: start, end: end, timeZone: timeZone, projects: projects)
        }
    }

    public func text() -> String {
        let stamp = Self.formatter("yyyy-MM-dd HH:mm:ss", timeZone)
        func header(branch: String, author: String) -> String {
            """
            \(project) · 提交记录
            分支　\(Self.field(branch))
            作者　\(author)
            日期　\(start) 至 \(end)
            时区　\(timeZone.identifier)

            """
        }
        var output: String
        func appendRows(_ records: [Commit]) {
            output += "提交时间\t作者\t邮箱\t提交 ID\t提交标题\n"
            for commit in records {
                let row = [stamp.string(from: commit.date), Self.field(commit.author), Self.field(commit.email),
                           commit.oid, Self.field(commit.subject)]
                output += row.joined(separator: "\t") + "\n"
            }
        }
        switch selection {
        case let .single(branch, email, records):
            let author = email.map { "仅自己（\(Self.field($0))）" } ?? "所有人"
            output = header(branch: branch, author: author)
            output += "共 \(records.count) 次提交\n\n"
            appendRows(records)
        case let .grouped(projects, mineOnly):
            let groups = projects.filter { $0.issue == nil && !$0.records.isEmpty }
            let count = groups.reduce(0) { $0 + $1.records.count }
            output = header(branch: "全部本地分支", author: mineOnly ? "仅自己" : "所有人")
            output += "合计 \(groups.count) 个项目，共 \(count) 次提交\n"
            for group in groups {
                output += "\n项目　\(Self.field(group.name)) · \(group.records.count) 次提交"
                if mineOnly, let email = group.email { output += "（\(Self.field(email))）" }
                output += "\n"
                appendRows(group.records)
            }
            let skipped = projects.filter { $0.issue != nil }.map { Self.field($0.name) }
            if !skipped.isEmpty {
                output += "\n已跳过 \(skipped.count) 个项目　\(skipped.joined(separator: "、"))\n"
            }
        }
        return output
    }
}
