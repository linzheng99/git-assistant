import GitCore
import XCTest

extension RepositoryTests {
    func testRestoreHistoryAcrossPageBoundaryAndAuthorFilter() throws {
        let input = root.appendingPathComponent("history")
        var stream = Data()
        for i in 1...8081 {
            let email = i.isMultiple(of: 100) || i == 1 ? "other@example.test" : "me@example.test"
            let message = "feat: 提交 \(i)\n"
            stream.append(contentsOf: "commit refs/heads/develop\ncommitter QA <\(email)> \(1_700_000_000 + i) +0000\n".utf8)
            stream.append(contentsOf: "data \(message.utf8.count)\n\(message)".utf8)
        }
        try stream.write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { try? handle.close() }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.currentDirectoryURL = project
        task.arguments = ["fast-import", "--quiet"]
        task.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1"]
        task.standardInput = handle
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)

        let repo = try Repository.open(project)
        let oid = try XCTUnwrap(repo.status().oid)
        let page = try repo.history(oid: oid, email: nil, limit: 8081)
        XCTAssertEqual(page.records.count, 5000)
        XCTAssertTrue(page.hasMore)
        let partial = try repo.historyBatch(oid: oid, email: nil, offset: 0, limit: 8000)
        XCTAssertTrue(partial.hasMore)
        XCTAssertEqual(partial.records.count, 8000)
        XCTAssertEqual(partial.records.last?.title, "提交 82")
        XCTAssertTrue(partial.records.starts(with: page.records))
        let rest = try repo.history(oid: oid, email: nil, offset: 8000, limit: 81)
        let full = try repo.historyBatch(oid: oid, email: nil, offset: 0, limit: 8081)
        XCTAssertFalse(full.hasMore)
        XCTAssertEqual(full.records, partial.records + rest.records)
        let mine = try repo.historyBatch(oid: oid, email: "me@example.test", offset: 0, limit: 8000)
        XCTAssertFalse(mine.hasMore)
        XCTAssertEqual(mine.records.count, 8000)
        XCTAssertEqual(mine.records, full.records.filter { $0.email == "me@example.test" })
    }
}
