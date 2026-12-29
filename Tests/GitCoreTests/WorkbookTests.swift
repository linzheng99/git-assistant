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
