import Foundation

/// Session-only index. No repository data is written to disk. Each query uses immutable
/// tips, so a concurrent checkout can never mix the new branch with the old results.
public final class CommitCache: @unchecked Sendable {
    private struct Key: Hashable {
        let repo: Repository
        let email: String?
        let local: Bool
    }

    private struct Stamp {
        let second: Int64
        let offset: Int
    }

    private struct Entry {
        var tips: Set<String> = []
        var raw = [UInt8]()
        var index = [Stamp]()
        var activity = Activity()
        var details = [String: Commit]()
        var detailCost = 0
        var cost: Int { raw.count + index.count * 24 + detailCost + tips.count * 128 + 512 }

        // Collect only the timestamp and full ID. Message and author fields are loaded
        // for visible ranges, never for the entire graph just to draw an overview.
        mutating func append(_ data: Data, width: Int) throws {
            guard !data.isEmpty else { return }
            var i = raw.count
            raw.append(contentsOf: data)
            index.reserveCapacity(index.count + data.count / (width + 12))
            while i < raw.count {
                var instant: Int64 = 0
                let start = i
                while i < raw.count, raw[i] != 32 {
                    guard (48...57).contains(raw[i]), instant < 1_000_000_000_000 else {
                        throw GitError("提交时间格式错误。")
                    }
                    instant = instant * 10 + Int64(raw[i] - 48)
                    i += 1
                }
                guard i > start, i + width + 1 < raw.count, raw[i + width + 1] == 0 else {
                    throw GitError("无法识别提交索引。")
                }
                index.append(Stamp(second: instant, offset: i + 1))
                i += width + 2
            }
            index.sort { $0.second == $1.second ? $0.offset > $1.offset : $0.second < $1.second }
            activity = Activity(sortedSeconds: index.map(\.second))
        }

        mutating func read(_ repo: Repository, in interval: DateInterval) throws -> [Commit] {
            guard let width = tips.first?.utf8.count else { return [] }
            let start = activity.firstIndex(at: interval.start), end = activity.firstIndex(at: interval.end)
            var records = [Commit]()
            records.reserveCapacity(end - start)
            // Limit both the command line and the number of decoded objects per Git process.
            for upper in stride(from: end, to: start, by: -1024) {
                try GitReadCancellation.current?.check()
                let ids = index[max(start, upper-1024)..<upper].reversed().map {
                    String(decoding: raw[$0.offset..<($0.offset + width)], as: UTF8.self)
                }
                let missing = ids.filter { details[$0] == nil }
                var fresh = [String: Commit]()
                if !missing.isEmpty {
                    let fetched = try repo.commits(scope: .revisions(missing), email: nil, options: ["--no-walk=unsorted"])
                    for record in fetched { fresh[record.oid] = record }
                }
                for id in ids {
                    guard let record = details[id] ?? fresh[id] else { throw GitError("仓库已变化，请刷新项目。") }
                    records.append(record)
                }
                if end - start <= 8192 {
                    for record in fresh.values {
                        details[record.oid] = record
                        detailCost += 384 + record.author.utf8.count + record.email.utf8.count + record.subject.utf8.count * 2
                    }
                    if detailCost > 4 << 20 { details = [:]; detailCost = 0 }
                }
            }
            return records
        }
    }

    private let lock = NSLock()
    private let byteLimit: Int
    private var entries = [Key: Entry]()
    private var order = [Key]()
    private var bytes = 0

    public init(byteLimit: Int = 40 << 20) { self.byteLimit = max(0, byteLimit) }

    private func lookup(_ key: Key, tips: Set<String>) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        let other = Key(repo: key.repo, email: key.email, local: !key.local)
        let source = entries[other]?.tips == tips ? other : key
        guard let entry = entries[source] else { return nil }
        order.removeAll { $0 == source }
        order.append(source)
        return entry
    }

    private func store(_ entry: Entry, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        func remove(_ k: Key) {
            if let previous = entries.removeValue(forKey: k) { bytes -= previous.cost }
            order.removeAll { $0 == k }
        }
        remove(key)
        guard entry.cost <= byteLimit else { return }
        let other = Key(repo: key.repo, email: key.email, local: !key.local)
        if entries[other]?.tips == entry.tips { remove(other) }
        while bytes + entry.cost > byteLimit, let oldest = order.first { remove(oldest) }
        entries[key] = entry
        bytes += entry.cost
        order.append(key)
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        entries = [:]; order = []; bytes = 0
    }

    /// Prefix branch tips with ^ to distinguish them from replacement refs in one
    /// rev-parse call. A shallow boundary, graft or replacement can change reachability
    /// without changing the tip. In those cases use Git's normal uncached traversal.
    private func tips(_ repo: Repository, oid: String?) throws -> Set<String>? {
        if let oid, !Repository.isOID(oid) { throw GitError("分支提交标识无效，请刷新项目。") }
        var args = ["rev-parse", "--path-format=absolute", "--git-common-dir", "--is-shallow-repository",
                    "--revs-only", "--glob=refs/replace/*"]
        if oid == nil { args += ["--not", "--branches", "HEAD"] }
        let lines = try repo.git(args).line.components(separatedBy: "\n")
        guard lines.count >= 2, lines[1] == "false",
              !FileManager.default.fileExists(atPath: lines[0] + "/info/grafts") else { return nil }
        var result = Set<String>()
        for line in lines.dropFirst(2) {
            let id = String(line.dropFirst())
            guard line.hasPrefix("^"), Repository.isOID(id) else { return nil }
            result.insert(id)
            if result.count > 512 { return nil }
        }
        if let oid { result.insert(oid) }
        return result
    }

    private func load(_ key: Key, oid: String?) throws -> Entry? {
        let repo = key.repo
        guard let tips = try tips(repo, oid: oid) else { return nil }
        guard let first = tips.first else { return Entry() }
        let previous = lookup(key, tips: tips)
        if let previous, previous.tips == tips { return previous }
        var entry = Entry()
        var revisions = tips
        var options = [String]()
        if let previous {
            let added = tips.subtracting(previous.tips)
            let removed = previous.tips.subtracting(tips)
            if added.count == 1, let new = added.first, removed.count <= 1 {
                var extending = true
                if let old = removed.first {
                    do { _ = try repo.git(["merge-base", "--is-ancestor", old, new]) }
                    catch is GitError { extending = false }
                }
                if extending {
                    entry = previous
                    revisions = added
                    options = previous.tips.map { "^" + $0 }
                }
            }
        }
        let args = try repo.logArguments(scope: .revisions(revisions.sorted()), email: key.email,
                                         format: "%ct %H", options: options)
        do {
            let data = try repo.git(args)
            try entry.append(data, width: first.utf8.count)
        } catch let error as GitError where error.code == GitError.outputLimit { return nil }
        entry.tips = tips
        return entry
    }

    public func activity(_ repo: Repository, oid: String?, email: String?) throws -> Activity {
        guard let oid else { return Activity() }
        let key = Key(repo: repo, email: email, local: false)
        guard let entry = try load(key, oid: oid) else { return try repo.activity(oid: oid, email: email) }
        store(entry, for: key)
        return entry.activity
    }

    public func records(_ repo: Repository, oid: String?, email: String?, in interval: DateInterval) throws -> [Commit] {
        guard let oid else { return [] }
        let key = Key(repo: repo, email: email, local: false)
        guard var entry = try load(key, oid: oid) else { return try repo.records(oid: oid, email: email, in: interval) }
        let records = try entry.read(repo, in: interval)
        store(entry, for: key)
        return records
    }

    public func localRecords(_ repo: Repository, email: String?, in interval: DateInterval) throws -> [Commit] {
        let key = Key(repo: repo, email: email, local: true)
        guard var entry = try load(key, oid: nil) else { return try repo.localRecords(email: email, in: interval) }
        let records = try entry.read(repo, in: interval)
        store(entry, for: key)
        return records
    }
}
