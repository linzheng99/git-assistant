import Foundation

public struct ProjectSnapshot: Sendable {
    public let repository: Repository
    public let state: WorkingState
    public let branches: [Branch]
    public let email: String?
    public let gitDirectory: URL

    package struct Location: Sendable {
        package let repository: Repository
        let gitDirectory: URL
    }

    package init(location: Location, state: WorkingState, branches: [Branch], email: String?) {
        repository = location.repository
        gitDirectory = location.gitDirectory
        self.state = state
        self.branches = branches
        self.email = email
    }

    public static func read(path: String) throws -> ProjectSnapshot {
        let location = try Repository.reopenForSnapshot(path)
        let repository = location.repository
        return try ProjectSnapshot(location: location, state: repository.status(),
                                   branches: repository.branches(), email: repository.email())
    }

    public func revision(preview ref: String?) -> String? {
        guard let ref else { return state.oid }
        return branches.first { $0.ref == ref }?.oid
    }
}
