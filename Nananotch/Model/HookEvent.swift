import Foundation

/// A hook payload from Claude Code, as forwarded by the helper.
struct HookEvent {
    let name: String
    let sessionID: String
    let directory: String?
    /// The helper's parent process: Claude Code, or the shell it used to run the hook.
    let parentPID: Int32?
    let toolName: String?
    let toolInput: [String: Any]
    /// The permission changes Claude Code suggests alongside a prompt: what
    /// its own "don't ask again" would apply.
    let permissionSuggestions: [[String: Any]]
    let notificationType: String?
    let message: String?
    let lastAssistantMessage: String?
    /// True when the helper is holding its connection open for an answer.
    let wantsReply: Bool

    init?(envelope: [String: Any]) {
        guard let hook = envelope["hook"] as? [String: Any],
              let name = hook["hook_event_name"] as? String,
              let sessionID = hook["session_id"] as? String, !sessionID.isEmpty else { return nil }
        self.name = name
        self.sessionID = sessionID
        directory = hook["cwd"] as? String
        parentPID = (envelope["pid"] as? Int).flatMap { Int32(exactly: $0) }
        toolName = hook["tool_name"] as? String
        toolInput = hook["tool_input"] as? [String: Any] ?? [:]
        permissionSuggestions = hook["permission_suggestions"] as? [[String: Any]] ?? []
        notificationType = hook["notification_type"] as? String
        message = hook["message"] as? String
        lastAssistantMessage = hook["last_assistant_message"] as? String
        wantsReply = envelope["reply"] as? Bool ?? false
    }
}

/// Plain-language descriptions of tool calls.
enum ToolDescription {
    /// What a session is doing while the tool runs.
    static func activity(for tool: String?) -> String {
        guard let tool else { return "Working" }
        switch tool {
        case "Bash", "BashOutput", "KillShell": return "Running a command"
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return "Editing files"
        case "Read": return "Reading"
        case "Grep", "Glob", "LS": return "Searching"
        case "WebFetch", "WebSearch": return "Browsing"
        case "Task", "Agent": return "Delegating"
        case "TodoWrite": return "Planning"
        case "AskUserQuestion": return "Asking a question"
        default: return "Using a tool"
        }
    }

    /// A readable name for the tool in a permission prompt.
    static func name(for tool: String) -> String {
        guard tool.hasPrefix("mcp__") else { return tool }
        let parts = tool.dropFirst(5).components(separatedBy: "__")
        guard parts.count >= 2 else { return tool }
        let action = parts.dropFirst().joined(separator: " ").replacingOccurrences(of: "_", with: " ")
        return "\(parts[0]) · \(action)"
    }

    /// The human line and the literal detail for a permission prompt.
    static func summary(tool: String, input: [String: Any]) -> (headline: String, detail: String) {
        func string(_ key: String) -> String? {
            (input[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        func fileName(_ path: String) -> String {
            URL(fileURLWithPath: path).lastPathComponent
        }
        switch tool {
        case "Bash":
            return (string("description") ?? "Run a command", string("command") ?? "")
        case "Edit", "MultiEdit", "NotebookEdit":
            let path = string("file_path") ?? string("notebook_path") ?? ""
            return ("Edit \(fileName(path))", path)
        case "Write":
            let path = string("file_path") ?? ""
            return ("Write \(fileName(path))", path)
        case "Read":
            let path = string("file_path") ?? ""
            return ("Read \(fileName(path))", path)
        case "WebFetch":
            return ("Fetch a web page", string("url") ?? "")
        case "WebSearch":
            return ("Search the web", string("query") ?? "")
        default:
            return ("Use \(name(for: tool))", compact(input))
        }
    }

    private static func compact(_ input: [String: Any]) -> String {
        guard !input.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text.count > 240 ? String(text.prefix(240)) + "…" : text
    }
}
