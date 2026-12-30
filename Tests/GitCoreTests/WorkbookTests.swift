import XCTest
import GitCore
import Foundation

extension RepositoryTests {
    private func unzip(_ url: URL, _ file: String? = nil) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = file.map { ["-p", url.path, $0] } ?? ["-t", url.path]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        if file != nil { _ = try XMLDocument(data: data) }
        return String(decoding: data, as: UTF8.self)
    }

    func testWorkbookGroupsSelectedCommitsAndWritesLiteralText() throws {
        try commit("=1+2 & <标签> _x0041_", at: "2026-01-01T00:00:00+0800")
        let repo = try Repository.open(project)
        let records = try repo.history(oid: repo.status().oid, email: nil).records
        let first = try XCTUnwrap(records.first)
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let span = dates.interval(.day, at: first.date)
        let groups = [
            ProjectCommits(path: "/private/z", name: "Z/产品", email: "me@example.test", records: records),
            ProjectCommits(path: "/private/e", name: "空仓库", email: nil, records: []),
            ProjectCommits(path: "/private/a", name: "Z:产品", email: "work@example.test", records: records),
            ProjectCommits(path: "/private/b", name: "已跳过的仓库", email: nil, records: records, issue: "不能读取 /private/b")
        ]
        let report = CommitExport(projects: groups, mineOnly: true, interval: span, dates: dates, isSubset: true)
        XCTAssertEqual(report.workbookFilename, "所选项目_2026-01-01_2026-01-01.xlsx")
        let book = report.workbook
        XCTAssertEqual(book.count, 2)
        XCTAssertEqual(book.groups.map(\.name), ["Z/产品", "Z:产品"])
        let url = root.appendingPathComponent(report.workbookFilename)
        try "old".write(to: url, atomically: true, encoding: .utf8)
        try book.write(to: url)
        _ = try unzip(url)
        let manifest = try unzip(url, "xl/workbook.xml")
        XCTAssertTrue(manifest.contains("name=\"汇总\""))
        XCTAssertTrue(manifest.contains("name=\"Z-产品\""))
        XCTAssertTrue(manifest.contains("name=\"Z-产品 (2)\""))
        let summary = try unzip(url, "xl/worksheets/sheet1.xml")
        XCTAssertTrue(summary.contains("2026-01-01") && summary.contains("仅自己") && summary.contains("全部本地分支"))
        XCTAssertTrue(summary.contains("Z/产品") && summary.contains("Z:产品") && summary.contains("已跳过的仓库"))
        XCTAssertFalse(summary.contains("空仓库") || summary.contains("/private/"))
        for i in [2, 3] {
            let xml = try unzip(url, "xl/worksheets/sheet\(i).xml")
            XCTAssertTrue(xml.contains(first.oid))
            XCTAssertTrue(xml.contains("=1+2 &amp; &lt;标签&gt; _x005F_x0041_"))
            XCTAssertFalse(xml.contains("<f>"))
            XCTAssertTrue(xml.contains("inlineStr") && xml.contains("frozen") && xml.contains("autoFilter"))
            XCTAssertTrue(xml.contains("<v>46023.0</v>"))
        }
        for file in ["xl/styles.xml", "xl/_rels/workbook.xml.rels", "_rels/.rels"] { _ = try unzip(url, file) }
    }

    func testSingleWorkbookSanitizesLongSheetAndFileNamesAndKeepsBranch() throws {
        try commit("fix: 导出时间与筛选")
        let repo = try Repository.open(project)
        let records = try repo.history(oid: repo.status().oid, email: nil).records
        let dates = LocalDates()
        let span = dates.interval(.week, at: try XCTUnwrap(records.first?.date))
        let projectName = "'[]?*" + String(repeating:"开发🌿", count:50)
        let report = CommitExport(project:projectName, branch:"feature/report", email:nil,
                                  interval:span, dates:dates, records:records)
        XCTAssertLessThanOrEqual(report.workbookFilename.utf8.count, 255)
        let book = report.workbook
        XCTAssertEqual(book.count, 1)
        XCTAssertEqual(book.sheetNames.count, 2)
        XCTAssertLessThanOrEqual(book.sheetNames[1].utf16.count, 31)
        XCTAssertNil(book.sheetNames[1].rangeOfCharacter(from: CharacterSet(charactersIn:"[]?*'")))
        let url = root.appendingPathComponent("single.xlsx")
        try book.write(to:url)
        let xml = try unzip(url, "xl/worksheets/sheet2.xml")
        XCTAssertTrue(xml.contains("feature/report") && xml.contains("所有人"))
        XCTAssertTrue(xml.contains("fix: 导出时间与筛选"))
    }
}

extension RepositoryTests {
    func testRecentWorkbookContainsOnlyDisplayedRowsAndFullMessages() throws {
        for n in 1...11 { try commit("记录 \(n)", at: "2026-12-29T11:\(n < 10 ? "0" : "")\(n):00+0800") }
        try git("commit", "-q", "--allow-empty", "-m", "=标题 & <标签>", "-m", "第一段\n下一行", at: "2026-12-29T12:00:00+0800")
        let repo = try Repository.open(project)
        let all = try repo.history(oid: repo.status().oid, email: nil).records
        let second = root.appendingPathComponent("other")
        try git("clone", "-q", ".", second.path)
        let groups = [
            ProjectCommits(path: second.path, name: "A/B", email: nil, records: Array(all.suffix(7))),
            ProjectCommits(path: repo.root.path, name: "A:B", email: nil, records: Array(all.prefix(5))),
            ProjectCommits(path: "/missing", name: "跳过", email: nil, records: all, issue: "无法读取")
        ]
        let recent = RecentSnapshot(groups: groups, mineOnly: false)
        XCTAssertEqual(recent.entries.map(\.commit), Array(all.prefix(10)))
        XCTAssertEqual(recent.skipped, ["跳过"])
        try commit("在打开面板后提交", at: "2026-12-29T12:10:00+0800")
        let url = root.appendingPathComponent("recent.xlsx")
        try recent.writeWorkbook(to: url)
        _ = try unzip(url)
        let manifest = try unzip(url, "xl/workbook.xml")
        XCTAssertTrue(manifest.contains("最近提交") && manifest.contains("A-B (2)"))
        let sheet = try unzip(url, "xl/worksheets/sheet1.xml")
        XCTAssertTrue(sheet.contains("=标题 &amp; &lt;标签&gt;\n\n第一段\n下一行"))
        XCTAssertFalse(sheet.contains("在打开面板后提交") || sheet.contains("<f>") || sheet.contains(root.path))
        let ids = try XMLDocument(xmlString: sheet).nodes(forXPath: "//*[local-name()='c' and starts-with(@r,'E')]").compactMap(\.stringValue)
        XCTAssertEqual(Array(ids.suffix(10)), all.prefix(10).map(\.oid))
        for i in 1...3 {
            let xml = try unzip(url,"xl/worksheets/sheet\(i).xml")
            XCTAssertFalse(all.suffix(2).contains { xml.contains($0.oid) })
        }
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let report = CommitExport(projects: groups, mineOnly: false, interval: dates.interval(.day, at: all[0].date), dates: dates, isSubset: true)
        XCTAssertEqual(report.workbook.count, 12)
        try report.workbook.write(to: url)
        XCTAssertTrue(try unzip(url, "xl/worksheets/sheet2.xml").contains(all[11].oid))
        let few = RecentSnapshot(groups: [groups[1]], mineOnly: true)
        try few.writeWorkbook(to: url)
        XCTAssertEqual(few.entries.count, 5)
        XCTAssertTrue(try unzip(url,"xl/worksheets/sheet1.xml").contains("仅自己"))
        XCTAssertThrowsError(try RecentSnapshot(groups: [], mineOnly: true).writeWorkbook(to: url))
    }

    func testRecentFilterPersistsIndependentlyAndDoesNotExpandAfterRemoval() throws {
        var library = Library()
        let first = try Repository.open(project)
        let second = root.appendingPathComponent("another")
        try git("init", "-q", second.path)
        library.add(first)
        library.add(try Repository.open(second))
        let file = root.appendingPathComponent("preferences.json")
        try library.save(to: file)
        library = try Library.load(from: file)
        XCTAssertNil(library.recentPaths)
        library.chooseRecentProjects([first.root.path])
        library.recentMineOnly = false
        try library.save(to: file)
        library = try Library.load(from: file)
        XCTAssertEqual(library.recentPaths, [first.root.path])
        XCTAssertEqual(library.recentMineOnly, false)
        XCTAssertTrue(library.mineOnly)
        library.remove(first.root.path)
        XCTAssertEqual(library.recentPaths, [])
        library.chooseRecentProjects(Set(library.paths))
        XCTAssertNil(library.recentPaths)
    }
}
