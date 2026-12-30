import AppKit
import CoreServices
import GitCore

/// A single event stream for the worktree in the visible window. Git reads use
/// GIT_OPTIONAL_LOCKS=0, so refreshing status does not update the index.
@MainActor
final class ProjectMonitor {
    // FSEvents retains the context for as long as callbacks may be delivered.
    private final class Listener {
        weak var monitor: ProjectMonitor?
        init(_ monitor: ProjectMonitor) { self.monitor = monitor }
    }
    private lazy var listener = Listener(self)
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
            version: 0, info: Unmanaged.passUnretained(listener).toOpaque(),
            retain: { p in
                if let p { _ = Unmanaged<Listener>.fromOpaque(p).retain() }
                return p
            }, release: { p in
                if let p { Unmanaged<Listener>.fromOpaque(p).release() }
            }, copyDescription: nil)
        let options = kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(nil, { source, info, _, _, _, _ in
            guard let info else { return }
            let listener = Unmanaged<Listener>.fromOpaque(info).takeUnretainedValue()
            // Delivery is on .main. Ignore queued events from a previous project.
            MainActor.assumeIsolated {
                guard let monitor = listener.monitor, monitor.stream == source else { return }
                monitor.changed()
            }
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
        let now = ProcessInfo.processInfo.systemUptime
        let first = firstChange ?? now
        firstChange = first
        pending?.cancel()
        let delay = min(0.55, max(0, first + 3 - now))
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay*1e9))
            guard let self, !Task.isCancelled, stream != nil else { return }
            pending = nil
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
            self.stream = nil
            Self.invalidate(stream)
        }
    }

    private nonisolated static func invalidate(_ stream: FSEventStreamRef) {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    deinit {
        pending?.cancel()
        if let stream { Self.invalidate(stream) }
    }
}
