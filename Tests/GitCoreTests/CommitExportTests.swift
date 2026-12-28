import XCTest
import GitCore

extension RepositoryTests {
    func testGroupedExportKeepsProjectOrderAndEachProjectsIdentity() throws {
        try commit("feat: 新建页面", at: "2026-01-01T09:00:00+0800")
        try commit("fix: 更新标题", at: "2026-01-02T10:00:00+0800")
        try commit("docs: 使用说明", at: "2026-01-02T11:00:00+0800", email: "work@example.test")
        let repo = try Repository.open(project)
        let records = try repo.history(oid: repo.status().oid, email: nil).records
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let first = try XCTUnwrap(records.first)
        let last = try XCTUnwrap(records.last)
        let span = try XCTUnwrap(dates.interval(from: last.date, through: first.date))
        let groups = [
            ProjectCommits(path: "/private/z", name: "Z 项目", email: "me@example.test", records: Array(records[1...])),
            ProjectCommits(path: "/private/empty", name: "空项目", email: "me@example.test", records: []),
            ProjectCommits(path: "/private/a", name: "A\t项目", email: "work@example.test", records: [first])
        ]
        let export = CommitExport(projects: groups, mineOnly: true, interval: span, dates: dates)
        XCTAssertEqual(export.filename, "全部项目_2026-01-01_2026-01-02.txt")
        let text = export.text()
        XCTAssertTrue(text.hasPrefix("全部项目 · 提交记录\n分支　全部本地分支\n作者　仅自己\n"))
        XCTAssertTrue(text.contains("日期　2026-01-01 至 2026-01-02\n时区　Asia/Shanghai\n合计 2 个项目，共 3 次提交"))
        XCTAssertFalse(text.contains("空项目"))
        XCTAssertFalse(text.contains("/private"))
        let groupsInText = text.components(separatedBy: "\n项目　").dropFirst()
        XCTAssertEqual(groupsInText.map { $0.components(separatedBy: "\n")[0] },
                       ["Z 项目 · 2 次提交（me@example.test）", "A 项目 · 1 次提交（work@example.test）"])
        XCTAssertEqual(groupsInText.map { group in
            group.split(separator: "\n").dropFirst(2).map { String($0.split(separator: "\t").dropFirst(3).first ?? "") }
        }, [records.dropFirst().map(\.oid), [first.oid]])
    }

    func testGroupedExportOnlyNamesSkippedProjectsAndExcludesThemFromTotals() throws {
        try commit("更新页面")
        let repo = try Repository.open(project)
        let records = try repo.history(oid: repo.status().oid, email: nil).records
        let dates = LocalDates()
        let span = dates.interval(.month, at: try XCTUnwrap(records.first?.date))
        let groups = [
            ProjectCommits(path: "/private/a", name: "项目 A", email: "secret@example.test", records: records),
            ProjectCommits(path: "/private/b", name: "项目\nB", email: nil, records: records,
                           issue: "无法读取 /private/b"),
            ProjectCommits(path: "/private/c", name: "项目 C", email: nil, records: [], issue: "secret")
        ]
        let text = CommitExport(projects: groups, mineOnly: false, interval: span, dates: dates).text()
        XCTAssertTrue(text.contains("作者　所有人\n"))
        XCTAssertTrue(text.contains("合计 1 个项目，共 1 次提交\n"))
        XCTAssertTrue(text.contains("项目　项目 A · 1 次提交\n"))
        XCTAssertEqual(text.components(separatedBy: "更新页面").count, 2)
        XCTAssertTrue(text.hasSuffix("已跳过 2 个项目　项目 B、项目 C\n"))
        XCTAssertFalse(text.contains("/private"))
        XCTAssertFalse(text.contains("secret"))
    }

    func testCommitExportFilenameKeepsBothDatesWithLongOrHiddenProjectNames() throws {
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-01-01T12:00:00Z"))
        let week = dates.interval(.week, at: date)
        let project = ".我的/项目:\n" + String(repeating: "测", count: 100)
        let name = CommitExport(project: project, branch: "main", email: nil, interval: week,
                                dates: dates, records: []).filename
        XCTAssertTrue(name.hasPrefix("我的"))
        XCTAssertTrue(name.hasSuffix("2024-12-30_2025-01-05.txt"))
        XCTAssertNil(name.rangeOfCharacter(from: CharacterSet(charactersIn: "/:\n")))
        XCTAssertLessThanOrEqual(name.utf8.count, 255)
    }

    func testCommitExportKeepsTabsAndNewlinesInsideTheirFields() throws {
        try git("config", "user.name", "Test\tUser")
        try commit("docs: 说明\t文本")
        let repo = try Repository.open(project)
        let records = try repo.history(oid: repo.status().oid, email: nil).records
        let dates = LocalDates()
        let span = dates.interval(.day, at: try XCTUnwrap(records.first?.date))
        let text = CommitExport(project: "我的\r\n项目", branch: "develop", email: nil, interval: span,
                                dates: dates, records: records).text()
        XCTAssertTrue(text.contains("我的 项目"))
        XCTAssertTrue(text.contains("所有人"))
        let row = try XCTUnwrap(text.split(separator: "\n").last)
        XCTAssertEqual(row.split(separator: "\t").count, 5)
        XCTAssertTrue(row.contains("Test User"))
        XCTAssertTrue(row.hasSuffix("docs: 说明 文本"))
    }

    func testCommitExportUsesSelectedWeekAndLocalTimeForEachRecord() throws {
        try commit("fix: 夜间模式", at: "2024-03-04T00:00:00-0800")
        try commit("feat(ui): 提交统计", at: "2024-03-10T23:59:59-0700")
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2024-03-10T12:00:00Z"))
        let week = dates.interval(.week, at: date)
        let repo = try Repository.open(project)
        let email = try repo.email()
        let records = try repo.records(oid: repo.status().oid, email: email, in: week)
        let export = CommitExport(project: repo.name, branch: "develop", email: email, interval: week,
                                  dates: dates, records: records)
        let text = export.text()
        XCTAssertEqual(text, """
        \(repo.name) · 提交记录
        分支　develop
        作者　仅自己（me@example.test）
        日期　2024-03-04 至 2024-03-10
        时区　America/Los_Angeles
        共 2 次提交

        提交时间\t作者\t邮箱\t提交 ID\t提交标题
        2024-03-10 23:59:59\tTest User\tme@example.test\t\(try git("rev-parse", "HEAD"))\tfeat(ui): 提交统计
        2024-03-04 00:00:00\tTest User\tme@example.test\t\(try git("rev-parse", "HEAD~"))\tfix: 夜间模式

        """)
    }
}
