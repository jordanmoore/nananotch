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
/// - Rex gives every terminal a block and tells the programs in it which.
///   Its command line says which session and tab a block is in, and can ask
///   the Rex app to show that tab. The app does so only with Remote Control
///   switched on in its own settings; without it, Rex still comes forward.
enum TerminalTab {
    static let terminalBundleID = "com.apple.Terminal"
    static let rexBundleID = "com.superlogical.rex"
    static let rexServerBundleID = "com.superlogical.rex.server"

    /// A name as Rex writes it for a block, session, window or client.
    /// Anything else isn't passed on.
    static func isRexName(_ text: String, _ kind: String) -> Bool {
        text.range(of: "^\(kind):[0-9a-f-]{8,64}$", options: .regularExpression) != nil
    }

    static func isRexBlock(_ text: String) -> Bool {
        isRexName(text, "block")
    }

    /// The session and tab a block is in, from Rex's answer to `whoami`.
    /// Rex calls a tab a window.
    static func rexPlace(in answer: Data) -> (session: String, window: String)? {
        guard let object = try? JSONSerialization.jsonObject(with: answer) as? [String: Any],
              let session = object["session_id"] as? String, isRexName(session, "session"),
              let window = object["window_id"] as? String, isRexName(window, "window") else { return nil }
        return (session, window)
    }

    /// The Rex app running as this process, among the clients Rex lists.
    /// Other copies of the app, on this Mac or elsewhere, can be connected
    /// to the same server.
    static func rexClient(in list: Data, pid: Int32) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: list) as? [String: Any],
              let clients = object["clients"] as? [[String: Any]] else { return nil }
        let app = clients.first { client in
            let kind = (client["info"] as? [String: Any])?["kind"] as? String
            let owner = (client["principal"] as? [String: Any])?["pid"] as? Int
            return kind == "app" && owner == Int(pid)
        }
        guard let name = app?["client_id"] as? String, isRexName(name, "client") else { return nil }
        return name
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
            let appPID = app.processIdentifier
            DispatchQueue.global(qos: .userInitiated).async {
                showInRex(block: block, rex: rex, appPID: appPID)
            }
        default:
            break
        }
    }

    /// Rex keeps which tab its app is showing apart from which pane has
    /// focus, so there are two things to ask for. Focusing the pane alone
    /// leaves the app on whatever tab it was showing.
    private static func showInRex(block: String, rex: URL, appPID: Int32) {
        var environment = ProcessInfo.processInfo.environment
        environment["REX_BLOCK"] = block
        if let place = output(of: rex, ["whoami", "--json"], environment: environment).flatMap(rexPlace(in:)) {
            var arguments = ["--timeout", "3s"]
            if let client = output(of: rex, ["client", "ls", "--json"]).flatMap({ rexClient(in: $0, pid: appPID) }) {
                arguments += ["-C", client]
            }
            arguments += ["do", "session.select", "session_id=" + place.session, "window_id=" + place.window]
            _ = output(of: rex, arguments)
        }
        _ = output(of: rex, ["focus", block])
    }

    /// What a tool prints, or nil when it fails or takes more than a few seconds.
    private static func output(of tool: URL, _ arguments: [String], environment: [String: String]? = nil) -> Data? {
        let task = Process()
        task.executableURL = tool
        task.arguments = arguments
        if let environment { task.environment = environment }
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let limit = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4, execute: limit)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        limit.cancel()
        return task.terminationStatus == 0 ? data : nil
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
