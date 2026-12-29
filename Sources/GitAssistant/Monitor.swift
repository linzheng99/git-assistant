import AppKit
import CoreServices
import GitCore

/// A single event stream for the worktree in the visible window. Git reads use
/// GIT_OPTIONAL_LOCKS=0, so refreshing status does not update the index.
@MainActor
final class ProjectMonitor {
    private var stream: FSEventStreamRef?
    private var watching = [String]()
    private var pending: Task<Void,Never>?
    private var firstChange: TimeInterval?
    var refresh: () -> Void = {}

    func update(_ snapshot: ProjectSnapshot?) {
        guard let snapshot else { stop(); return }
        let work = snapshot.repository.root.path
        let git = snapshot.gitDirectory.path
        var paths = [work]
        if !git.hasPrefix(work + "/") {
            paths.append(git)
            let container = snapshot.gitDirectory.deletingLastPathComponent()
            if container.lastPathComponent == "worktrees" {
                paths.append(container.deletingLastPathComponent().appendingPathComponent("refs").path)
            }
        }
        guard paths != watching else { return }
        stop()
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { p in
                if let p { _ = Unmanaged<ProjectMonitor>.fromOpaque(p).retain() }
                return p
            }, release: { p in
                if let p { Unmanaged<ProjectMonitor>.fromOpaque(p).release() }
            }, copyDescription: nil)
        let options = kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let observer = Unmanaged<ProjectMonitor>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in observer.changed() }
        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
           0.45, FSEventStreamCreateFlags(options)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        self.stream = stream
        watching = paths
    }

    private func changed() {
        guard stream != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let first = firstChange ?? now
        firstChange = first
        pending?.cancel()
        let delay = min(0.55, max(0, first + 3 - now))
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay*1e9))
            guard let self, !Task.isCancelled, stream != nil else { return }
            firstChange = nil
            refresh()
        }
    }

    func stop() {
        pending?.cancel()
        pending = nil
        firstChange = nil
        watching = []
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
}
