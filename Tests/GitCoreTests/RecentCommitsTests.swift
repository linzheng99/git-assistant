import XCTest
import GitCore

extension RepositoryTests {
    func testRecentCommitsFollowLiveHEADAndFilterBeforeLimiting() throws {
        let repo = try Repository.open(project)
        XCTAssertTrue(try repo.recentCommits(in: .branch(preview: nil), email: nil).isEmpty)
        XCTAssertTrue(try repo.recentCommits(in: .localBranches, email: nil).isEmpty)
        for index in 0..<12 { try commit("我的提交 \(index)") }
        try commit("其他作者", email: "other@example.test")
        let mine = try repo.recentCommits(in: .branch(preview: nil), email: "me@example.test")
        XCTAssertEqual(mine.map(\.subject), (2...11).reversed().map { "我的提交 \($0)" })
        let all = try repo.recentCommits(in: .branch(preview: nil), email: nil)
        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(all.first?.subject, "其他作者")
        try commit("外部新提交")
        XCTAssertEqual(try repo.recentCommits(in: .branch(preview: nil), email: nil).first?.subject, "外部新提交")
    }

    func testRecentCommitsRespectPreviewsAndIncludeDetachedHEADInLocalScope() throws {
        let repo = try Repository.open(project)
        try commit("共同起点")
        try git("switch", "-qc", "feature/menu")
        try commit("预览")
        try git("switch", "-q", "develop")
        try commit("当前分支")
        let preview = try repo.recentCommits(in: .branch(preview: "refs/heads/feature/menu"), email: nil)
        XCTAssertEqual(preview.map(\.subject), ["预览", "共同起点"])
        XCTAssertEqual(try git("branch", "--show-current"), "develop")
        for bad in ["--all", "HEAD~1", "refs/heads/feature/menu~1", "refs/heads/missing"] {
            XCTAssertThrowsError(try repo.recentCommits(in: .branch(preview: bad), email: nil))
        }
        try git("switch", "--detach", "-q")
        try commit("游离提交")
        let all = try repo.recentCommits(in: .localBranches, email: nil)
        XCTAssertEqual(all.map(\.subject).sorted(), ["共同起点", "预览", "当前分支", "游离提交"].sorted())
    }
}
