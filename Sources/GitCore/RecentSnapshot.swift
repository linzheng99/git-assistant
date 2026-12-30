import Foundation

/// The exact menu rows, in display order. Export resolves messages by immutable
/// object ID and never re-runs the history query or consults the main window.
public struct RecentSnapshot: Sendable {
    public struct Entry: Sendable {
        public let path: String
        public let name: String
        public let commit: Commit
    }

    public let entries: [Entry]
    public let skipped: [String]
    public let mineOnly: Bool

    public init(groups: [ProjectCommits], mineOnly: Bool) {
        self.mineOnly = mineOnly
        skipped = groups.filter { $0.issue != nil }.map(\.name)
        let combined = groups.filter { $0.issue == nil }.flatMap { group in
            group.records.map { Entry(path: group.path, name: group.name, commit: $0) }
        }
        entries = Array(combined.sorted { $0.commit.date > $1.commit.date }.prefix(Repository.recentLimit))
    }

    public func writeWorkbook(to url: URL) throws {
        guard !entries.isEmpty else { throw GitError("没有可导出的提交。") }
        var repositories = [String: Repository]()
        var projects = [Entry]()
        var messages = [String]()
        for item in entries {
            if repositories[item.path] == nil {
                repositories[item.path] = try Repository.reopen(item.path)
                projects.append(item)
            }
            guard let repo = repositories[item.path] else { throw GitError("无法读取项目。") }
            messages.append(try repo.commitMessage(oid: item.commit.oid))
        }

        // One ordered sheet plus a per-project view when multiple projects contributed.
        let details = projects.count > 1 ? projects : []
        let names = XLSXPackage.names(for: details.map(\.name), first: "最近提交")
        let zone = TimeZone.current
        let scope = "全部本地分支   ·   \(mineOnly ? "仅自己" : "所有人")   ·   \(zone.identifier)"
        try XLSXPackage.write(to: url, sheetNames: names) { package in
            for index in names.indices {
                let rows = entries.indices.filter { index == 0 || entries[$0].path == details[index - 1].path }
                let title = index == 0 ? "最近提交" : details[index - 1].name
                let sheet = try XLSXSheet(url: package.sheet(index + 1), title: "\(title)    \(rows.count) 次提交",
                                          subtitle: scope, headers: ["提交时间", "项目", "作者", "提交说明", "提交 ID"],
                                          widths: [25, 27, 22, 75, 52])
                for i in rows {
                    let record = entries[i].commit
                    let local = record.date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: record.date))
                    let lines = messages[i].components(separatedBy: "\n").reduce(0) { $0 + 1 + $1.count / 38 }
                    try sheet.row([.date(local / 86400 + 25569), .text(entries[i].name), .text(record.author),
                                   .message(messages[i]), .id(record.oid)], height: min(400, 8 + lines * 17))
                }
                try sheet.finish()
            }
        }
    }
}
