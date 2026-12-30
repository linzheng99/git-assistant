import Foundation
import GitCore

/// Run blocking processes outside Swift's cooperative executor. The shared queue
/// bounds total concurrency even when status, history and statistics overlap.
enum Worker {
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "app.gitassistant.local.commands"
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .userInitiated
        return q
    }()

    static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let token = GitReadCancellation()
        let result: T = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    continuation.resume(with: Result { try token.perform { try autoreleasepool(invoking: body) } })
                }
            }
        } onCancel: { token.cancel() }
        try Task.checkCancellation()
        return result
    }

    static func snapshot(path: String, imported: ProjectSnapshot.Location?) async throws -> ProjectSnapshot {
        let location: ProjectSnapshot.Location
        if let imported, imported.repository.root.path == path {
            location = imported
        } else {
            location = try await run { try Repository.reopenForSnapshot(path) }
        }
        let repo = location.repository
        // Only start after validating the root. Each command owns its own
        // cancellation token and shares the same bounded queue as sidebar reads.
        async let state = run { try repo.status() }
        async let branches = run { try repo.branches() }
        async let email = run { try repo.email() }
        return try await ProjectSnapshot(location: location, state: state, branches: branches, email: email)
    }

    /// Queue only a few requests at once, restoring sidebar order after completion.
    static func map<Input: Sendable, Output: Sendable>(
        _ items: [Input], parallelism: Int = 3, _ transform: @escaping @Sendable (Input) throws -> Output
    ) async throws -> [Output] {
        try await withThrowingTaskGroup(of: (Int, Output).self) { group in
            var results: [(Int, Output)] = []
            let count = min(max(1, parallelism), items.count)
            for i in 0..<count {
                group.addTask { (i, try await run { try transform(items[i]) }) }
            }
            while let value = try await group.next() {
                try Task.checkCancellation()
                results.append(value)
                let i = count + results.count - 1
                if i < items.count { group.addTask { (i, try await run { try transform(items[i]) }) } }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
