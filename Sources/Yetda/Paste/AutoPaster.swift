import AppKit
import YetdaCore

/// Snapshots the app in front when a capture starts and, after the capture,
/// brings that same app back and presses its paste key. Sending keystrokes
/// needs Accessibility permission; without it the capture stays on the
/// clipboard.
@MainActor
final class AutoPaster {
    struct Target {
        fileprivate let app: NSRunningApplication
        var bundleIdentifier: String? { app.bundleIdentifier }
    }

    private enum Timing {
        /// Polls for the target app to come to the front, up to `focusAttempts` times.
        static let focusPoll: Duration = .milliseconds(50)
        static let focusAttempts = 20
        /// After it's frontmost, so the window has key focus, not just the app.
        static let settle: Duration = .milliseconds(50)
        /// Lets the agent read the image off the clipboard before it's replaced by text.
        static let imageRead: Duration = .milliseconds(700)
        /// Lets the terminal read the text before the image goes back on the clipboard.
        static let textRead: Duration = .milliseconds(500)
    }

    /// A short status for the menu bar when a paste doesn't happen.
    var onStatus: ((String) -> Void)?

    private var hasPrompted = false
    /// The paste in progress. A new paste cancels it, so an older one never
    /// types into the terminal or puts its image back on the clipboard after
    /// a newer capture has taken over.
    private var pasteTask: Task<Void, Never>?
    private let pasteKeyByApp: () -> [String: PasteTarget.PasteKey]

    init(pasteKeyByApp: @escaping () -> [String: PasteTarget.PasteKey]) {
        self.pasteKeyByApp = pasteKeyByApp
    }

    /// The app in front right now. Call this before opening the capture UI so
    /// its temporary focus changes cannot redirect the eventual paste.
    func frontmostTarget() -> Target? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              !app.isTerminated,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return Target(app: app)
    }

    /// Pastes the clipboard's image into `target`. With `text`, also pastes it
    /// right after (as a normal ⌘V text paste), then calls `restoreImage` to
    /// put the image back on the clipboard.
    func paste(
        into target: Target?, followedBy text: String? = nil,
        restoreImage: @escaping @MainActor () -> Void = {}
    ) {
        // A newer delivery owns the clipboard even if it cannot auto-paste.
        // Never let an older task type later or restore its stale image.
        pasteTask?.cancel()
        pasteTask = nil

        // Prompt at most once per launch; after that, skip quietly (the menu
        // shows the missing permission) instead of nagging on every capture.
        let trusted = Permissions.hasAccessibility(prompt: !hasPrompted)
        hasPrompted = true
        guard trusted else {
            NSLog("Yetda: auto-paste skipped, Accessibility not granted.")
            onStatus?("📋 copied")
            return
        }
        guard let target, !target.app.isTerminated else {
            NSLog("Yetda: auto-paste skipped, the app used before capture is no longer available.")
            onStatus?("📋 copied")
            return
        }
        let app = target.app
        let key = PasteTarget.pasteKey(bundleID: app.bundleIdentifier, perApp: pasteKeyByApp())
        app.activate()
        pasteTask = Task {
            // Only press keys once the target app really is in front, so they
            // never land in whatever app happened to be there.
            guard await waitUntilFrontmost(app) else {
                if !Task.isCancelled {
                    NSLog("Yetda: the target app didn't come to the front; capture left on the clipboard.")
                    onStatus?("📋 copied")
                }
                return
            }
            try? await Task.sleep(for: Timing.settle)
            guard !Task.isCancelled else { return }
            PasteKeystroke.send(key)
            guard let text else { return }
            try? await Task.sleep(for: Timing.imageRead)
            guard !Task.isCancelled else { return }
            Clipboard.setText(text)
            PasteKeystroke.send(.commandV)
            try? await Task.sleep(for: Timing.textRead)
            guard !Task.isCancelled else { return }
            restoreImage()
        }
    }

    private func waitUntilFrontmost(_ app: NSRunningApplication) async -> Bool {
        for _ in 0..<Timing.focusAttempts where !Task.isCancelled {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
            try? await Task.sleep(for: Timing.focusPoll)
        }
        return false
    }
}
