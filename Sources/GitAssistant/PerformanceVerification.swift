#if GA_VERIFY
import AppKit
import GitCore

private func memorySample() -> task_vm_info_data_t {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(status == KERN_SUCCESS)
    return info
}

// Sample off the main thread to include synchronous AppKit construction. The
// kernel's resident_size_peak covers the entire process, not just this window.
private final class RebuildPeak: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.gitassistant.verify.peak")
    private let timer: DispatchSourceTimer
    private var footprint: UInt64 = 0
    private var rss: UInt64 = 0

    init() {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let info = memorySample()
            footprint = max(footprint, info.phys_footprint)
            rss = max(rss, info.resident_size)
        }
        timer.resume()
    }

    func report(_ size: Int) {
        timer.cancel()
        queue.sync {
            print("PERF rebuild-\(size)", String(format: "high=%.2fMiB highRSS=%.2fMiB",
                                               Double(footprint) / 1048576, Double(rss) / 1048576))
        }
    }
}

extension Verification {
    private struct Sample {
        let start = ProcessInfo.processInfo.systemUptime
        let cpu = cpuTime()
        let commands = GitDiagnostics.count

        static func cpuTime() -> Double {
            func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
            return [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
                var usage = rusage()
                getrusage(who, &usage)
                return sum + seconds(usage.ru_utime) + seconds(usage.ru_stime)
            }
        }

        func report(_ label: String) {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            let used = Self.cpuTime() - cpu
            let info = memorySample()
            print("PERF", label, "git=\(GitDiagnostics.count - commands)",
                  "displayAsleep=\(CGDisplayIsAsleep(CGMainDisplayID()) != 0)",
                  String(format: "wall=%.1fms cpu=%.1fms footprint=%.2fMiB rss=%.2fMiB peakRSS=%.2fMiB",
                         elapsed * 1000, used * 1000, Double(info.phys_footprint) / 1048576,
                         Double(info.resident_size) / 1048576, Double(info.resident_size_peak) / 1048576))
            fflush(stdout)
        }
    }

    static func performance(_ main: MainWindow) async -> Never {
        let model = main.model
        // Never keep the old view hierarchy alive across a close in the test itself.
        var timeline: Timeline { main.dash.timeline }
        var clip: NSClipView { timeline.scroll.contentView }
        var displaySlept = false
        func closeAndCheck(pressure: Bool = false) async {
            let released = { [weak window = main.window, weak root = main.root, weak sidebar = main.sidebar,
                              weak dashboard = main.dash, weak timeline] in
                window == nil && root == nil && sidebar == nil && dashboard == nil && timeline == nil
            }
            main.window.close()
            if pressure { model.releaseCaches() }
            require(main.window == nil && main.root == nil && model.readsSuspended &&
                    model.snapshot == nil && model.prefetchedCount == 0 && model.history.isEmpty &&
                    model.rangeRecords.isEmpty && model.projectGroups.isEmpty && model.activity == nil,
                    "Release data on close")
            await delay(350)
            await until("Deallocate closed window and its views", released)
            if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                displaySlept = true
                print("WARN Display asleep at close. Graphics memory may be reclaimed later.")
            }
        }
        func folder(_ size: Int) -> URL { root.appendingPathComponent(String(size), isDirectory: true) }
        func ready() async {
            let deadline = ProcessInfo.processInfo.systemUptime + 30
            while model.isAdding || model.isReading || model.pageLoading || model.rangeLoading || model.activity == nil {
                if let error = model.problem ?? model.historyFailure ?? model.activityFailure ?? model.rangeFailure { fail(error) }
                if ProcessInfo.processInfo.systemUptime > deadline { fail("Timed out loading history") }
                await delay(2)
            }
            main.root.layoutSubtreeIfNeeded()
        }
        func empty() {
            print("RETAINED workspace=\(model.history.count) timeline=\(timeline.indexedHistoryCount) slots=\(timeline.slotCount) rows=\(timeline.visibleRows.count) headings=\(timeline.headingCounts.count)")
            require(model.history.isEmpty && timeline.indexedHistoryCount == 0 && timeline.slotCount == 0 &&
                    timeline.visibleRows.isEmpty && timeline.headingCounts.isEmpty && timeline.projectButtons.isEmpty &&
                    timeline.expandedProjects.isEmpty, "Release timeline after last removal")
        }
        await delay(400)
        Sample().report("empty")
        for size in [80, 800, 8000, 8081] {
            let load = Sample()
            model.add([folder(size)])
            await ready()
            load.report("first-\(size)")
            require(GitDiagnostics.count - load.commands <= (size == 80 ? 5 : 7), "No duplicate import or index reads")
            // Exercise AppKit layout on every page, with a single paint after the burst.
            // This keeps frame scheduling independent of the speed of Git reads.
            main.root.isHidden = true
            while model.hasMore {
                let old = model.history.count
                model.loadPage()
                await ready()
                guard model.history.count == min(old + 80, size) else { fail("Invalid page at \(old)") }
            }
            load.report("loaded-\(size)")
            main.root.isHidden = false
            require(model.history.count == size && timeline.slotCount == size && timeline.indexedHistoryCount == size &&
                    model.history.enumerated().allSatisfy { $0.element.subject == "feat: fixture \(size) commit \(size - $0.offset)" },
                    "Ordered history, indexed once for \(size)")
            do {
                let days = Dictionary(grouping: model.history) { model.dates.calendar.startOfDay(for: $0.date) }
                require(timeline.headingCounts == days.keys.sorted(by: >).map { String(days[$0]!.count) },
                        "One correct heading per day for \(size)")
            }
            clip.scroll(to: NSPoint(x: 0, y: timeline.scroll.documentView!.bounds.height - clip.bounds.height))
            await delay(100)
            require(timeline.visibleRows[size - 1]?.record == model.history.last, "Reach final commit")
            Sample().report("visible-\(size)")
            let lastPosition = clip.bounds.origin.y
            let frame = main.window.frame
            main.sidebar.search.replace(" 80 ")
            main.sidebar.search.focus()
            let selection = NSRange(location: 1, length: 2)
            main.sidebar.search.input.currentEditor()?.selectedRange = selection
            await closeAndCheck()
            Sample().report("closed-\(size)")
            main.activation(false)
            let peak = RebuildPeak()
            let reload = Sample()
            main.show()
            await ready()
            reload.report("reopened-\(size)")
            main.activation(true) // activation can arrive after the snapshot
            await delay(350)
            peak.report(size)
            require(GitDiagnostics.count - reload.commands == 5 && !model.isReading,
                    "One fresh snapshot and one complete history read per reopen")
            require(main.window.frame == frame && main.sidebar.search.input.stringValue == " 80 ", "Restore frame and search")
            require(main.sidebar.search.input.currentEditor()?.selectedRange == selection, "Restore search focus and selection")
            main.window.makeFirstResponder(nil)
            main.sidebar.search.replace("")
            require(model.history.count == size && abs(lastPosition - clip.bounds.origin.y) <= 1, "Restore loaded history and scroll")
            if size == 80 {
                model.refresh(all: false)
                model.refresh(all: false) // file event while reading
                let forced = Sample()
                model.refresh(all: true, force: true)
                await ready()
                // A cancelled snapshot can still be launching up to three parallel reads.
                require(GitDiagnostics.count - forced.commands <= 8 && model.history.count == size,
                        "Force refresh supersedes queued file events")
            }
            model.remove(folder(size).path)
            empty()
            await delay(200)
            Sample().report("removed-\(size)")
        }
        model.add([folder(80), folder(8000)])
        await ready()
        let cycles = Sample()
        var firstClosed: UInt64?
        displaySlept = false
        for i in 1...15 {
            for size in [8000, 80] {
                model.select(folder(size).path)
                await ready()
                guard model.history.first?.subject == "feat: fixture \(size) commit \(size)" else { fail("Stale row") }
            }
            await closeAndCheck()
            if i.isMultiple(of: 5) {
                await delay(1000)
                cycles.report("closed-cycle-\(i)")
                if i == 5 { firstClosed = memorySample().phys_footprint }
            }
            if i == 15 {
                let idle = Sample()
                await delay(1500)
                idle.report("idle")
                require(GitDiagnostics.count == idle.commands, "No Git reads with the window closed")
                // Allow allocator fluctuations, but catch sustained growth across ten rebuilds.
                if !displaySlept, CGDisplayIsAsleep(CGMainDisplayID()) == 0, let firstClosed {
                    require(memorySample().phys_footprint <= firstClosed + (48 << 20),
                            "Stable footprint after repeated window rebuilds")
                } else {
                    print("WARN Rerun with display awake for the footprint growth check.")
                }
            }
            main.show()
            await ready()
        }
        main.dash.goBack.performClick(nil)
        await ready()
        require(model.path == folder(8000).path, "Restore back navigation")
        main.dash.goForward.performClick(nil)
        await ready()
        require(model.path == folder(80).path, "Restore forward navigation")
        model.select(folder(8000).path)
        await ready()
        model.loadPage()
        await ready()
        require(model.prefetchedCount > 0 && model.history.count == 160, "Read ahead without changing page size")
        model.releaseCaches()
        require(model.prefetchedCount == 0 && model.history.count == 160, "Pressure preserves visible history")
        model.loadPage()
        await ready()
        require(model.history.count == 240 && model.history.last?.subject == "feat: fixture 8000 commit 7761",
                "Resume after cache eviction without skipping records")
        model.releaseCaches()
        model.loadPage()
        model.select(folder(80).path)
        model.select(folder(8000).path)
        await ready()
        require(model.history.count == 80 && timeline.slotCount == 80, "Ignore cancelled page and project reads")
        model.loadPage()
        await closeAndCheck(pressure: true)
        main.show()
        await ready()
        require(model.history.count == 80 && timeline.slotCount == 80, "Reopen after pressure during a page read")
        let first = Date(timeIntervalSince1970: 1_700_000_600)
        let last = Date(timeIntervalSince1970: 1_700_000_000 + 8000 * 600)
        model.showStatistics(true)
        model.chooseRange(from: first, through: last)
        await ready()
        require(model.rangeRecords.count == 8000 && timeline.slotCount == 8000, "Load large custom statistics")
        main.dash.charts.toggleStyle.performClick(nil)
        require(main.dash.charts.showingAlternate, "Switch chart style")
        await closeAndCheck()
        main.show()
        await ready()
        require(model.rangeRecords.count == 8000 && timeline.slotCount == 8000 &&
                main.dash.charts.showingAlternate, "Restore custom statistics and chart style")
        model.showAllProjects()
        model.chooseRange(from: first, through: last)
        await ready()
        require(model.rangeRecords.count == 8080 && timeline.projectButtons.count == 2, "Load both project groups")
        timeline.projectButtons.last?.performClick(nil)
        require(timeline.expandedProjects.count == 2 && timeline.slotCount == 8080, "Expand both projects")
        await closeAndCheck()
        let groups = Sample()
        main.show()
        await ready()
        groups.report("reopened-groups")
        // Per project: one root check, status, email, tips, index. Plus 1 + 8 detail batches.
        require(GitDiagnostics.count - groups.commands <= 19, "Share root checks with sidebar refresh")
        require(timeline.expandedProjects.count == 2 && timeline.slotCount == 8080, "Restore expanded projects")
        model.remove(folder(8000).path)
        model.remove(folder(80).path)
        empty()
        // A different repository may have replaced the worktree at the saved path.
        // Only move copies made inside this run's disposable test directory.
        do {
            let fixture = root.appendingPathComponent(UUID().uuidString)
            let manager = FileManager.default
            try manager.copyItem(at: folder(80), to: fixture)
            model.add([fixture])
            await ready()
            require(model.history.count == 80 && !model.hasMore, "Complete initial fixture")
            await closeAndCheck()
            try manager.moveItem(at: fixture, to: root.appendingPathComponent(UUID().uuidString))
            try manager.copyItem(at: folder(800), to: fixture)
            main.show()
            await ready()
            require(model.history.first?.subject == "feat: fixture 800 commit 800" && model.hasMore &&
                    model.activity?.count(in: DateInterval(start: first, end: last)) == 800,
                    "Revalidate changed HEAD and rebuild index after close")
            model.remove(fixture.path)
            empty()
        } catch { fail(error.localizedDescription) }
        main.monitor.stop()
        print("Performance checks passed")
        fflush(stdout)
        exit(0)
    }
}
#endif
