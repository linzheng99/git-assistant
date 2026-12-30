extension Repository {
    public enum RecentScope: Sendable {
        case branch(preview: String?)
        case localBranches
    }

    public static let recentLimit = 10

    /// Resolve the ref at menu-open time, even when the main window has paused its reads.
    public func recentCommits(in scope: RecentScope, email: String?) throws -> [Commit] {
        let source: LogScope
        switch scope {
        case .localBranches:
            source = .localBranches
        case .branch(let preview):
            let oid: String
            if let ref = preview {
                guard ref.hasPrefix("refs/heads/") || ref.hasPrefix("refs/remotes/") else {
                    throw GitError("预览分支无效，请重新选择分支。")
                }
                oid = try git(["show-ref", "--verify", "--hash", ref]).line
            } else {
                do { oid = try git(["rev-parse", "--verify", "--quiet", "HEAD"]).line }
                catch let error as GitError where error.code == 1 { return [] }
            }
            source = .revision(oid)
        }
        return try commits(scope: source, email: email, options: ["-n", String(Self.recentLimit)])
    }
}
