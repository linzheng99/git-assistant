import Foundation

public struct Repository: Hashable, Sendable {
    public let root: URL
    public var name: String { root.lastPathComponent }

    public static func open(_ directory: URL) throws -> Repository {
        var isDirectory: ObjCBool = false
        guard directory.isFileURL, FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw GitError("找不到项目目录，请检查路径或访问权限。")
        }
        let path = try GitProcess.run(in: directory, ["rev-parse", "--show-toplevel"]).line
        guard path.hasPrefix("/") else { throw GitError("无法确认 Git 工作目录。") }
        return Repository(root: URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath())
    }

    func git(_ args: [String], write: Bool = false) throws -> Data {
        try GitProcess.run(in: root, args, write: write)
    }
}
