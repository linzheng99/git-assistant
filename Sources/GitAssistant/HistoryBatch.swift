import Foundation
import GitCore

/// Keep Git's exact traversal order (including merges and author filters).
/// Only the unread portion of the current batch is speculative.
struct HistoryBatch: Sendable {
    static let pageSize = 80
    static let batchSize = 8 * pageSize
    var records = [Commit]()
    var pending: ArraySlice<Commit> = []
    var hasMore = false

    static func canRetain(_ records: [Commit]) -> Bool {
        guard records.count <= batchSize else { return false }
        let cost = records.reduce(0) {
            $0 + 256 + $1.author.utf8.count + $1.email.utf8.count + 2 * $1.subject.utf8.count
        }
        return cost <= 1 << 20
    }

    static func read(_ repo: Repository, oid: String?, email: String?, offset: Int, count: Int) throws -> Self {
        var batch = HistoryBatch()
        var batchLimit = offset > 0 ? batchSize : count
        while batch.records.count < count {
            let start = offset + batch.records.count
            let remaining = count - batch.records.count
            let limit = offset > 0 ? batchLimit : min(remaining, batchLimit)
            let page: HistoryPage
            do {
                page = try repo.historyBatch(oid: oid, email: email, offset: start, limit: limit)
            } catch let error as GitError where limit > pageSize && error.exceededOutputLimit {
                // Large subjects can exhaust Git's output budget. Retry this same
                // offset with the standard read limit, then a single visible page.
                batchLimit = limit > 5000 ? 5000 : pageSize
                continue
            }
            if page.records.count <= remaining {
                if batch.records.isEmpty { batch.records = page.records }
                else { batch.records.append(contentsOf: page.records) }
                batch.hasMore = page.hasMore
            } else {
                batch.records.append(contentsOf: page.records.prefix(remaining))
                if canRetain(page.records) { batch.pending = page.records.dropFirst(remaining) }
                batch.hasMore = page.hasMore || batch.pending.isEmpty
            }
            if !batch.hasMore { break }
        }
        return batch
    }
}
