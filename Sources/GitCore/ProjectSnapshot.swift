import Foundation

public struct ProjectSnapshot: Sendable {
    public let repository: Repository
    public let state: WorkingState
    public let branches: [Branch]
    public let email: String?
    public let gitDirectory: URL

    public static func read(path: String) throws -> ProjectSnapshot {
        let repository = try Repository.reopen(path)
        let state = try repository.status()
        let branches = try repository.branches()
        let gitDirectory = try repository.git(["rev-parse", "--absolute-git-dir"]).line
        return ProjectSnapshot(repository: repository, state: state, branches: branches,
                               email: try repository.email(), gitDirectory: URL(fileURLWithPath: gitDirectory))
    }

    public func revision(preview ref: String?) -> String? {
        guard let ref else { return state.oid }
        return branches.first { $0.ref == ref }?.oid
    }
}

extension Repository {
    public static func reopen(_ path: String) throws -> Repository {
        let repository = try open(URL(fileURLWithPath: path, isDirectory: true))
        guard repository.root.path == path else { throw GitError("项目根目录已变化，请重新添加项目。") }
        return repository
    }
}
