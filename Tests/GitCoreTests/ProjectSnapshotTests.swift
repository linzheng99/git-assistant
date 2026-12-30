import XCTest
import GitCore

extension RepositoryTests {
    func testImportSubdirectoryResolvesRootButCannotReopenAsSavedProject() throws {
        let folder = project.appendingPathComponent("sub folder", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let location = try Repository.locate(folder)
        XCTAssertEqual(location.repository, try Repository.open(project))
        XCTAssertThrowsError(try Repository.reopenForSnapshot(folder.resolvingSymlinksInPath().path))
    }

    func testProjectSnapshotPreservesNewlinePathsAndRejectsSymlinkReplacement() throws {
        let original = try Repository.open(project).root
        let moved = root.appendingPathComponent("project\nwith newline")
        try fm.moveItem(at: project, to: moved)
        project = moved
        try fm.createSymbolicLink(at: original, withDestinationURL: moved)
        let repo = try Repository.open(original)
        XCTAssertThrowsError(try Repository.reopen(original.path))
        XCTAssertThrowsError(try ProjectSnapshot.read(path: original.path))
        let snapshot = try ProjectSnapshot.read(path: repo.root.path)
        XCTAssertEqual(snapshot.repository, repo)
        XCTAssertEqual(snapshot.gitDirectory.path, try git("rev-parse", "--absolute-git-dir"))
    }

    func testProjectSnapshotResolvesLinkedWorktreeGitDirectory() throws {
        try commit("initial")
        let worktree = root.appendingPathComponent("linked worktree")
        try git("worktree", "add", "--detach", "-q", worktree.path)
        project = worktree
        let snapshot = try ProjectSnapshot.read(path: worktree.resolvingSymlinksInPath().path)
        XCTAssertEqual(snapshot.gitDirectory.path, try git("rev-parse", "--absolute-git-dir"))
        XCTAssertEqual(snapshot.state.oid, try git("rev-parse", "HEAD"))
    }
}
