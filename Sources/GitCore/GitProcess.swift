import Foundation

public struct GitError: LocalizedError, Sendable {
    static let outputLimit: Int32 = -2
    public var exceededOutputLimit: Bool { code == Self.outputLimit }
    public let message: String
    public let detail: String
    public let code: Int32
    public var errorDescription: String? { detail.isEmpty ? message : message + "\n" + detail }

    public init(_ message: String, detail: String = "", code: Int32 = -1) {
        self.message = message
        self.detail = detail
        self.code = code
    }
}

/// Keep stderr separate from binary, NUL-delimited Git output. Drain both pipes even
/// on failure so large repositories and verbose Git diagnostics cannot block a child.
private final class StreamBuffer: @unchecked Sendable {
    var data = Data()
    var exceeded = false

    func read(from handle: FileHandle, limit: Int) {
        while true {
            let chunk = autoreleasepool { handle.availableData }
            if chunk.isEmpty { return }
            let capacity = limit - data.count
            if chunk.count > capacity { exceeded = true }
            data.append(chunk.prefix(capacity))
        }
    }
}

extension Data {
    var utf8String: String { String(decoding: self, as: UTF8.self) }
    var line: String { last == 10 ? dropLast().utf8String : utf8String }
}

/// One serial worker operation may launch several Git processes. Cancelling the
/// operation also interrupts its current read and skips any subsequent reads.
public final class GitReadCancellation: @unchecked Sendable {
    @TaskLocal static var current: GitReadCancellation?
    private let lock = NSLock()
    private var cancelled = false
    private var running: Process?

    public init() {}

    public func perform<T>(_ body: () throws -> T) throws -> T {
        try check()
        return try Self.$current.withValue(self, operation: body)
    }

    public func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let running, running.isRunning { running.terminate() }
    }

    func check() throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled { throw CancellationError() }
    }

    func track(_ process: Process?) {
        lock.lock(); defer { lock.unlock() }
        running = process
        // Cancellation may have arrived between the check and Process.run().
        if cancelled, let process, process.isRunning { process.terminate() }
    }
}

#if GA_VERIFY
public enum GitDiagnostics {
    private static let lock = NSLock()
    private static var launched = 0
    public static var count: Int { lock.withLock { launched } }
    static func record() { lock.withLock { launched += 1 } }
}
#endif

enum GitProcess {
    static func run(in root: URL, _ args: [String], write: Bool = false, limit: Int = 64 << 20) throws -> Data {
        let process = Process(), stdout = Pipe(), stderr = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.currentDirectoryURL = root
        process.arguments = ["--no-pager", "-c", "color.ui=false", "-c", "core.quotepath=false",
                             "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
                             "-c", "log.showSignature=false", "-c", "submodule.recurse=false",
                             "-c", "protocol.allow=never", "-c", "gc.auto=0"] + args
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        env["LC_ALL"] = "C"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        env["GIT_ALLOW_PROTOCOL"] = ""
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        if !write { env["GIT_OPTIONAL_LOCKS"] = "0" }
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        // waitUntilExit pumps a worker run loop and can sleep for another
        // polling interval even after Git closes both pipes.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        let token = write ? nil : GitReadCancellation.current
        try token?.check()
        do { try process.run() }
        catch { throw GitError("无法启动系统 Git，请检查项目路径和命令行工具。", detail: error.localizedDescription) }
        #if GA_VERIFY
        GitDiagnostics.record()
        #endif
        token?.track(process)
        defer { token?.track(nil) }

        let diagnostic = StreamBuffer(), output = StreamBuffer()
        let finished = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: finished) {
            diagnostic.read(from: stderr.fileHandleForReading, limit: 65536)
        }
        // Never interrupt an in-progress checkout and leave a partially written worktree.
        let watchdog: DispatchSourceTimer?
        if write {
            watchdog = nil
        } else {
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.setEventHandler { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
            timer.schedule(deadline: .now() + 90)
            timer.resume()
            watchdog = timer
        }
        output.read(from: stdout.fileHandleForReading, limit: limit)
        exited.wait()
        watchdog?.cancel()
        finished.wait()
        try token?.check()

        guard process.terminationStatus == 0 else {
            let detail = diagnostic.data.utf8String.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.contains("not a git repository") || detail.contains("must be run in a work tree") {
                throw GitError("请选择本地 Git 工作目录。", code: process.terminationStatus)
            }
            if detail.contains("xcrun") || detail.contains("developer tools") {
                throw GitError("请先安装 Xcode 命令行工具。", detail: detail, code: process.terminationStatus)
            }
            throw GitError(write ? "Git 未能完成分支切换。" : "Git 读取失败。", detail: detail, code: process.terminationStatus)
        }
        if output.exceeded { throw GitError("仓库返回的数据量过大，请缩小查询范围。", code: GitError.outputLimit) }
        return output.data
    }
}
