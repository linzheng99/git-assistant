import XCTest
@testable import GitCore

extension RepositoryTests {
    func testCommitCacheKeepsSameSecondCommitsAcrossFastForward() throws {
        let repo = try Repository.open(project)
        let cache = CommitCache()
        let interval = DateInterval(start: .distantPast, end: .distantFuture)
        func titles() throws -> [String] {
            try cache.localRecords(repo, email: nil, in: interval).map(\.title)
        }
        let date = "2026-01-01T00:00:00Z"
        try commit("first", at: date)
        try commit("second", at: date)
        XCTAssertEqual(try titles(), ["second", "first"])
        try commit("third", at: date)
        try commit("fourth", at: date)
        // Preserve Git order within each batch and the existing order across batches.
        let expected = ["second", "first", "fourth", "third"]
        XCTAssertEqual(try titles(), expected)
        XCTAssertEqual(try titles(), expected)
    }

    func testCommitCacheReusesOverlappingWindowsInDateOrder() throws {
        let base = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T00:00:00Z"))
        for i in [0, 1, 4, 3, 2, 5] {
            try commit("hour \(i)", at: "2026-01-01T0\(i):00:00Z")
        }
        let repo = try Repository.open(project)
        let oid = try git("rev-parse", "HEAD")
        let cache = CommitCache()
        func check(_ hours: Range<Int>, cached: Int) throws {
            let interval = DateInterval(start: base.addingTimeInterval(Double(hours.lowerBound * 3600)),
                                        duration: Double(hours.count * 3600))
            let expected = hours.reversed().map { "hour \($0)" }
            XCTAssertEqual(try cache.records(repo, oid: oid, email: nil, in: interval).map(\.title), expected)
            XCTAssertEqual(try cache.localRecords(repo, email: nil, in: interval).map(\.title), expected)
            XCTAssertEqual(cache.usage.entries, 1)
            XCTAssertEqual(cache.usage.details, cached)
        }
        try check(2..<4, cached: 2)
        try check(1..<5, cached: 4)
        try check(3..<4, cached: 4)
        try check(4..<6, cached: 2)
        try check(0..<1, cached: 1)
        try check(5..<6, cached: 1)
        try check(6..<6, cached: 1)
        try check(0..<6, cached: 6)
    }

    func testCommitCacheBudgetAndProjectRemovalDoNotTruncateResults() throws {
        try commit(String(repeating: "文", count: 2048))
        let repo = try Repository.open(project)
        let oid = try git("rev-parse", "HEAD")
        let interval = DateInterval(start: .distantPast, end: .distantFuture)
        let cache = CommitCache()
        _ = try cache.activity(repo, oid: oid, email: nil)
        let indexBytes = cache.usage.bytes
        XCTAssertGreaterThan(indexBytes, 0)
        for limit in [0, indexBytes] {
            let small = CommitCache(byteLimit: limit)
            XCTAssertEqual(try small.records(repo, oid: oid, email: nil, in: interval).map(\.oid), [oid])
            XCTAssertEqual(small.usage.details, 0)
            XCTAssertEqual(small.usage.bytes, limit)
        }
        let copy = root.appendingPathComponent("copy")
        try fm.copyItem(at: project, to: copy)
        let second = try Repository.open(copy)
        let single = CommitCache(byteLimit: indexBytes)
        _ = try single.activity(repo, oid: oid, email: nil)
        _ = try single.activity(second, oid: oid, email: nil)
        XCTAssertEqual(single.usage.entries, 1)
        single.remove(path: second.root.path)
        XCTAssertEqual(single.usage.entries, 0)
        _ = try cache.localRecords(repo, email: nil, in: interval)
        _ = try cache.localRecords(repo, email: repo.email(), in: interval)
        _ = try cache.localRecords(second, email: nil, in: interval)
        XCTAssertEqual(cache.usage.details, 3)
        cache.remove(path: repo.root.path)
        XCTAssertEqual(cache.usage.entries, 1)
        XCTAssertEqual(cache.usage.details, 1)
        cache.trimForBackground()
        XCTAssertEqual(cache.usage.entries, 1)
        XCTAssertEqual(cache.usage.details, 0)
        XCTAssertEqual(cache.usage.bytes, indexBytes)
        XCTAssertEqual(try cache.localRecords(second, email: nil, in: interval).map(\.oid), [oid])
        cache.removeAll()
        XCTAssertEqual(cache.usage.entries, 0)
        XCTAssertEqual(cache.usage.bytes, 0)
        XCTAssertEqual(cache.usage.details, 0)
        XCTAssertEqual(try cache.localRecords(second, email: nil, in: interval).map(\.oid), [oid])
    }
}
