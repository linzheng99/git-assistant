import Foundation

public struct FileChange: Equatable, Sendable {
    public let code: String
    public let path: String
    public let previousPath: String?
    public var isConflict: Bool { code.contains("U") || ["AA", "DD"].contains(code) }
    public var label: String {
        if isConflict { return "冲突" }
        if code == "??" { return "未跟踪" }
        if code.contains("R") { return "重命名" }
        if code.contains("D") { return "已删除" }
        if code.contains("A") { return "已添加" }
        if code.first != "." && code.last != "." { return "部分暂存" }
        return code.first == "." ? "已修改" : "已暂存"
    }
    public var location: String {
        if code == "??" { return "工作区" }
        if isConflict { return "需解决冲突" }
        if code.first == "." { return "工作区" }
        return code.last == "." ? "暂存区" : "暂存区及工作区"
    }
}

public struct WorkingState: Equatable, Sendable {
    public let branch: String?
    public let oid: String?
    public let changes: [FileChange]

    public var title: String {
        if let branch { return branch }
        return "HEAD · " + String((oid ?? "").prefix(7))
    }
}

extension Repository {
    /// Porcelain v2 uses one record for both index and worktree, and an extra
    /// NUL-terminated field for the original path in a rename.
    public func status() throws -> WorkingState {
        let data = try git(["status", "--porcelain=v2", "-z", "--branch", "--no-ahead-behind",
                            "--untracked-files=all", "--ignore-submodules=none", "--renames"])
        let invalid = GitError("无法识别仓库状态，请检查 Git 版本或仓库。")
        var records = data.split(separator: 0).makeIterator()
        var head: String?, revision: String?
        var changes: [FileChange] = []
        while let record = records.next() {
            let text = record.utf8String
            if text.hasPrefix("# branch.oid ") { revision = String(text.dropFirst(13)); continue }
            if text.hasPrefix("# branch.head ") { head = String(text.dropFirst(14)); continue }
            if text.hasPrefix("# ") || text.hasPrefix("! ") { continue }
            if text.hasPrefix("? ") {
                changes.append(FileChange(code: "??", path: String(text.dropFirst(2)), previousPath: nil))
                continue
            }
            let count: Int
            switch text.first {
            case "1": count = 8
            case "2": count = 9
            case "u": count = 10
            default: throw invalid
            }
            let fields = text.split(separator: " ", maxSplits: count, omittingEmptySubsequences: false)
            guard fields.count == count + 1, fields[1].count == 2 else { throw invalid }
            var previous: String?
            if count == 9 {
                guard let old = records.next() else { throw invalid }
                previous = old.utf8String
            }
            changes.append(FileChange(code: String(fields[1]), path: String(fields[count]), previousPath: previous))
        }
        guard let head, let revision else { throw invalid }
        return WorkingState(branch: head == "(detached)" ? nil : head,
                            oid: revision == "(initial)" ? nil : revision, changes: changes)
    }
}
