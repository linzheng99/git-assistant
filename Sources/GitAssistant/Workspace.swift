import Foundation
import GitCore

struct SidebarStatus: Equatable, Sendable {
    var branch: String
    var count: Int?
    var problem: String?
    init(_ state: WorkingState) {
        branch = state.title
        count = state.changes.count
    }
    init(error: Error) {
        branch = "无法读取"
        problem = error.localizedDescription
    }
}

private struct Query: Equatable, Sendable {
    let repo: Repository
    let oid: String?
    let email: String?
}

@MainActor
final class Workspace {
    private(set) var library = Library()
    private(set) var rows: [String: SidebarStatus] = [:]
    private(set) var snapshot: ProjectSnapshot?
    private(set) var problem: String?
    private(set) var preview: String?
    private(set) var history: [Commit] = []
    private(set) var historyFailure: String?
    private(set) var hasMore = false
    private(set) var activity: Activity?
    private(set) var activityFailure: String?
    private(set) var rangeRecords: [Commit] = []
    private(set) var allProjects = false
    private(set) var projectGroups: [ProjectCommits] = []
    // nil follows the entire library. Subsets are scoped to the current statistics view.
    private(set) var projectSubset: Set<String>?
    private var allProjectsMineOnly = true
    private(set) var rangeFailure: String?
    private(set) var rangeLoading = false
    private(set) var pageLoading = false
    private(set) var isSwitching = false
    private(set) var isAdding = false
    private(set) var isReading = false
    private(set) var readsSuspended = false
    private(set) var displayStats = false
    private(set) var period = Period.day
    private(set) var customRange: DateInterval?
    private(set) var selectedDate = Date()
    private(set) var dates = LocalDates()
    private(set) var contentVersion = 0
    private var query: Query?
    private let file: URL
    private let cache = CommitCache()
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
    private var canPersist = true
    private var readTask: Task<Void, Never>?
    private var rowTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var activityTask: Task<Void, Never>?
    private var rangeTask: Task<Void, Never>?
    private var loadedRange: DateInterval?
    private var preferredDay = false
    private var refreshAgain = false
    var onUpdate: () -> Void = {}
    var onError: (String, String) -> Void = { _, _ in }
    var confirm: (SwitchPlan) async -> Bool = { _ in false }

    init(file: URL) {
        self.file = file
        memoryPressure.setEventHandler { [cache] in cache.removeAll() }
        memoryPressure.resume()
    }

    func suspendReads() {
        guard !readsSuspended else { return }
        readsSuspended = true
        readTask?.cancel()
        rowTask?.cancel()
        historyTask?.cancel()
        activityTask?.cancel()
        rangeTask?.cancel()
        if (pageLoading && history.isEmpty) || (activity == nil && !allProjects) { query = nil }
        if rangeLoading { loadedRange = nil }
        isReading = false
        refreshAgain = false
        pageLoading = false
        rangeLoading = false
    }

    func resumeReads() {
        guard readsSuspended else { return }
        readsSuspended = false
        updateCalendar()
        refresh(all: true)
    }

    var path: String? { allProjects ? nil : library.selected }
    var filteringSelf: Bool { allProjects ? allProjectsMineOnly : library.mineOnly && snapshot?.email != nil }
    var statisticsProjectCount: Int { projectSubset?.count ?? library.paths.count }
    var statisticsProjects: [(path: String, name: String)] {
        // Assign duplicate names before filtering so picker, timeline and export agree.
        var used = Set<String>()
        return library.paths.map { path in
            let base = path.folderName
            var name = base, suffix = 1
            while !used.insert(name).inserted {
                suffix += 1
                name = "\(base) (\(suffix))"
            }
            return (path, name)
        }
    }
    var skippedProjects: [ProjectCommits] { projectGroups.filter { $0.issue != nil } }
    var previewBranch: Branch? { snapshot?.branches.first { $0.ref == preview } }
    var blocksActions: Bool { isSwitching || isAdding }
    var statsInterval: DateInterval { customRange ?? dates.interval(period, at: selectedDate) }
    var canExport: Bool {
        displayStats && !blocksActions && !isReading && (allProjects || snapshot != nil) && loadedRange == statsInterval &&
        !rangeLoading && rangeFailure == nil && !rangeRecords.isEmpty &&
        (activity == nil || activity?.count(in: statsInterval) == rangeRecords.count)
    }

    func start() {
        do {
            library = try Library.load(from: file)
            Ink.theme = library.theme.flatMap(AccentTheme.init(rawValue:)) ?? .blue
        } catch {
            canPersist = false
            onError("无法读取项目列表", "原有文件会保留，本次会话的项目列表暂不写入。\n\(file.path)\n\(error.localizedDescription)")
        }
        reloadSelection()
    }

    private func save() {
        guard canPersist else { return }
        do { try library.save(to: file) }
        catch { onError("无法保存项目列表", error.localizedDescription) }
    }

    func chooseTheme(_ theme: AccentTheme) {
        guard theme != Ink.theme else { return }
        Ink.theme = theme
        library.theme = theme.rawValue
        save()
    }

    var appearance: AppAppearance {
        library.appearance.flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    func chooseAppearance(_ mode: AppAppearance) {
        guard appearance != mode else { return }
        library.appearance = mode.rawValue
        save()
    }

    func chooseApplication(_ url:URL,for kind:AppKind) {
        switch kind {
        case .terminal: library.terminal = url.path
        case .editor: library.editor = url.path
        }
        save()
        onUpdate()
    }

    func add(_ folders: [URL]) {
        guard !blocksActions, !folders.isEmpty else { return }
        isAdding = true
        onUpdate()
        Task {
            var errors = [String]()
            var additions = [Repository]()
            for folder in folders {
                do {
                    let repo = try await Worker.run { try Repository.open(folder) }
                    additions.append(repo)
                } catch { errors.append("\(folder.lastPathComponent) · \(error.localizedDescription)") }
            }
            isAdding = false
            if let first = additions.first {
                for repo in additions { library.add(repo) }
                library.select(first.root.path)
                save()
                reloadSelection()
            } else { onUpdate() }
            if !errors.isEmpty { onError(additions.isEmpty ? "无法添加项目" : "部分目录无法添加", errors.joined(separator: "\n\n")) }
        }
    }

    func select(_ path: String) {
        guard !blocksActions, library.paths.contains(path) else { return }
        if path == self.path {
            if problem != nil { refresh(all: false) }
            return
        }
        library.select(path)
        save()
        reloadSelection()
    }

    func remove(_ path: String) {
        guard !blocksActions else { return }
        let wasCurrent = path == self.path
        library.remove(path)
        cache.removeAll()
        projectSubset?.remove(path)
        if projectSubset?.isEmpty == true || projectSubset?.count == library.paths.count { projectSubset = nil }
        rows[path] = nil
        save()
        if allProjects || wasCurrent || library.paths.isEmpty {
            reloadSelection(allProjects: allProjects && !library.paths.isEmpty)
        } else { onUpdate() }
    }

    func showAllProjects() {
        guard !blocksActions, !allProjects, !library.paths.isEmpty else { return }
        allProjectsMineOnly = true
        reloadSelection(allProjects: true)
    }

    func setStatisticsProjects(_ paths: Set<String>) {
        guard allProjects, !blocksActions else { return }
        let selected = paths.intersection(library.paths)
        guard !selected.isEmpty else { return }
        let subset = selected.count == library.paths.count ? nil : selected
        guard subset != projectSubset else { return }
        projectSubset = subset
        clearQuery()
        loadRange()
        onUpdate()
    }

    private func reloadSelection(allProjects: Bool = false) {
        readTask?.cancel()
        rowTask?.cancel()
        isReading = false
        refreshAgain = false
        problem = nil
        snapshot = nil
        preview = nil
        self.allProjects = allProjects
        if allProjects {
            displayStats = true
        } else {
            projectSubset = nil
            preferredDay = false
            customRange = nil
            selectedDate = Date()
        }
        clearQuery()
        scanOtherProjects(onlyMissing: true)
        refresh(all: false)
    }

    func refresh(all: Bool, force: Bool = false) {
        guard !isSwitching, !readsSuspended else { return }
        if all { scanOtherProjects() }
        if allProjects {
            if force || !isReading { loadProjects(in: statsInterval) }
            onUpdate()
            return
        }
        guard let path else { onUpdate(); return }
        if isReading && !force { refreshAgain = true; return }
        readTask?.cancel()
        isReading = true
        onUpdate()
        readTask = Task {
            do {
                let data = try await Worker.run { try ProjectSnapshot.read(path: path) }
                guard !Task.isCancelled, path == self.path else { return }
                problem = nil
                snapshot = data
                rows[path] = SidebarStatus(data.state)
                if let ref = preview, data.revision(preview: ref) == nil || ref == "refs/heads/" + (data.state.branch ?? "") {
                    preview = nil
                }
                updateQuery(force: force)
            } catch {
                guard !Task.isCancelled, path == self.path else { return }
                snapshot = nil
                problem = error.localizedDescription
                rows[path] = SidebarStatus(error: error)
                clearQuery()
            }
            isReading = false
            onUpdate()
            if refreshAgain {
                refreshAgain = false
                refresh(all: false)
            }
        }
    }

    private func scanOtherProjects(onlyMissing: Bool = false) {
        rowTask?.cancel()
        guard !readsSuspended else { return }
        let others = library.paths.filter { $0 != path && (!onlyMissing || rows[$0] == nil) }
        rowTask = Task {
            let results = try? await Worker.map(others, parallelism: 2) { item in
                do { return SidebarStatus(try Repository.reopen(item).status()) }
                catch { return SidebarStatus(error: error) }
            }
            guard !Task.isCancelled, let results else { return }
            var changed = false
            for (item, status) in zip(others, results) where library.paths.contains(item) && item != path {
                if rows[item] != status { rows[item] = status; changed = true }
            }
            if changed { onUpdate() }
        }
    }

    func viewBranch(_ branch: Branch?) {
        guard !blocksActions, let snapshot else { return }
        if let branch, !snapshot.branches.contains(branch) { return }
        preview = branch?.ref == "refs/heads/" + (snapshot.state.branch ?? "") ? nil : branch?.ref
        displayStats = false
        updateQuery()
        onUpdate()
    }

    func setMine(_ only: Bool) {
        if allProjects {
            guard only != allProjectsMineOnly else { return }
            allProjectsMineOnly = only
            clearQuery()
            loadRange()
            onUpdate()
            return
        }
        guard !only || snapshot?.email != nil else { return }
        library.mineOnly = only
        save()
        updateQuery()
        onUpdate()
    }

    private func clearQuery() {
        historyTask?.cancel()
        activityTask?.cancel()
        rangeTask?.cancel()
        query = nil
        history = []
        historyFailure = nil
        pageLoading = false
        hasMore = false
        activity = nil
        activityFailure = nil
        rangeRecords = []
        projectGroups = []
        loadedRange = nil
        rangeFailure = nil
        rangeLoading = false
        contentVersion += 1
    }

    private func updateQuery(force: Bool = false) {
        guard !readsSuspended, let data = snapshot else { return }
        let request = Query(repo: data.repository, oid: data.revision(preview: preview),
                            email: filteringSelf ? data.email : nil)
        guard force || request != query || historyFailure != nil || activityFailure != nil else {
            if displayStats { loadRange() }
            return
        }
        clearQuery()
        query = request
        loadPage()
        activityTask = Task { [cache] in
            do {
                let result = try await Worker.run {
                    try cache.activity(request.repo, oid: request.oid, email: request.email)
                }
                guard !Task.isCancelled, request == query else { return }
                activity = result
            } catch {
                guard !Task.isCancelled, request == query else { return }
                activityFailure = error.localizedDescription
            }
            onUpdate()
        }
        if displayStats { loadRange() }
    }

    func loadPage() {
        guard !readsSuspended, let query, !pageLoading, history.isEmpty || hasMore else { return }
        let start = history.count
        pageLoading = true
        historyFailure = nil
        onUpdate()
        historyTask = Task {
            do {
                let page = try await Worker.run {
                    try query.repo.history(oid: query.oid, email: query.email, offset: start)
                }
                guard !Task.isCancelled, query == self.query else { return }
                history.append(contentsOf: page.records)
                hasMore = page.hasMore
            } catch {
                guard !Task.isCancelled, query == self.query else { return }
                historyFailure = error.localizedDescription
            }
            pageLoading = false
            onUpdate()
        }
    }

    func showStatistics(_ show: Bool, period: Period? = nil) {
        guard !allProjects || show else { return }
        if let period { self.period = period; customRange = nil; selectedDate = Date(); preferredDay = false }
        displayStats = show
        if show { loadRange() }
        else if rangeLoading {
            rangeTask?.cancel()
            loadedRange = nil
            rangeLoading = false
        }
        onUpdate()
    }

    func choosePeriod(_ period: Period) {
        jump(to: selectedDate, period: period)
    }

    func chooseRange(from first: Date, through last: Date) {
        guard let range = dates.interval(from: first, through: last) else { return }
        customRange = range
        selectedDate = dates.calendar.startOfDay(for: last)
        preferredDay = true
        loadRange()
        onUpdate()
    }

    func jump(to date: Date, period: Period? = nil) {
        customRange = nil
        if let period { self.period = period }
        selectedDate = min(date, Date())
        preferredDay = !dates.calendar.isDateInToday(selectedDate)
        loadRange()
        onUpdate()
    }

    func move(_ step: Int) {
        let date = dates.moved(period, by: step, from: selectedDate)
        if dates.interval(period, at: date).start > Date() { return }
        jump(to: date)
    }

    func updateCalendar() {
        let old = dates.calendar
        dates = LocalDates()
        if old.timeZone != dates.calendar.timeZone, let range = customRange {
            func localDay(_ date: Date) -> Date {
                dates.calendar.date(from: old.dateComponents([.year,.month,.day], from: date)) ?? date
            }
            selectedDate = localDay(range.end.addingTimeInterval(-1))
            customRange = dates.interval(from: localDay(range.start), through: selectedDate)
        }
        if !preferredDay { selectedDate = Date() }
        if displayStats { loadRange() }
        onUpdate()
    }

    private func loadRange() {
        guard !readsSuspended else { return }
        let interval = statsInterval
        guard loadedRange != interval || rangeFailure != nil else { return }
        if allProjects { loadProjects(in: interval); return }
        guard let query else { return }
        rangeTask?.cancel()
        loadedRange = interval
        rangeFailure = nil
        rangeLoading = false
        rangeRecords = []
        let recent = history.filter { $0.date >= interval.start && $0.date < interval.end }
        if activity?.count(in: interval) == recent.count || (!hasMore && !pageLoading && historyFailure == nil) {
            rangeRecords = recent.sorted { $0.date > $1.date }
            return
        }
        rangeLoading = true
        rangeTask = Task { [cache, activityTask] in
            do {
                // Allow quick navigation past intermediate dates before walking the Git graph.
                try await Task.sleep(nanoseconds: 120_000_000)
                await activityTask?.value
                try Task.checkCancellation()
                let records = try await Worker.run {
                    try cache.records(query.repo, oid: query.oid, email: query.email, in: interval)
                }
                guard !Task.isCancelled, query == self.query else { return }
                rangeRecords = records
            } catch {
                guard !Task.isCancelled, query == self.query else { return }
                rangeFailure = error.localizedDescription
            }
            rangeLoading = false
            onUpdate()
        }
    }

    private func loadProjects(in interval: DateInterval) {
        if let loadedRange, loadedRange != interval { clearQuery() }
        else { rangeTask?.cancel() }
        loadedRange = interval
        isReading = true
        rangeLoading = projectGroups.isEmpty
        let projects = statisticsProjects.filter { projectSubset?.contains($0.path) ?? true }
        let mine = filteringSelf
        rangeTask = Task { [cache, previous = projectGroups] in
            do {
                try await Task.sleep(nanoseconds: 120_000_000)
                let groups = try await Worker.map(projects) { item in
                    ProjectCommits.read(path: item.path, name: item.name, mine: mine, interval: interval, cache: cache)
                }
                // A foreground refresh with identical results should retain the current scroll position.
                let change = try await Worker.run { () -> ([Commit], Activity?)? in
                    guard groups != previous else { return nil }
                    let records = groups.flatMap(\.records)
                    let failed = groups.allSatisfy { $0.issue != nil }
                    return (records, failed ? nil : Activity(seconds: records.map { Int64($0.date.timeIntervalSince1970) }))
                }
                guard !Task.isCancelled else { return }
                if let (records, index) = change {
                    projectGroups = groups
                    rangeRecords = records
                    rangeFailure = index == nil ? "没有可统计的项目，请查看跳过原因" : nil
                    activityFailure = rangeFailure
                    activity = index
                    contentVersion += 1
                }
            } catch {
                // Each repository handles its own errors. Only cancellation can interrupt the loop.
                return
            }
            isReading = false
            rangeLoading = false
            onUpdate()
        }
    }

    func switchBranch(_ branch: Branch) {
        guard !blocksActions, let data = snapshot, data.branches.contains(branch) else { return }
        readTask?.cancel()
        isReading = false
        refreshAgain = false
        isSwitching = true
        onUpdate()
        Task {
            defer {
                isSwitching = false
                refresh(all: false)
            }
            do {
                let plan = try await Worker.run { try data.repository.planSwitch(to: branch) }
                guard plan.state.branch == data.state.branch, plan.state.oid == data.state.oid else {
                    throw GitError("工作分支已变化，请确认后重试。")
                }
                if plan.requiresConfirmation {
                    let approved = await confirm(plan)
                    if !approved { return }
                }
                try await Worker.run { try data.repository.apply(plan, confirmed: true) }
                preview = nil
                displayStats = false
                snapshot = nil
                clearQuery()
            } catch { onError("没有完成分支切换", error.localizedDescription) }
        }
    }
}

private extension ProjectCommits {
    static func read(path: String, name: String, mine: Bool, interval: DateInterval, cache: CommitCache) -> ProjectCommits {
        do {
            let repo = try Repository.reopen(path)
            let email = mine ? try repo.email() : nil
            if mine && email == nil { throw GitError("未设置 Git 用户邮箱") }
            let records = try cache.localRecords(repo, email: email, in: interval)
            return ProjectCommits(path: path, name: name, email: email, records: records)
        } catch {
            return ProjectCommits(path: path, name: name, email: nil, records: [], issue: error.localizedDescription)
        }
    }
}
