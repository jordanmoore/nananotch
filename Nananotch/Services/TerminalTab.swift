import AppKit

/// Takes a terminal app to the tab a session is running in.
///
/// Bringing a terminal forward shows whichever window it last had in front.
/// Two can be told which tab to show:
///
/// - Terminal can be asked which of its tabs is on a given terminal device
///   and to select it. macOS lets an app do that only with the person's
///   say-so: the first time, it asks whether Nananotch may control Terminal.
///   If the answer is no, Terminal still comes forward.
/// - Rex gives every terminal a block, tells the programs in it which, and
///   has a command that focuses one.
enum TerminalTab {
    static let terminalBundleID = "com.apple.Terminal"
    static let rexBundleID = "com.superlogical.rex"
    static let rexServerBundleID = "com.superlogical.rex.server"

    /// A Rex block's name as Rex writes it. Anything else isn't passed on.
    static func isRexBlock(_ text: String) -> Bool {
        text.range(of: "^block:[0-9a-f-]{8,64}$", options: .regularExpression) != nil
    }

    /// The script that selects the tab on a device. Nil for anything that
    /// doesn't look like a terminal device, so that nothing else can ever
    /// end up inside the script.
    static func script(selecting tty: String) -> String? {
        guard tty.range(of: "^/dev/tty[a-z0-9]{1,12}$", options: .regularExpression) != nil else { return nil }
        return """
        tell application "Terminal"
            repeat with aWindow in windows
                repeat with aTab in tabs of aWindow
                    if tty of aTab is "\(tty)" then
                        set selected of aTab to true
                        set frontmost of aWindow to true
                        activate
                        return true
                    end if
                end repeat
            end repeat
        end tell
        return false
        """
    }

    /// Selects the tab the process is running in, where the app can be told.
    static func select(pid: Int32, in app: NSRunningApplication) {
        switch app.bundleIdentifier {
        case terminalBundleID:
            guard let tty = ProcessTree.tty(of: pid), let script = script(selecting: tty) else { return }
            run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script])
        case rexBundleID:
            // Rex's own command, from the copy of Rex that is running this
            // session: never from a path found anywhere else.
            guard let block = ProcessTree.environmentValue("REX_BLOCK", of: pid), isRexBlock(block),
                  let rex = ProcessTree.ancestorExecutable(of: pid, inBundle: rexServerBundleID) else { return }
            run(rex, ["focus", block])
        default:
            break
        }
    }

    /// Runs apart from the app, so that waiting on the terminal, or on the
    /// person answering macOS's question the first time, never holds the
    /// panel up.
    private static func run(_ tool: URL, _ arguments: [String]) {
        let task = Process()
        task.executableURL = tool
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
    }
}
