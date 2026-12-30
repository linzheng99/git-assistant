import AppKit
import GitCore

/// Menu copies can finish with the main window closed. A timeline may cancel
/// its own outstanding read without cancelling a newer menu request.
@MainActor
final class CommitClipboard {
    private var copyTask: Task<Void, Never>?
    var copyToClipboard: (String) -> Bool = { text in
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    deinit { copyTask?.cancel() }

    @discardableResult
    func copyCommit(_ commit: Commit, path: String?, onlyID: Bool,
                    didCopy: (() -> Void)? = nil) -> Task<Void, Never>? {
        copyTask?.cancel()
        copyTask = nil
        if onlyID {
            if copyToClipboard(commit.oid) { didCopy?() }
            return nil
        }
        let changeCount = NSPasteboard.general.changeCount
        copyTask = Task { [weak self] in
            var text = commit.oid + (commit.subject.isEmpty ? "" : "\n" + commit.subject)
            if let path, let full = try? await Worker.run({
                try Repository.reopen(path).clipboardText(oid: commit.oid)
            }) { text = full }
            guard let self, !Task.isCancelled else { return }
            self.copyTask = nil
            guard NSPasteboard.general.changeCount == changeCount else { return }
            if self.copyToClipboard(text) { didCopy?() }
        }
        return copyTask
    }
}
