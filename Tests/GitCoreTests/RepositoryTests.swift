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

    func testCancelledReadStopsGitAndLeavesOtherRequestsUsable() throws {
        let repo = try Repository.open(project)
        let token = GitReadCancellation()
        XCTAssertThrowsError(try token.perform {
            _ = try repo.status()
            token.cancel()
            _ = try repo.status()
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try token.perform { try repo.status() }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try repo.status().branch, "develop")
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

    func testCopyIncludesFullHashAndUnabridgedMessageFromSelectedCommit() throws {
        let message = "feat(core)!: 保留前缀和表情 🐿️\n\n第一行说明\n  缩进的第二行\n\nRefs: #42"
        try commit(message)
        let oid = try git("rev-parse", "HEAD")
        try commit("另一个提交")
        let repo = try Repository.open(project)
        XCTAssertEqual(try repo.clipboardText(oid: oid), oid + "\n" + message)
        XCTAssertThrowsError(try repo.clipboardText(oid: "--branches"))
        try git("commit", "--allow-empty", "--allow-empty-message", "-qm", "")
        let empty = try git("rev-parse", "HEAD")
        XCTAssertEqual(try repo.clipboardText(oid: empty), empty)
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
    private func sampleDay() throws -> DateInterval {
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-09-01T00:00:00Z"))
        return DateInterval(start: start, duration: 86400)
    }

    func testCommitCacheTracksSkewedFastForwardsRewritesAndAuthors() throws {
        let day = try sampleDay()
        let repo = try Repository.open(project)
        let cache = CommitCache()
        let mine = try repo.email()
        XCTAssertTrue(try cache.records(repo, oid: nil, email: nil, in: day).isEmpty)
        XCTAssertTrue(try cache.localRecords(repo, email: nil, in: day).isEmpty)
        XCTAssertThrowsError(try cache.records(repo, oid: "--branches", email: nil, in: day))
        try commit("morning", at: "2025-09-01T08:00:00Z")
        let base = try git("rev-parse", "HEAD")
        try commit("evening", at: "2025-09-01T22:00:00Z", email: "other@example.test")
        let first = try git("rev-parse", "HEAD")
        XCTAssertEqual(try cache.activity(repo, oid: first, email: nil).count(in: day), 2)
        XCTAssertEqual(try cache.records(repo, oid: first, email: nil, in: day).map(\.title), ["evening", "morning"])
        try commit("yesterday", at: "2025-08-31T11:00:00Z")
        try commit("noon", at: "2025-09-01T12:00:00Z")
        let second = try git("rev-parse", "HEAD")
        XCTAssertEqual(try cache.activity(repo, oid: second, email: nil).count(in: day), 3)
        let all = try cache.records(repo, oid: second, email: nil, in: day)
        XCTAssertEqual(all.map(\.title), ["evening", "noon", "morning"])
        let afternoon = DateInterval(start: day.start.addingTimeInterval(43200), end: day.end)
        XCTAssertEqual(try cache.records(repo, oid: second, email: nil, in: afternoon), Array(all.prefix(2)))
        XCTAssertEqual(try cache.records(repo, oid: second, email: mine, in: day).map(\.title), ["noon", "morning"])
        try git("switch", "-qc", "rewritten", base)
        try commit("rewrite", at: "2025-09-01T19:00:00Z")
        let rewrite = try git("rev-parse", "HEAD")
        XCTAssertEqual(try cache.records(repo, oid: rewrite, email: nil, in: day).map(\.title), ["rewrite", "morning"])
        XCTAssertEqual(try cache.records(repo, oid: base, email: nil, in: day).map(\.title), ["morning"])
    }

    func testCommitCacheInvalidatesOnLocalRefChangesAndShallowBoundaries() throws {
        let day = try sampleDay()
        let repo = try Repository.open(project)
        let cache = CommitCache()
        func titles() throws -> [String] { try cache.localRecords(repo, email: nil, in: day).map(\.title) }
        try commit("shared", at: "2025-09-01T01:00:00Z")
        try git("switch", "-qc", "topic")
        try commit("topic", at: "2025-09-01T02:00:00Z")
        XCTAssertEqual(try titles(), ["topic", "shared"])
        try git("switch", "-q", "develop")
        try commit("main", at: "2025-09-01T03:00:00Z")
        XCTAssertEqual(try titles(), ["main", "topic", "shared"])
        try git("branch", "-D", "topic")
        XCTAssertEqual(try titles(), ["main", "shared"])
        try git("switch", "-q", "--detach")
        try commit("temporary", at: "2025-09-01T04:00:00Z")
        XCTAssertEqual(try titles(), ["temporary", "main", "shared"])
        try git("update-ref", "refs/remotes/origin/topic", "HEAD")
        try git("switch", "-q", "develop")
        XCTAssertEqual(try titles(), ["main", "shared"])
        try write(".git/shallow", try git("rev-parse", "HEAD") + "\n")
        XCTAssertEqual(try titles(), ["main"])
        try fm.removeItem(at: project.appendingPathComponent(".git/shallow"))
        XCTAssertEqual(try titles(), ["main", "shared"])
    }

    func testLocalRecordsIncludeSharedCommitsOnceAcrossLocalBranches() throws {
        try commit("shared", at: "2025-09-01T00:00:00Z")
        try git("switch", "-qc", "feature/order")
        try commit("feature", at: "2025-09-01T12:00:00Z")
        try git("switch", "-q", "develop")
        try commit("develop", at: "2025-09-01T18:00:00Z")
        let repo = try Repository.open(project)
        let records = try repo.localRecords(email: nil, in: sampleDay())
        XCTAssertEqual(records.map(\.title), ["develop", "feature", "shared"])
        XCTAssertEqual(try repo.status().branch, "develop")
    }

    func testLocalRecordsIncludeDetachedHeadButExcludeRemoteAndStashRefs() throws {
        try commit("shared", at: "2025-09-01T00:00:00Z")
        try git("switch", "-q", "--detach")
        try commit("remote", at: "2025-09-01T01:00:00Z")
        try git("update-ref", "refs/remotes/origin/topic", "HEAD")
        try commit("stash", at: "2025-09-01T02:00:00Z")
        try git("update-ref", "refs/stash", "HEAD")
        try git("switch", "-q", "--detach", "develop")
        try commit("local", at: "2025-09-01T03:00:00Z")
        let repo = try Repository.open(project)
        XCTAssertEqual(try repo.localRecords(email: nil, in: sampleDay()).map(\.title), ["local", "shared"])
    }

    func testLocalRecordsOnUnbornBranchIncludeOnlyExistingLocalBranches() throws {
        let repo = try Repository.open(project)
        let day = try sampleDay()
        XCTAssertTrue(try repo.localRecords(email: nil, in: day).isEmpty)
        try commit("develop", at: "2025-09-01T00:00:00Z")
        try git("switch", "-q", "--orphan", "empty")
        XCTAssertEqual(try repo.localRecords(email: nil, in: day).map(\.title), ["develop"])
        XCTAssertThrowsError(try repo.records(oid: "--branches", email: nil, in: day))
    }

    func testCalendarStatisticsAndDrillDownUseSameAuthorAndLocalPeriod() throws {
        // The previous Sunday belongs to a different week and month.
        try commit("chore: previous", at: "2025-08-31T23:59:59+0800")
        try commit("fix: midnight", at: "2025-09-01T00:00:00+0800")
        try commit("feat: 周日", at: "2025-09-07T20:11:00+0800")
        try commit("docs: 其他作者", at: "2025-09-07T20:30:00+0800", email: "another@example.test")
        try commit("perf: 下周", at: "2025-09-08T00:00:00+0800")
        let repo = try Repository.open(project)
        let rev = try repo.status().oid
        let mine = try repo.email()
        let stats = try repo.activity(oid: rev, email: mine)
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2025-09-07T15:00:00Z"))
        let cal = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let summary = stats.overview(on: date, dates: cal)
        XCTAssertEqual(summary.map(\.total), [1, 2, 3])
        XCTAssertEqual(summary[1].counts, [1,0,0,0,0,0,1])
        XCTAssertEqual(summary[2].counts.count, 30)
        XCTAssertEqual(summary[2].activeDays, 3)
        let day = cal.interval(.day, at: date)
        XCTAssertEqual(try repo.records(oid: rev, email: mine, in: day).map(\.title), ["周日"])
        XCTAssertEqual(try repo.records(oid: rev, email: nil, in: day).count, 2)
        let week = cal.interval(.week, at: date)
        let month = cal.interval(.month, at: date)
        XCTAssertEqual(try repo.records(oid: rev, email: mine, in: week).map(\.title), ["周日", "midnight"])
        XCTAssertEqual(try repo.records(oid: rev, email: mine, in: month).map(\.title), ["下周", "周日", "midnight"])
        let custom = try XCTUnwrap(cal.interval(from: week.start, through: date))
        XCTAssertEqual(custom, week)
        XCTAssertEqual(try repo.localRecords(email: mine, in: custom).map(\.title), ["周日", "midnight"])
        XCTAssertEqual(try repo.localRecords(email: nil, in: custom).map(\.title), ["其他作者", "周日", "midnight"])
        XCTAssertEqual(try repo.records(oid: rev, email: nil, in: custom).map(\.title), ["其他作者", "周日", "midnight"])
        let early = try XCTUnwrap(cal.interval(from: Date(timeIntervalSince1970: -86400), through: date))
        XCTAssertEqual(try repo.records(oid: rev, email: mine, in: early).count, 3)
        let all = try repo.activity(oid: rev, email: nil)
        XCTAssertEqual(all.overview(on: date, dates: cal).map(\.total), [2,3,4])
    }

    func testCustomDatesIncludeBothLocalDaysAcrossDSTAndYearBoundaries() throws {
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let iso = ISO8601DateFormatter()
        let first = try XCTUnwrap(iso.date(from: "2024-03-10T07:59:59Z"))
        let last = try XCTUnwrap(iso.date(from: "2024-03-10T13:00:00Z"))
        XCTAssertEqual(dates.interval(from: first, through: last)?.duration, 47 * 3600)
        XCTAssertEqual(dates.interval(from: last, through: last), dates.interval(.day, at: last))
        XCTAssertNil(dates.interval(from: last, through: first))
        let newYear = try XCTUnwrap(iso.date(from: "2025-01-01T12:00:00Z"))
        XCTAssertEqual(dates.interval(from: newYear.addingTimeInterval(-86400), through: newYear)?.duration, 48 * 3600)
    }

    func testCalendarIncludesYearBoundariesLeapDaysAndDaylightSavings() throws {
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")))
        let iso = ISO8601DateFormatter()
        let march = try XCTUnwrap(iso.date(from: "2024-03-10T13:00:00Z"))
        let leap = try XCTUnwrap(iso.date(from: "2024-02-29T13:00:00Z"))
        let newYear = try XCTUnwrap(iso.date(from: "2025-01-01T12:00:00Z"))
        XCTAssertEqual(dates.interval(.day, at: march).duration, 23 * 3600)
        XCTAssertEqual(dates.days(.month, at: leap).count, 29)
        XCTAssertEqual(dates.days(.week, at: newYear).map { dates.calendar.component(.day, from: $0) }, [30,31,1,2,3,4,5])
    }
}

extension RepositoryTests {
    func testLegacyLibraryKeepsEditorAndPersistsIndependentTerminalChoice() throws {
        let file = root.appendingPathComponent("Projects.json")
        let legacy = #"{"paths":["/work/repo"],"selected":"/work/repo","mineOnly":false,"editor":"/Applications/Visual Studio Code.app"}"#
        try Data(legacy.utf8).write(to: file)
        var library = try Library.load(from: file)
        XCTAssertNil(library.terminal)
        XCTAssertNil(library.theme)
        XCTAssertNil(library.appearance)
        library.theme = "purple"
        library.appearance = "light"
        library.terminal = "/Applications/iTerm.app"
        try library.save(to: file)

        var restored = try Library.load(from: file)
        XCTAssertEqual(restored.terminal, "/Applications/iTerm.app")
        XCTAssertEqual(restored.theme, "purple")
        XCTAssertEqual(restored.appearance, "light")
        XCTAssertEqual(restored.editor, "/Applications/Visual Studio Code.app")
        XCTAssertEqual(restored.selected, "/work/repo")
        XCTAssertFalse(restored.mineOnly)
        restored.editor = "/Applications/Xcode.app"
        try restored.save(to: file)
        XCTAssertEqual(try Library.load(from: file).terminal, "/Applications/iTerm.app")
    }

    func testLibraryPersistsSelectionDeduplicatesAndOnlyRemovesTheBookmark() throws {
        let file = root.appendingPathComponent("preferences/Projects.json")
        var library = try Library.load(from: file)
        let repo = try Repository.open(project)
        library.add(repo)
        library.add(repo)
        library.mineOnly = false
        library.editor = "/Applications/Visual Studio Code.app"
        try library.save(to: file)
        var restored = try Library.load(from: file)
        XCTAssertEqual(restored.paths, [repo.root.path])
        XCTAssertEqual(restored.selected, repo.root.path)
        XCTAssertEqual(restored.editor, library.editor)
        XCTAssertFalse(restored.mineOnly)
        restored.remove(repo.root.path)
        XCTAssertTrue(restored.paths.isEmpty)
        XCTAssertNil(restored.selected)
        XCTAssertTrue(fm.fileExists(atPath: project.appendingPathComponent(".git").path))
        try Data("broken json".utf8).write(to: file)
        XCTAssertThrowsError(try Library.load(from: file))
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

    func testGroupedExportLabelsSubsetInTitleAndFilename() throws {
        try commit("更新页面", at: "2026-01-02T10:00:00+0800")
        let repo = try Repository.open(project)
        let records = try repo.history(oid: repo.status().oid, email: nil).records
        let groups = [ProjectCommits(path: repo.root.path, name: repo.name, email: nil, records: records)]
        let dates = LocalDates(timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let month = dates.interval(.month, at: try XCTUnwrap(records.first?.date))
        let subset = CommitExport(projects: groups, mineOnly: false, interval: month, dates: dates, isSubset: true)
        let all = CommitExport(projects: groups, mineOnly: false, interval: month, dates: dates)
        XCTAssertEqual(subset.filename, "所选项目_2026-01-01_2026-01-31.txt")
        XCTAssertTrue(subset.text().hasPrefix("所选项目 · 提交记录\n"))
        XCTAssertEqual(all.filename, "全部项目_2026-01-01_2026-01-31.txt")
        XCTAssertEqual(subset.text(), all.text().replacingOccurrences(of: "全部项目", with: "所选项目"))
    }
}
