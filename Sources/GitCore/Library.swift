import Foundation

public struct Library: Codable, Equatable, Sendable {
    public private(set) var paths: [String] = []
    public private(set) var selected: String?
    public var mineOnly = true
    public var editor: String?
    public var terminal: String?
    public var theme: String?
    public var appearance: String?
    /// nil follows the entire library, including future additions. An empty saved
    /// subset means all previously selected projects were removed.
    public private(set) var recentPaths: [String]?
    public var recentMineOnly: Bool?

    public init() {}

    public mutating func select(_ path: String) {
        if paths.contains(path) { selected = path }
    }

    public mutating func add(_ repo: Repository) {
        let path = repo.root.path
        if !paths.contains(path) { paths.append(path) }
        selected = path
    }

    public mutating func chooseRecentProjects(_ selected: Set<String>) {
        let included = paths.filter(selected.contains)
        guard !included.isEmpty else { return }
        recentPaths = included.count == paths.count ? nil : included
    }

    public mutating func remove(_ path: String) {
        guard let idx = paths.firstIndex(of: path) else { return }
        paths.remove(at: idx)
        recentPaths?.removeAll { $0 == path }
        if selected == path { selected = paths.isEmpty ? nil : paths[min(idx, paths.count - 1)] }
    }

    public static func load(from file: URL) throws -> Library {
        guard FileManager.default.fileExists(atPath: file.path) else { return Library() }
        var saved = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file))
        var seen = Set<String>()
        saved.paths = saved.paths.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
        if let selection = saved.recentPaths {
            saved.recentPaths = saved.paths.filter(Set(selection).contains)
        }
        if !saved.paths.contains(saved.selected ?? "") { saved.selected = saved.paths.first }
        return saved
    }

    public func save(to file: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: file, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
