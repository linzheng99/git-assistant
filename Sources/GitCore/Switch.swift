import Foundation

public struct SwitchPlan: Equatable, Sendable {
    public let repository: Repository
    public let state: WorkingState
    public let target: Branch
    public var requiresConfirmation: Bool { !state.changes.isEmpty || target.remote || state.branch == nil }
}

extension Repository {
    public func planSwitch(to target: Branch) throws -> SwitchPlan {
        guard try Self.open(root) == self else { throw GitError("项目根目录已变化，请重新添加项目。") }
        let state = try status()
        let refs = try branches()
        guard refs.contains(target) else { throw GitError("目标分支已变化，请刷新后重新选择。") }
        guard !target.localName.hasPrefix("-"), !["", "@", "HEAD"].contains(target.localName) else {
            throw GitError("此分支名称需在终端中手动切换。")
        }
        if target.remote {
            let matches = try git(["remote"]).utf8String.split(separator: "\n").filter {
                target.name.hasPrefix(String($0) + "/")
            }
            guard matches.count == 1, matches.first?.contains("/") == false else {
                throw GitError("无法唯一确认远程仓库，仍可查看该分支的记录。")
            }
            if refs.contains(where: { !$0.remote && $0.name.caseInsensitiveCompare(target.localName) == .orderedSame }) {
                throw GitError("本地已有同名分支「\(target.localName)」，请选择本地分支或仅查看记录。")
            }
        }
        guard target.name != state.branch else { throw GitError("已经在当前分支。") }
        let conflicts = state.changes.filter(\.isConflict).map(\.path)
        guard conflicts.isEmpty else {
            throw GitError("请先解决当前分支上的冲突。", detail: conflicts.joined(separator: "\n"))
        }
        if !state.changes.isEmpty {
            guard let head = state.oid else { throw GitError("当前分支尚无提交，请先妥善保存本地改动。") }
            let diff = try git(["diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", "--no-textconv",
                                "--ignore-submodules=none", head, target.oid, "--"])
            let collisions = Self.overlap(changes: state.changes, diff: diff)
            guard collisions.isEmpty else {
                throw GitError("以下文件与目标分支的变化重叠，已取消切换。请先保存改动。",
                               detail: collisions.joined(separator: "\n"))
            }
        }
        return SwitchPlan(repository: self, state: state, target: target)
    }

    // Consider file/directory collisions as well, including case-only changes on APFS.
    private static func overlap(changes: [FileChange], diff: Data) -> [String] {
        func parents(_ path: String) -> [String] {
            path.indices.filter { path[$0] == "/" }.map { String(path[..<$0]) }
        }
        var paths = Set<String>(), directories = Set<String>()
        for path in changes.flatMap({ [$0.previousPath, $0.path].compactMap { $0 } }) {
            paths.insert(path.lowercased())
            directories.formUnion(parents(path.lowercased()))
        }
        var collisions = [String]()
        for bytes in diff.split(separator: 0) {
            let path = bytes.utf8String.lowercased()
            if paths.contains(path) || directories.contains(path) || parents(path).contains(where: paths.contains) {
                collisions.append(bytes.utf8String)
            }
        }
        return collisions
    }

    public func apply(_ plan: SwitchPlan, confirmed: Bool) throws {
        guard !plan.requiresConfirmation || confirmed else {
            throw GitError("请确认后再切换分支。")
        }
        guard plan.repository == self, try planSwitch(to: plan.target) == plan else {
            throw GitError("项目状态已变化，已取消切换。请刷新后重试。")
        }
        var args = ["switch", "--no-guess", "--no-overwrite-ignore", "--no-recurse-submodules"]
        if plan.target.remote {
            args += ["--track", "-c", plan.target.localName, "--", plan.target.ref]
        } else {
            args += ["--", plan.target.name]
        }
        _ = try git(args, write: true)
    }
}
