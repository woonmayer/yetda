import Foundation

/// Decides which key pastes an image into an app. Known terminal emulators
/// keep their terminal-friendly defaults; every other Mac app uses ⌘V.
/// Users can override the key for any app.
public enum PasteTarget {
    public enum PasteKey: String, Equatable, Sendable { case controlV, commandV }

    /// Desktop apps of coding agents. Their composer takes an image on ⌘V,
    /// like any Mac text field.
    public static let agentApps: [String] = [
        "com.anthropic.claudefordesktop", // Claude
        "com.openai.codex",               // Codex
        "com.openai.chat",                // ChatGPT
    ]
    public static let agentAppBundleIDs = Set(agentApps)

    // Terminals that keep Ctrl+V for themselves; agents there take an image paste on ⌘V.
    private static let commandVTerminalBundleIDs: Set<String> = [
        "com.googlecode.iterm2",
        "com.stablyai.orca",
    ]
    private static let commandVBundleIDs = commandVTerminalBundleIDs.union(agentAppBundleIDs)

    /// The built-in set: terminals and agent desktop apps.
    public static var builtInBundleIDs: Set<String> { terminalBundleIDs.union(agentAppBundleIDs) }

    /// The key to paste with, most specific first: the key the user picked
    /// for this app, then the one forced for all apps (some agents, e.g.
    /// Cursor CLI, want ⌘V everywhere), then the app's own default — ⌃V in
    /// the known terminals (⌘V in iTerm2), ⌘V anywhere else, since any Mac
    /// text field takes an image on ⌘V.
    public static func pasteKey(
        bundleID: String?, override: PasteKey? = nil, perApp: [String: PasteKey] = [:]
    ) -> PasteKey {
        if let bundleID = bundleID, let chosen = perApp[bundleID] { return chosen }
        if let override = override { return override }
        guard let bundleID = bundleID else { return .commandV }
        if commandVBundleIDs.contains(bundleID) { return .commandV }
        return terminalBundleIDs.contains(bundleID) ? .controlV : .commandV
    }

    /// Terminal emulators, in the order the menu lists them.
    public static let terminals: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "co.zeit.hyper",
        "com.cmuxterm.app",
        "com.stablyai.orca",
        "fun.tw93.kaku",
    ]
    public static let terminalBundleIDs = Set(terminals)

    public static func isAgentApp(bundleID: String?) -> Bool {
        bundleID.map(agentAppBundleIDs.contains) ?? false
    }

    /// One app in the paste-target menu.
    public struct Row: Equatable, Sendable {
        public var bundleID: String
        public var key: PasteKey
        public init(bundleID: String, key: PasteKey) {
            self.bundleID = bundleID
            self.key = key
        }
    }

    /// What the menu lists: the built-in terminals and agent apps that are
    /// installed, then the apps the user added (sorted), each with the key
    /// it will paste with.
    public static func menuRows(
        extra: Set<String>, perApp: [String: PasteKey], isInstalled: (String) -> Bool
    ) -> (terminals: [Row], agentApps: [Row], added: [Row]) {
        func rows(_ ids: [String]) -> [Row] {
            ids.map { Row(bundleID: $0, key: pasteKey(bundleID: $0, perApp: perApp)) }
        }
        return (
            rows(terminals.filter(isInstalled)),
            rows(agentApps.filter(isInstalled)),
            rows(extra.subtracting(builtInBundleIDs).sorted())
        )
    }

}
