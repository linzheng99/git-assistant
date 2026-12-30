import Foundation

public struct Repository: Hashable, Sendable {
    public let root: URL
    public var name: String { root.lastPathComponent }

    private static func checkDirectory(_ directory: URL) throws {
        var isDirectory: ObjCBool = false
        guard directory.isFileURL, FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw GitError("找不到项目目录，请检查路径或访问权限。")
        }
    }

    private static func resolvedRoot(_ path: String) throws -> Repository {
        guard path.hasPrefix("/") else { throw GitError("无法确认 Git 工作目录。") }
        return Repository(root: URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath())
    }

    public static func open(_ directory: URL) throws -> Repository {
        try checkDirectory(directory)
        return try resolvedRoot(GitProcess.run(in: directory, ["rev-parse", "--show-toplevel"]).line)
    }

    private func checkingRoot(_ path: String) throws -> Repository {
        guard root.path == path else { throw GitError("项目根目录已变化，请重新添加项目。") }
        return self
    }

    public static func reopen(_ path: String) throws -> Repository {
        try open(URL(fileURLWithPath: path, isDirectory: true)).checkingRoot(path)
    }

    package static func reopenForSnapshot(_ path: String) throws -> ProjectSnapshot.Location {
        try locate(URL(fileURLWithPath: path, isDirectory: true), expectedRoot: path)
    }

    /// A newly imported directory may be inside a worktree. Saved paths must
    /// instead pass reopenForSnapshot's exact root check on every refresh.
    package static func locate(_ directory: URL, expectedRoot: String? = nil) throws -> ProjectSnapshot.Location {
        try checkDirectory(directory)
        let paths = try GitProcess.run(in: directory, ["rev-parse", "--show-toplevel", "--absolute-git-dir"])
        let lines = paths.split(separator: 10, omittingEmptySubsequences: false)
        guard lines.count == 3, lines[2].isEmpty,
              lines[0].first == UInt8(ascii: "/"), lines[1].first == UInt8(ascii: "/") else {
            // Git prints these paths verbatim, so either one can contain a newline.
            let repository = try open(directory)
            if let expectedRoot { _ = try repository.checkingRoot(expectedRoot) }
            let path = try repository.git(["rev-parse", "--absolute-git-dir"]).line
            return .init(repository: repository, gitDirectory: URL(fileURLWithPath: path))
        }
        let repository = try resolvedRoot(lines[0].utf8String)
        if let expectedRoot { _ = try repository.checkingRoot(expectedRoot) }
        return .init(repository: repository, gitDirectory: URL(fileURLWithPath: lines[1].utf8String))
    }

    func git(_ args: [String], write: Bool = false) throws -> Data {
        try GitProcess.run(in: root, args, write: write)
    }
}
