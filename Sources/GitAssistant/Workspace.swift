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

/// Only the sidebar and statistics jobs of the same refresh share this check.
/// A cancelled read must never invalidate the other job or a later refresh.
private final class RefreshRoot: @unchecked Sendable {
    private let path: String
    private let lock = NSLock()
    private var repository: Repository?

    init(_ path: String) { self.path = path }

    func resolve() throws -> Repository {
        try lock.withLock {
            if let repository { return repository }
            let repo = try Repository.reopen(path)
            repository = repo
            return repo
        }
    }
}

@MainActor
final class Workspace {
    let clipboard = CommitClipboard()
    private(set) var library = Library()
    private(set) var rows: [String: SidebarStatus] = [:]
    private(set) var snapshot: ProjectSnapshot?
    private(set) var problem: String?
    private(set) var preview: String?
    private var closedPreview: Branch?
    private(set) var history: [Commit] = []
    private(set) var historyFailure: String?
    private(set) var hasMore = false
    private(set) var activity: Activity?
    private(set) var activityFailure: String?
    private(set) var rangeRecords: [Commit] = []
    private(set) var rangeSummary = RangeSummary()
    private var pending: ArraySlice<Commit> = []
    #if GA_VERIFY
    var prefetchedCount: Int { pending.count }
    #endif
    private var moreAfterBatch = false
    private var restoreCount = 0
    var restoringHistory: Bool { restoreCount > 0 && history.isEmpty }
    private var restoringGroups = false
    private var cacheGeneration = 0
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
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    private var canPersist = true
    private var readTask: Task<Void, Never>?
    private var rowTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var activityTask: Task<Void, Never>?
    private var rangeTask: Task<Void, Never>?
    private var loadedRange: DateInterval?
    private var preferredDay = false
    private var refreshAgain = false
    var onPageUpdate: () -> Void = {}
    var onUpdate: () -> Void = {}
    var onError: (String, String) -> Void = { _, _ in }
    var confirm: (SwitchPlan) async -> Bool = { _ in false }

    init(file: URL) {
        self.file = file
        memoryPressure.setEventHandler { [weak self] in self?.releaseCaches() }
        memoryPressure.resume()
    }

    deinit {
        memoryPressure.cancel()
        readTask?.cancel()
        rowTask?.cancel()
        historyTask?.cancel()
        activityTask?.cancel()
        rangeTask?.cancel()
    }

    private func discardPrefetch() {
        pending = []
        moreAfterBatch = false
        cacheGeneration &+= 1
    }

    func releaseCaches() {
        cache.removeAll()
        discardPrefetch()
        if readsSuspended { releaseHiddenData() }
        else if !displayStats { discardRange() }
    }

    func releaseClosedWindowData() {
        guard readsSuspended else { return }
        releaseCaches()
        // The status menu needs the preview label and author filter, but a
        // snapshot can own thousands of paths and branch descriptions.
        closedPreview = previewBranch
        snapshot = nil
    }

    private func discardRange() {
        rangeTask?.cancel()
        rangeTask = nil
        rangeRecords = []
        rangeSummary = RangeSummary()
        projectGroups = []
        loadedRange = nil
        rangeFailure = nil
        rangeLoading = false
    }

    // Keep the immutable query and the user's place. Rebuild only after
    // validating that the repository still has the same revision and author.
    private func releaseHiddenData() {
        if !history.isEmpty {
            restoreCount = history.count
            history = []
        }
        if allProjects && !projectGroups.isEmpty { restoringGroups = true }
        discardRange()
        activity = nil
    }

    func suspendReads() {
        guard !readsSuspended else { return }
        readsSuspended = true
        readTask?.cancel()
        readTask = nil
        rowTask?.cancel()
        rowTask = nil
        historyTask?.cancel()
        historyTask = nil
        activityTask?.cancel()
        activityTask = nil
        discardPrefetch()
        cache.trimForBackground()
        if pageLoading && history.isEmpty && restoreCount == 0 { restoreCount = HistoryBatch.pageSize }
        if rangeLoading || !HistoryBatch.canRetain(rangeRecords) || !HistoryBatch.canRetain(history) {
            releaseHiddenData()
        } else {
            rangeTask?.cancel()
            rangeTask = nil
        }
        isReading = false
        refreshAgain = false
        pageLoading = false
        rangeLoading = false
    }

    func resumeReads() {
        guard readsSuspended else { return }
        readsSuspended = false
        syncCalendar()
        if displayStats && snapshot != nil && loadedRange == nil { rangeLoading = true }
        refresh(all: true)
    }

    func refreshForeground() {
        guard !readsSuspended else { return }
        syncCalendar()
        if !isReading { refresh(all: true) }
        else if displayStats { loadRange() }
    }

    var path: String? { allProjects ? nil : library.selected }
    var filteringSelf: Bool {
        if allProjects { return allProjectsMineOnly }
        guard let snapshot else { return query?.email != nil }
        return library.mineOnly && snapshot.email != nil
    }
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
    var previewBranch: Branch? { snapshot?.branches.first { $0.ref == preview } ?? closedPreview }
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

    func chooseRecentProjects(_ paths: Set<String>) {
        library.chooseRecentProjects(paths)
        save()
    }

    func chooseRecentAuthor(_ mineOnly: Bool) {
        library.recentMineOnly = mineOnly
        save()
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
            var imported: ProjectSnapshot.Location?
            for folder in folders {
                do {
                    if folders.count == 1 {
                        let location = try await Worker.run { try Repository.locate(folder) }
                        imported = location
                        additions.append(location.repository)
                    } else {
                        additions.append(try await Worker.run { try Repository.open(folder) })
                    }
                } catch { errors.append("\(folder.lastPathComponent) · \(error.localizedDescription)") }
            }
            isAdding = false
            if let first = additions.first {
                for repo in additions { library.add(repo) }
                library.select(first.root.path)
                save()
                reloadSelection(imported: imported)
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
        cache.remove(path: path)
        projectSubset?.remove(path)
        if projectSubset?.isEmpty == true || projectSubset?.count == library.paths.count { projectSubset = nil }
        rows[path] = nil
        save()
        if allProjects || wasCurrent || library.paths.isEmpty {
            reloadSelection(allProjects: allProjects && !library.paths.isEmpty)
        } else {
            scanOtherProjects(onlyMissing: true)
            onUpdate()
        }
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

    private func reloadSelection(allProjects: Bool = false, imported: ProjectSnapshot.Location? = nil) {
        readTask?.cancel()
        rowTask?.cancel()
        isReading = false
        refreshAgain = false
        problem = nil
        snapshot = nil
        preview = nil
        closedPreview = nil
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
        guard !readsSuspended else { onUpdate(); return }
        scanOtherProjects(onlyMissing: true)
        refresh(all: false, imported: imported)
    }

    func refresh(all: Bool, force: Bool = false, imported: ProjectSnapshot.Location? = nil) {
        guard !isSwitching, !readsSuspended else { return }
        if allProjects {
            if force || !isReading { loadProjects(in: statsInterval, refreshRows: all) }
            else if all { scanOtherProjects() }
            onUpdate()
            return
        }
        if all { scanOtherProjects() }
        guard let path else { onUpdate(); return }
        if isReading && !force { refreshAgain = true; return }
        readTask?.cancel()
        // A replacement read already covers file events queued before it started.
        refreshAgain = false
        isReading = true
        onUpdate()
        // Start the read independently of the main actor so AppKit can build
        // the new window while Git validates the saved root.
        readTask = Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<ProjectSnapshot, Error>
            do { result = .success(try await Worker.snapshot(path: path, imported: imported)) }
            catch { result = .failure(error) }
            await self?.finishRead(result, path: path, force: force)
        }
    }

    private func finishRead(_ result: Result<ProjectSnapshot, Error>, path: String, force: Bool) {
        guard !Task.isCancelled, path == self.path else { return }
        readTask = nil
        closedPreview = nil
        switch result {
        case .success(let data):
            problem = nil
            snapshot = data
            rows[path] = SidebarStatus(data.state)
            if let ref = preview, data.revision(preview: ref) == nil || ref == "refs/heads/" + (data.state.branch ?? "") {
                preview = nil
            }
            updateQuery(force: force)
        case .failure(let error):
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

    private func scanOtherProjects(onlyMissing: Bool = false, roots: [String: RefreshRoot] = [:]) {
        rowTask?.cancel()
        guard !readsSuspended else { return }
        let others = library.paths.filter { $0 != path && (!onlyMissing || rows[$0] == nil) }
        rowTask = nil
        guard !others.isEmpty else { return }
        rowTask = Task { [weak self] in
            let results = try? await Worker.map(others, parallelism: 2) { item in
                do {
                    let repo = try roots[item]?.resolve() ?? Repository.reopen(item)
                    return SidebarStatus(try repo.status())
                }
                catch { return SidebarStatus(error: error) }
            }
            guard let self, !Task.isCancelled, let results else { return }
            rowTask = nil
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
        discardRange()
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
        historyTask = nil
        activityTask?.cancel()
        activityTask = nil
        discardPrefetch()
        restoreCount = 0
        restoringGroups = false
        query = nil
        history = []
        historyFailure = nil
        pageLoading = false
        hasMore = false
        activity = nil
        activityFailure = nil
        discardRange()
        contentVersion += 1
    }

    private func updateQuery(force: Bool = false) {
        guard !readsSuspended, let data = snapshot else { return }
        let request = Query(repo: data.repository, oid: data.revision(preview: preview),
                            email: filteringSelf ? data.email : nil)
        if force || request != query || historyFailure != nil {
            clearQuery()
            query = request
            loadPage()
        } else if restoreCount > 0 {
            loadPage()
        }
        // A first page might be the complete filtered history. Known partial
        // restores can start the separate index in parallel.
        if activity == nil && activityTask == nil && (!pageLoading || hasMore) { loadActivity(request) }
        if displayStats { loadRange() }
    }

    private func loadActivity(_ request: Query) {
        activityFailure = nil
        activityTask = Task { [weak self, cache] in
            do {
                let result = try await Worker.run {
                    try cache.activity(request.repo, oid: request.oid, email: request.email)
                }
                guard let self, !Task.isCancelled, request == query else { return }
                activity = result
            } catch {
                guard let self, !Task.isCancelled, request == query else { return }
                activityFailure = error.localizedDescription
            }
            self?.activityTask = nil
            self?.onUpdate()
        }
    }

    func loadPage() {
        guard !readsSuspended, let query, !pageLoading, history.isEmpty || hasMore else { return }
        let start = history.count
        if !pending.isEmpty {
            let count = min(HistoryBatch.pageSize, pending.count)
            history.append(contentsOf: pending.prefix(count))
            pending.removeFirst(count)
            if pending.isEmpty {
                pending = []
                hasMore = moreAfterBatch
            }
            if !displayStats { onPageUpdate() }
            return
        }
        pageLoading = true
        historyFailure = nil
        if start > 0 && !displayStats { onPageUpdate() }
        let count = max(restoreCount, HistoryBatch.pageSize)
        let deferIndex = start == 0 && !hasMore && activity == nil && activityTask == nil
        historyTask = Task { [weak self, generation = cacheGeneration] in
            do {
                let (batch, index) = try await Worker.run {
                    let batch = try HistoryBatch.read(query.repo, oid: query.oid, email: query.email, offset: start, count: count)
                    // History uses exactly the same revision, author and %ct as activity.
                    let index = deferIndex && !batch.hasMore && batch.pending.isEmpty
                        ? Activity(seconds: batch.records.map { Int64($0.date.timeIntervalSince1970) }) : nil
                    return (batch, index)
                }
                guard let self, !Task.isCancelled, query == self.query else { return }
                if let index { activity = index; activityFailure = nil }
                if start == 0 { history = batch.records }
                else { history.append(contentsOf: batch.records) }
                hasMore = !batch.pending.isEmpty || batch.hasMore
                if generation == cacheGeneration {
                    pending = batch.pending
                    moreAfterBatch = batch.hasMore
                }
            } catch {
                guard let self, !Task.isCancelled, query == self.query else { return }
                historyFailure = error.localizedDescription
            }
            guard let self else { return }
            historyTask = nil
            restoreCount = 0
            pageLoading = false
            if start == 0 {
                if deferIndex && activity == nil && activityTask == nil { loadActivity(query) }
                onUpdate()
            } else if !displayStats { onPageUpdate() }
        }
    }

    func showStatistics(_ show: Bool, period: Period? = nil) {
        guard !allProjects || show else { return }
        if let period { self.period = period; customRange = nil; selectedDate = Date(); preferredDay = false }
        displayStats = show
        if show { loadRange() }
        else if rangeLoading || !HistoryBatch.canRetain(rangeRecords) { discardRange() }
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
        guard !readsSuspended else { return }
        syncCalendar()
        if displayStats { loadRange() }
        onUpdate()
    }

    private func syncCalendar() {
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
        if displayStats, !allProjects, let loadedRange, loadedRange != statsInterval {
            discardRange()
            rangeLoading = true
        }
    }

    private var historyComplete: Bool {
        !hasMore && !pageLoading && historyFailure == nil && restoreCount == 0
    }

    private func loadRange() {
        guard !readsSuspended else { return }
        let interval = statsInterval
        guard loadedRange != interval || rangeFailure != nil else { return }
        if allProjects { loadProjects(in: interval); return }
        // A reopened window may become active before its new snapshot arrives.
        guard snapshot != nil, let query else { return }
        discardRange()
        loadedRange = interval
        let calendar = dates.calendar
        let complete = historyComplete
        let expected = activity?.count(in: interval)
        // Keep a small already-loaded range instant. Scan and sort larger
        // histories on the worker queue, never during a view update.
        if history.count <= HistoryBatch.pageSize {
            let recent = history.filter { $0.date >= interval.start && $0.date < interval.end }
            if complete || expected == recent.count {
                rangeRecords = recent.sorted { $0.date > $1.date }
                rangeSummary = RangeSummary(records: rangeRecords, interval: interval, calendar: calendar, needsIndex: activity == nil)
                return
            }
        }
        rangeLoading = true
        let restoring = restoringHistory
        rangeTask = Task { [weak self, cache] in
            do {
                if !complete {
                    if !restoring { try await Task.sleep(nanoseconds: 120_000_000) }
                    await self?.historyTask?.value
                    try Task.checkCancellation()
                    await self?.activityTask?.value
                    try Task.checkCancellation()
                }
                // The first page may have arrived while the activity index was loading.
                guard let history = self?.history else { return }
                let count = self?.activity?.count(in: interval)
                let allLoaded = self?.historyComplete == true
                let (records, summary) = try await Worker.run {
                    let recent = history.filter { $0.date >= interval.start && $0.date < interval.end }
                    let records: [Commit]
                    if allLoaded || count == recent.count {
                        records = recent.sorted { $0.date > $1.date }
                    } else {
                        records = try cache.records(query.repo, oid: query.oid, email: query.email, in: interval)
                    }
                    return (records, RangeSummary(records: records, interval: interval, calendar: calendar, needsIndex: count == nil))
                }
                guard let self, !Task.isCancelled, query == self.query else { return }
                rangeRecords = records
                rangeSummary = summary
            } catch {
                guard let self, !Task.isCancelled, query == self.query else { return }
                rangeFailure = error.localizedDescription
            }
            self?.rangeTask = nil
            self?.rangeLoading = false
            self?.onUpdate()
        }
    }

    private func loadProjects(in interval: DateInterval, refreshRows: Bool = false) {
        if let loadedRange, loadedRange != interval { clearQuery() }
        else { rangeTask?.cancel() }
        loadedRange = interval
        isReading = true
        rangeLoading = projectGroups.isEmpty
        let projects = statisticsProjects.filter { projectSubset?.contains($0.path) ?? true }
        let roots = refreshRows ? Dictionary(uniqueKeysWithValues: projects.map { ($0.path, RefreshRoot($0.path)) }) : [:]
        if refreshRows { scanOtherProjects(roots: roots) }
        let mine = filteringSelf
        let restoring = restoringGroups
        rangeTask = Task { [weak self, cache, previous = projectGroups, calendar = dates.calendar] in
            do {
                if !restoring { try await Task.sleep(nanoseconds: 120_000_000) }
                let groups = try await Worker.map(projects) { item in
                    ProjectCommits.read(path: item.path, name: item.name, mine: mine, interval: interval,
                                        cache: cache, root: roots[item.path])
                }
                // A foreground refresh with identical results should retain the current scroll position.
                let change = try await Worker.run { () -> ([Commit], RangeSummary)? in
                    guard groups != previous else { return nil }
                    let records = groups.flatMap(\.records)
                    let failed = groups.allSatisfy { $0.issue != nil }
                    return (records, RangeSummary(records: records, interval: interval, calendar: calendar, needsIndex: !failed))
                }
                guard let self, !Task.isCancelled else { return }
                if let (records, summary) = change {
                    projectGroups = groups
                    rangeRecords = records
                    rangeSummary = summary
                    rangeFailure = summary.index == nil ? "没有可统计的项目，请查看跳过原因" : nil
                    activityFailure = rangeFailure
                    activity = summary.index
                    if !restoringGroups { contentVersion += 1 }
                    restoringGroups = false
                }
            } catch {
                // Each repository handles its own errors. Only cancellation can interrupt the loop.
                return
            }
            self?.rangeTask = nil
            self?.isReading = false
            self?.rangeLoading = false
            self?.onUpdate()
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
    static func read(path: String, name: String, mine: Bool, interval: DateInterval,
                     cache: CommitCache, root: RefreshRoot?) -> ProjectCommits {
        do {
            let repo = try root?.resolve() ?? Repository.reopen(path)
            let email = mine ? try repo.email() : nil
            if mine && email == nil { throw GitError("未设置 Git 用户邮箱") }
            let records = try cache.localRecords(repo, email: email, in: interval)
            return ProjectCommits(path: path, name: name, email: email, records: records)
        } catch {
            return ProjectCommits(path: path, name: name, email: nil, records: [], issue: error.localizedDescription)
        }
    }
}
