import Foundation

public struct Branch: Hashable, Sendable {
    public let ref: String
    public let oid: String

    public var remote: Bool { ref.hasPrefix("refs/remotes/") }
    public var name: String { String(ref.dropFirst(remote ? 13 : 11)) }
    public var localName: String {
        guard remote else { return name }
        return name.split(separator: "/", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
    }
}

public struct Commit: Hashable, Sendable {
    public let oid: String
    public let author: String
    public let email: String
    public let date: Date
    public let subject: String
    public let kind: String
    public let title: String

    init(oid: String, author: String, email: String, date: Date, subject: String) {
        self.oid = oid
        self.author = author
        self.email = email
        self.date = date
        self.subject = subject
        let parts = subject.split(maxSplits: 1, whereSeparator: { $0 == ":" || $0 == "：" })
        let tag = String(parts.first?.prefix { $0.isASCII && $0.isLetter } ?? "").lowercased()
        let tags = ["feat", "fix", "refactor", "style", "perf", "test", "docs", "chore", "ci", "build", "revert"]
        if parts.count == 2 && tags.contains(tag) &&
            (parts[0].count == tag.count || parts[0].dropFirst(tag.count).first.map { "(!".contains($0) } == true) {
            kind = tag
            let text = String(parts[1]).trimmingCharacters(in: .whitespaces)
            title = text.isEmpty ? subject : text
        } else {
            kind = subject.hasPrefix("Merge ") ? "merge" : "其他"
            title = subject.isEmpty ? "（无提交标题）" : subject
        }
    }
}

public struct HistoryPage: Sendable {
    public let records: [Commit]
    public let hasMore: Bool
}

extension Repository {
    public func branches() throws -> [Branch] {
        let data = try git(["for-each-ref", "--sort=refname", "--format=%(refname)%00%(objectname)%00%(symref)",
                            "refs/heads/", "refs/remotes/"])
        return try data.split(separator: 10).compactMap { line in
            let fields = line.split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count == 3, fields[2].isEmpty else { return nil }
            guard let ref = String(data: fields[0], encoding: .utf8) else {
                throw GitError("存在非 UTF-8 编码的分支名，无法安全识别。")
            }
            return Branch(ref: ref, oid: fields[1].utf8String)
        }
    }

    public func email() throws -> String? {
        do {
            let value = try git(["config", "--get", "user.email"]).line.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        } catch let e as GitError where e.code == 1 { return nil }
    }

    enum LogScope {
        case revision(String)
        case revisions([String])
        case localBranches
    }

    static func isOID(_ value: String) -> Bool {
        [40, 64].contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0)
        }
    }

    func logArguments(scope: LogScope, email: String?, format: String, options: [String]) throws -> [String] {
        var args = ["log", "-z", "--no-show-signature", "--no-notes", "--no-patch",
                    "--encoding=UTF-8", "--format=" + format]
        if let email {
            args += ["--fixed-strings", "--regexp-ignore-case", "--author=<\(email)>"]
        }
        args += options
        switch scope {
        case .revision(let oid):
            guard Self.isOID(oid) else {
                throw GitError("分支提交标识无效，请刷新项目。")
            }
            args.append(oid)
        case .revisions(let ids):
            guard !ids.isEmpty, ids.allSatisfy(Self.isOID) else {
                throw GitError("分支提交标识无效，请刷新项目。")
            }
            args += ids
        case .localBranches:
            args.append("--branches")
            // A symbolic HEAD is covered by --branches or points to an unborn branch.
            do { _ = try git(["symbolic-ref", "--quiet", "HEAD"]) }
            catch let error as GitError where error.code == 1 { args.append("HEAD") }
        }
        return args + ["--"]
    }

    public func clipboardText(oid: String) throws -> String {
        let message = try commitMessage(oid: oid)
        return message.isEmpty ? oid : oid + "\n" + message
    }

    func commitMessage(oid: String) throws -> String {
        let args = try logArguments(scope: .revision(oid), email: nil, format: "%B", options: ["-1"])
        let data = try git(args)
        guard data.last == 0 else { throw GitError("无法读取提交信息。") }
        var message = data.dropLast().utf8String
        if message.last?.isNewline == true { message.removeLast() }
        return message
    }

    public func history(oid: String?, email: String?, offset: Int = 0, limit: Int = 80) throws -> HistoryPage {
        try historyBatch(oid: oid, email: email, offset: offset, limit: min(limit, 5000))
    }

    // Rebuilding an already browsed prefix can use a larger read than interactive paging.
    package func historyBatch(oid: String?, email: String?, offset: Int, limit: Int) throws -> HistoryPage {
        guard let oid else { return HistoryPage(records: [], hasMore: false) }
        let count = min(max(1, limit), 16_000)
        var items = try commits(scope: .revision(oid), email: email,
                                options: ["--skip=\(max(0, offset))", "-n", "\(count + 1)"],
                                capacity: count + 1)
        let hasMore = items.count > count
        if hasMore { items.removeLast() }
        return HistoryPage(records: items, hasMore: hasMore)
    }

    func commits(scope: LogScope, email: String?, options: [String], capacity: Int = 0) throws -> [Commit] {
        let args = try logArguments(scope: scope, email: email,
                                    format: "%H%x00%ct%x00%an%x00%ae%x00%s", options: options)
        let data = try git(args)
        if data.isEmpty { return [] }
        // Decode a single record at a time. Creating five Data slices for every
        // commit up front made the temporary storage grow with the entire log.
        return try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var cursor = 0
            func field() throws -> String {
                guard let end = bytes[cursor...].firstIndex(of: 0) else { throw GitError("无法识别提交记录。") }
                defer { cursor = end + 1 }
                return String(decoding: bytes[cursor..<end], as: UTF8.self)
            }
            var records = [Commit]()
            // A record has at least a SHA-1, one timestamp digit and five separators.
            records.reserveCapacity(min(capacity, bytes.count / 46))
            let token = GitReadCancellation.current
            while cursor < bytes.count {
                if records.count.isMultiple(of: 256) { try token?.check() }
                let id = try field()
                guard let time = TimeInterval(try field()) else { throw GitError("无法解析提交时间。") }
                records.append(try Commit(oid: id, author: field(), email: field(),
                                          date: Date(timeIntervalSince1970: time), subject: field()))
            }
            return records
        }
    }
}
