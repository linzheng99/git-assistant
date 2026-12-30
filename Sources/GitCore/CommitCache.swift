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
        // Fixed-width IDs in the same ascending order as Activity's timestamps.
        // Parsing offsets and the raw log need only live until the merge completes.
        var ids = [UInt8]()
        var activity = Activity()
        var detailRange = 0..<0
        var details = [Commit]() // newest first, shared with the displayed range
        var detailCost = 0
        var indexCost: Int { ids.capacity + activity.sorted.capacity * 8 + tips.count * 128 + 512 }
        var cost: Int { indexCost + detailCost }

        mutating func discardDetails() {
            detailRange = 0..<0
            details = []
            detailCost = 0
        }

        mutating func append(_ data: Data, width: Int) throws {
            guard !data.isEmpty else { return }
            try data.withUnsafeBytes { raw in try merge(raw, width: width) }
        }

        private mutating func merge(_ raw: UnsafeRawBufferPointer, width: Int) throws {
            var incoming = [Stamp]()
            incoming.reserveCapacity(raw.count / (width + 12))
            var i = 0
            while i < raw.count {
                if incoming.count.isMultiple(of: 4096) { try GitReadCancellation.current?.check() }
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
                incoming.append(Stamp(second: instant, offset: i + 1))
                i += width + 2
            }
            incoming.sort { $0.second == $1.second ? $0.offset > $1.offset : $0.second < $1.second }
            let old = activity.sorted
            var seconds = [Int64](), merged = [UInt8]()
            seconds.reserveCapacity(old.count + incoming.count)
            merged.reserveCapacity((old.count + incoming.count) * width)
            // A fast-forward may contain backdated commits. Merge only the new batch
            // into the sorted prefix and invalidate details if their indices move.
            var cursor = 0
            for stamp in incoming {
                if seconds.count.isMultiple(of: 4096) { try GitReadCancellation.current?.check() }
                let start = cursor
                while cursor < old.count, old[cursor] < stamp.second { cursor += 1 }
                if cursor > start {
                    seconds.append(contentsOf: old[start..<cursor])
                    merged.append(contentsOf: ids[start*width..<cursor*width])
                }
                if cursor < detailRange.upperBound { discardDetails() }
                seconds.append(stamp.second)
                merged.append(contentsOf: raw[stamp.offset..<(stamp.offset + width)])
            }
            seconds.append(contentsOf: old[cursor...])
            merged.append(contentsOf: ids[(cursor * width)...])
            activity = Activity(sortedSeconds: seconds)
            ids = merged
        }

        mutating func read(_ repo: Repository, in interval: DateInterval, byteLimit: Int) throws -> [Commit] {
            guard let width = tips.first?.utf8.count else { return [] }
            let start = activity.firstIndex(at: interval.start), end = activity.firstIndex(at: interval.end)
            let requested = start..<end
            if requested == detailRange { return details }
            let hit = detailRange.clamped(to: requested)
            var records = [Commit]()
            records.reserveCapacity(end - start)
            func fetch(_ range: Range<Int>) throws {
                for upper in stride(from: range.upperBound, to: range.lowerBound, by: -1024) {
                    try GitReadCancellation.current?.check()
                    let batch = (max(range.lowerBound, upper-1024)..<upper).reversed().map {
                        String(decoding: ids[($0 * width)..<(($0 + 1) * width)], as: UTF8.self)
                    }
                    let fetched = try repo.commits(scope: .revisions(batch), email: nil, options: ["--no-walk=unsorted"])
                    guard fetched.elementsEqual(batch, by: { $0.oid == $1 }) else {
                        throw GitError("仓库已变化，请刷新项目。")
                    }
                    records.append(contentsOf: fetched)
                }
            }
            try fetch(hit.upperBound..<end)
            if !hit.isEmpty {
                let offset = detailRange.upperBound - hit.upperBound
                records.append(contentsOf: details[offset..<(offset + hit.count)])
            }
            try fetch(start..<hit.lowerBound)
            // Retain one recent span, including its subsets. Large exports still
            // return all records without displacing the reusable timestamp index.
            let budget = min(4 << 20, byteLimit - indexCost)
            if requested != hit, records.count * 256 <= budget {
                let cost = records.reduce(0) {
                    $0 + 256 + $1.author.utf8.count + $1.email.utf8.count + $1.subject.utf8.count * 2
                }
                if cost <= budget {
                    details = records
                    detailRange = requested
                    detailCost = cost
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
    private var generation: UInt64 = 0

    public init(byteLimit: Int = 24 << 20) { self.byteLimit = max(0, byteLimit) }

    var usage: (entries: Int, bytes: Int, details: Int) {
        lock.withLock { (entries.count, bytes, entries.values.reduce(0) { $0 + $1.details.count }) }
    }

    private func lookup(_ key: Key, tips: Set<String>) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        let other = Key(repo: key.repo, email: key.email, local: !key.local)
        let source = entries[other]?.tips == tips ? other : key
        guard let entry = entries[source] else { return nil }
        order.removeAll { $0 == source }
        order.append(source)
        return entry
    }

    private func evict(_ key: Key) {
        if let previous = entries.removeValue(forKey: key) { bytes -= previous.cost }
        order.removeAll { $0 == key }
    }

    private func store(_ entry: Entry, for key: Key, generation: UInt64) throws {
        lock.lock(); defer { lock.unlock() }
        try GitReadCancellation.current?.check()
        // A removal or memory pressure event may have occurred during a Git read.
        guard generation == self.generation else { return }
        evict(key)
        guard entry.cost <= byteLimit else { return }
        let other = Key(repo: key.repo, email: key.email, local: !key.local)
        if entries[other]?.tips == entry.tips { evict(other) }
        while order.count >= 32 || bytes + entry.cost > byteLimit, let oldest = order.first { evict(oldest) }
        entries[key] = entry
        bytes += entry.cost
        order.append(key)
    }

    public func remove(path: String) {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        for key in order where key.repo.root.path == path { evict(key) }
    }

    /// Hidden windows only benefit from a few recent revision indexes.
    public func trimForBackground() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        let limit = min(byteLimit, 4 << 20)
        for key in order {
            guard let cost = entries[key]?.detailCost else { continue }
            bytes -= cost
            entries[key]?.discardDetails()
            if (entries[key]?.indexCost ?? 0) > limit { evict(key) }
        }
        while bytes > limit, let oldest = order.first { evict(oldest) }
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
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

    private func load(_ key: Key, oid: String?) throws -> (Entry, UInt64)? {
        let generation = lock.withLock { self.generation }
        let repo = key.repo
        guard let tips = try tips(repo, oid: oid) else { return nil }
        guard let first = tips.first else { return (Entry(), generation) }
        let previous = lookup(key, tips: tips)
        if let previous, previous.tips == tips { return (previous, generation) }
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
        return (entry, generation)
    }

    public func activity(_ repo: Repository, oid: String?, email: String?) throws -> Activity {
        guard let oid else { return Activity() }
        let key = Key(repo: repo, email: email, local: false)
        guard let (entry, generation) = try load(key, oid: oid) else { return try repo.activity(oid: oid, email: email) }
        try store(entry, for: key, generation: generation)
        return entry.activity
    }

    public func records(_ repo: Repository, oid: String?, email: String?, in interval: DateInterval) throws -> [Commit] {
        guard let oid else { return [] }
        let key = Key(repo: repo, email: email, local: false)
        return try read(key, oid: oid, in: interval) ?? repo.records(oid: oid, email: email, in: interval)
    }

    public func localRecords(_ repo: Repository, email: String?, in interval: DateInterval) throws -> [Commit] {
        let key = Key(repo: repo, email: email, local: true)
        return try read(key, oid: nil, in: interval) ?? repo.localRecords(email: email, in: interval)
    }

    private func read(_ key: Key, oid: String?, in interval: DateInterval) throws -> [Commit]? {
        guard let (cached, generation) = try load(key, oid: oid) else { return nil }
        var entry = cached
        let records = try entry.read(key.repo, in: interval, byteLimit: byteLimit)
        try store(entry, for: key, generation: generation)
        return records
    }
}
