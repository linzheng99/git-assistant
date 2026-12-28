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

extension RepositoryTests {
    func commit(_ title: String, at date: String? = nil, email: String? = nil) throws {
        try git("add", "-A")
        try git("commit", "--allow-empty", "-qm", title, at: date, email: email)
    }

    func testBranchPreviewReadsOnlySelectedBranchAndRespectsAuthor() throws {
        try commit("chore: 基础提交")
        try git("switch", "-qc", "feature/order")
        try commit("feat(order)!: 订单列表")
        try commit("fix: 同事的提交", email: "not-me@example.test")
        try git("switch", "-q", "develop")
        try git("update-ref", "refs/remotes/origin/develop", "HEAD")
        try git("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/develop")
        let repo = try Repository.open(project)
        let list = try repo.branches()
        XCTAssertEqual(list.map(\.name), ["develop", "feature/order", "origin/develop"])
        XCTAssertTrue(list[2].remote)
        let mine = try repo.email()
        XCTAssertEqual(mine, "me@example.test")
        let original = try repo.status()
        let preview = try repo.history(oid: list[1].oid, email: mine, limit: 1)
        XCTAssertEqual(preview.records.map(\.title), ["订单列表"])
        XCTAssertEqual(preview.records.first?.kind, "feat")
        XCTAssertTrue(preview.hasMore)
        let next = try repo.history(oid: list[1].oid, email: mine, offset: 1, limit: 1)
        XCTAssertEqual(next.records.map(\.title), ["基础提交"])
        XCTAssertFalse(next.hasMore)
        let everyone = try repo.history(oid: list[1].oid, email: nil)
        XCTAssertEqual(everyone.records.count, 3)
        XCTAssertEqual(everyone.records.first?.author, "Test User")
        XCTAssertEqual(try repo.status(), original)
        XCTAssertEqual(try repo.history(oid: original.oid, email: nil).records.count, 1)
    }
}

extension RepositoryTests {
    func branchPair() throws -> (Repository, Branch) {
        try write("受保护.txt", "base")
        try write("untouched.txt", "base")
        try commit("initial")
        try git("switch", "-qc", "feature/order")
        try write("受保护.txt", "target")
        try write("new target.txt")
        try commit("feat: 订单")
        try git("switch", "-q", "develop")
        let repo = try Repository.open(project)
        return (repo, try XCTUnwrap(repo.branches().first { $0.name == "feature/order" }))
    }

    func testSwitchRequiresConfirmationAndRetainsUnrelatedChanges() throws {
        let (repo, branch) = try branchPair()
        try write("untouched.txt", "local edit")
        try write("本地未跟踪")
        let plan = try repo.planSwitch(to: branch)
        XCTAssertEqual(plan.state.changes.count, 2)
        XCTAssertThrowsError(try repo.apply(plan, confirmed: false))
        XCTAssertEqual(try repo.status().branch, "develop")
        try repo.apply(plan, confirmed: true)
        let state = try repo.status()
        XCTAssertEqual(state.branch, "feature/order")
        XCTAssertEqual(state.changes.count, 2)
        XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("untouched.txt")), "local edit")
        XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("受保护.txt")), "target")
    }

    func testSwitchReportsOverlappingTrackedAndUntrackedPathsWithoutChangingFiles() throws {
        let (repo, branch) = try branchPair()
        try write("受保护.txt", "working version")
        try write("new target.txt", "my version")
        let before = try repo.status()
        XCTAssertThrowsError(try repo.planSwitch(to: branch)) { error in
            XCTAssertTrue(error.localizedDescription.contains("受保护.txt"))
            XCTAssertTrue(error.localizedDescription.contains("new target.txt"))
        }
        XCTAssertEqual(try repo.status(), before)
        XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("new target.txt")), "my version")
    }
}

extension RepositoryTests {
    func testRemoteTrackingCreationNeedsConfirmationAndNeverResetsLocalBranch() throws {
        let (repo, branch) = try branchPair()
        try git("remote", "add", "origin", root.appendingPathComponent("offline.git").path)
        try git("update-ref", "refs/remotes/origin/team/qa", branch.oid)
        let remote = try XCTUnwrap(repo.branches().first { $0.remote })
        let plan = try repo.planSwitch(to: remote)
        XCTAssertTrue(plan.requiresConfirmation)
        XCTAssertThrowsError(try repo.apply(plan, confirmed: false))
        try repo.apply(plan, confirmed: true)
        XCTAssertEqual(try repo.status().branch, "team/qa")
        XCTAssertEqual(try git("rev-parse", "--abbrev-ref", "@{u}"), "origin/team/qa")
        try git("switch", "-q", "develop")
        XCTAssertThrowsError(try repo.planSwitch(to: remote))
        XCTAssertEqual(try repo.status().branch, "develop")
    }

    func testIgnoredFileIsNotOverwrittenAndStalePlansAreRejected() throws {
        let (repo, branch) = try branchPair()
        let plan = try repo.planSwitch(to: branch)
        try write("other.txt", "a local change since preview")
        XCTAssertThrowsError(try repo.apply(plan, confirmed: true))
        try write(".git/info/exclude", "new target.txt\n")
        try write("new target.txt", "ignored")
        let updated = try repo.planSwitch(to: branch)
        XCTAssertEqual(updated.state.changes.map(\.path), ["other.txt"])
        XCTAssertThrowsError(try repo.apply(updated, confirmed: true))
        XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("new target.txt")), "ignored")
        XCTAssertEqual(try repo.status().branch, "develop")
    }

    func testCleanSwitchSkipsPostCheckoutHook() throws {
        let (repo, branch) = try branchPair()
        try write(".git/hooks/post-checkout", "#!/bin/sh\ntouch hook-ran\n")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: project.appendingPathComponent(".git/hooks/post-checkout").path)
        let plan = try repo.planSwitch(to: branch)
        try repo.apply(plan, confirmed: false)
        XCTAssertFalse(fm.fileExists(atPath: project.appendingPathComponent("hook-ran").path))
        XCTAssertEqual(try repo.status().branch, branch.name)
    }
}

extension RepositoryTests {
    func testProjectSnapshotKeepsTheWorkingBranchWhilePreviewingAndRejectsNestedReplacement() throws {
        let (repo, target) = try branchPair()
        let view = try ProjectSnapshot.read(path: repo.root.path)
        XCTAssertEqual(view.state.branch, "develop")
        XCTAssertEqual(view.revision(preview: target.ref), target.oid)
        XCTAssertEqual(view.revision(preview: nil), view.state.oid)
        XCTAssertNil(view.revision(preview: "refs/heads/missing"))
        let nested = project.appendingPathComponent("sub")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ProjectSnapshot.read(path: nested.path))
    }
}
