import XCTest
import GitCore

final class RepositoryTests: XCTestCase {
    var root: URL!
    var project: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("GitAssistant-\(UUID())")
        project = root.appendingPathComponent("我的项目 $(not-shell); ' x")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "develop")
        try git("config", "user.name", "Test User")
        try git("config", "user.email", "me@example.test")
    }

    override func tearDownWithError() throws {
        if let root { try fm.removeItem(at: root) }
    }

    @discardableResult
    func git(_ args: String..., at date: String? = nil, email: String? = nil) throws -> String {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.currentDirectoryURL = project
        task.arguments = args
        var env = ["PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1",
                   "GIT_CONFIG_GLOBAL": "/dev/null", "LC_ALL": "C"]
        env["GIT_COMMITTER_DATE"] = date
        env["GIT_AUTHOR_DATE"] = date
        env["GIT_AUTHOR_EMAIL"] = email
        task.environment = env
        task.standardOutput = output
        task.standardError = FileHandle.standardError
        try task.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        task.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        guard task.terminationStatus == 0 else { throw NSError(domain: text, code: 1) }
        return text
    }

    func write(_ path: String, _ text: String = "first\n") throws {
        try Data(text.utf8).write(to: project.appendingPathComponent(path))
    }

    func testOpenResolvesProjectRootAndRejectsOrdinaryFolder() throws {
        let sub = project.appendingPathComponent("src")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let repo = try Repository.open(sub)
        XCTAssertEqual(repo.root.path, project.resolvingSymlinksInPath().path)
        XCTAssertEqual(repo.name, project.lastPathComponent)
        XCTAssertThrowsError(try Repository.open(root))
    }
}

extension RepositoryTests {
    func testStatusReportsEachFileOnceIncludingRenameAndUntracked() throws {
        let repo = try Repository.open(project)
        let initial = try repo.status()
        XCTAssertNil(initial.oid)
        XCTAssertEqual(initial.branch, "develop")
        XCTAssertTrue(initial.changes.isEmpty)

        try write("old name.txt")
        try write("both.txt")
        try git("add", "-A")
        try git("commit", "-qm", "Initial")
        try git("mv", "old name.txt", "新 名字.txt")
        try write("both.txt", "staged")
        try git("add", "both.txt")
        try write("both.txt", "worktree")
        try write("new\nline")
        let state = try repo.status()
        XCTAssertEqual(state.oid, try git("rev-parse", "HEAD"))
        XCTAssertEqual(state.changes.count, 3)
        XCTAssertEqual(state.changes.first { $0.path == "新 名字.txt" }?.previousPath, "old name.txt")
        XCTAssertEqual(state.changes.first { $0.path == "both.txt" }?.code, "MM")
        XCTAssertEqual(state.changes.first { $0.path == "new\nline" }?.code, "??")
    }
}
