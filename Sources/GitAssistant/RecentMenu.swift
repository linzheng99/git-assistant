import AppKit
import GitCore

/// Only the status menu needs these records. Closing it cancels any outstanding Git reads.
@MainActor
final class RecentMenu: NSObject {
    struct Entry {
        let path: String
        let name: String
        let commit: Commit
    }

    private let menu: NSMenu
    private let model: Workspace
    private var items = [NSMenuItem]()
    private var task: Task<Void, Never>?
    private var generation = 0
    var loading: Bool { task != nil }

    init(menu: NSMenu, model: Workspace) {
        self.menu = menu
        self.model = model
    }

    func popUp(at button: NSStatusBarButton) {
        begin()
        defer { end() }
        let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:bottom),in:button)
    }

    func end() {
        generation += 1
        task?.cancel()
        task = nil
        for item in items { menu.removeItem(item) }
        items.removeAll()
    }

    func begin() {
        end()
        guard !model.blocksActions else { return }
        let grouped = model.allProjects
        let mine = model.filteringSelf
        let projects = model.statisticsProjects.filter { project in
            grouped ? model.projectSubset?.contains(project.path) ?? true : project.path == model.path
        }
        guard let first = projects.first else {
            note("添加项目后可查看最近提交")
            insert(.separator())
            return
        }
        let scope: Repository.RecentScope = grouped ? .localBranches : .branch(preview:model.preview)
        let source = grouped ? "\(projects.count) 个项目" : first.name
        let branch = model.previewBranch.map { " · 预览 \($0.name)" } ?? ""
        note("最近提交 · \(source)\(branch) · \(mine ? "仅自己" : "所有人")")
        note("正在读取提交…")
        let token = generation
        task = Task.detached(priority:.userInitiated) { [weak self] in
            let results = try? await Self.read(projects,scope:scope,mine:mine)
            guard !Task.isCancelled else { return }
            // AppKit tracks a popup in a nested run loop, even when the client is hidden.
            RunLoop.main.perform(inModes:[.common,.eventTracking]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, token == self.generation else { return }
                    self.task = nil
                    self.menu.removeItem(self.items.removeLast())
                    self.show(results ?? [], grouped:grouped)
                }
            }
        }
    }

    nonisolated static func read(_ projects: [(path: String, name: String)],
                                 scope: Repository.RecentScope, mine: Bool) async throws -> [ProjectCommits] {
        try await Worker.map(projects) { project -> ProjectCommits in
            let path = project.path, name = project.name
            do {
                let repo = try Repository.reopen(path)
                let email = mine ? try repo.email() : nil
                if mine && email == nil {
                    return ProjectCommits(path:path,name:name,email:nil,records:[],issue:"未配置 Git 邮箱")
                }
                let records = try repo.recentCommits(in:scope,email:email)
                return ProjectCommits(path:path,name:name,email:email,records:records)
            } catch {
                return ProjectCommits(path:path,name:name,email:nil,records:[],issue:"无法读取提交")
            }
        }
    }

    private func show(_ groups: [ProjectCommits], grouped: Bool) {
        var rows = groups.flatMap { group in
            group.records.map { Entry(path:group.path,name:group.name,commit:$0) }
        }
        if grouped { rows.sort { $0.commit.date > $1.commit.date } }
        for row in rows.prefix(Repository.recentLimit) {
            let commit = row.commit
            let subject = commit.subject.isEmpty ? "（无提交说明）" : commit.subject
            let project = grouped ? fitted(row.name,width:115) + "  " : ""
            let label = fitted("\(commit.oid.prefix(7))  \(project)\(subject)")
            let item = NSMenuItem(title:label,action:#selector(copyRecord(_:)),keyEquivalent:"")
            item.target = self
            item.representedObject = row
            let date = commit.date.formatted(date:.abbreviated,time:.shortened)
            item.toolTip = "\(row.name) · \(commit.author) · \(date)\n\(subject)\n单击复制提交号和说明，⌥ 单击仅复制提交号"
            insert(item)
        }
        let issues = groups.compactMap { group in group.issue.map { "\(group.name) · \($0)" } }
        if !issues.isEmpty {
            note(grouped ? "已跳过 \(issues.count) 个项目" : issues[0]).toolTip = issues.joined(separator:"\n")
        } else if rows.isEmpty {
            note(groups.isEmpty ? "无法读取提交，请重试" : "暂无符合条件的提交")
        }
        insert(.separator())
        menu.update()
    }

    @objc private func copyRecord(_ item: NSMenuItem) {
        guard let entry = item.representedObject as? Entry else { return }
        model.clipboard.copyCommit(entry.commit,path:entry.path,onlyID:NSEvent.modifierFlags.contains(.option))
    }

    private func insert(_ item: NSMenuItem) {
        menu.insertItem(item,at:menu.numberOfItems - 1)
        items.append(item)
    }

    @discardableResult
    private func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title:fitted(title),action:nil,keyEquivalent:"")
        item.isEnabled = false
        insert(item)
        return item
    }

    private func fitted(_ text: String, width: CGFloat = 430) -> String {
        let singleLine = text.prefix(100).split(whereSeparator:\.isWhitespace).joined(separator:" ")
        let attributes: [NSAttributedString.Key:Any] = [.font:NSFont.menuFont(ofSize:0)]
        if text.count <= 100 && singleLine.size(withAttributes:attributes).width <= width { return singleLine }
        var lo = 0, hi = singleLine.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            let sample = String(singleLine.prefix(mid)) + "…"
            if sample.size(withAttributes:attributes).width <= width { lo = mid }
            else { hi = mid - 1 }
        }
        return String(singleLine.prefix(lo)) + "…"
    }
}
