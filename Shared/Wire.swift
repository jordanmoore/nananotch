import Foundation

/// Locations and framing the app and its hook helper agree on.
///
/// The helper sends one JSON object per connection, terminated by a newline:
/// `{"v":1,"pid":<parent pid>,"reply":<bool>,"hook":<the hook payload>}`.
/// When `reply` is true the app answers with one line — the exact text the
/// helper should print for Claude Code — or closes the connection to decline.
enum Wire {
    static let version = 1

    /// Overrides the support folder. Tests use it to keep clear of the real one.
    static let supportDirectoryVariable = "NANANOTCH_SUPPORT_DIR"

    static var supportDirectory: URL {
        if let override = ProcessInfo.processInfo.environment[supportDirectoryVariable], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Nananotch", isDirectory: true)
    }

    static var socketURL: URL { supportDirectory.appendingPathComponent("hook.sock") }

    /// Where the helper lives once Claude Code is connected. Hooks point here
    /// rather than into the app bundle, so moving the app doesn't break them.
    static var installedHelperURL: URL { supportDirectory.appendingPathComponent("nananotch-hook") }

    /// Hook events the helper waits on, holding its connection open for an answer.
    static let repliableEvents: Set<String> = ["PermissionRequest"]

    /// How long the helper waits for an answer before stepping aside.
    static let replyTimeout: TimeInterval = 290
}
