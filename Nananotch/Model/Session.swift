import Foundation

/// One Claude Code session as the notch shows it.
struct Session: Identifiable, Equatable {
    enum Phase: Equatable {
        /// Open, nothing happening.
        case idle
        /// Mid-turn. The label says what it's doing: "Thinking", "Editing files".
        case working(String)
        /// Blocked on a permission prompt.
        case needsApproval
        /// Blocked on a question for the person.
        case needsAnswer
        /// The turn ended and the reply is waiting to be read.
        case finished
    }

    let id: String
    /// The name Claude Code gave the session, when it has one.
    var title: String?
    var directory: String?
    var pid: Int32?
    /// The Claude desktop app's own id for the session, when the app hosts it.
    var hostSessionID: String?
    var phase: Phase = .idle
    var phaseSince: Date
    /// When the turn in progress began; drives the elapsed timer.
    var turnStarted: Date?
    /// False from the moment a turn finishes until the panel is next opened.
    var seen = true
    /// First line of Claude's closing message for a finished turn.
    var lastMessage: String?
    /// A prompt that can be answered from the notch.
    var request: PromptRequest?

    var lastHookEvent: Date?
    /// When you were last in the session: when you last went to it through
    /// the notch, or sent it a prompt. Nil when neither has happened since
    /// the app started.
    var lastVisited: Date?
    /// The tool label in effect before a prompt interrupted it.
    var labelBeforePrompt: String?

    var needsAttention: Bool {
        phase == .needsApproval || phase == .needsAnswer
    }

    var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    /// What to call the session: its own name, else the folder it runs in.
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let directory, !directory.isEmpty {
            return URL(fileURLWithPath: directory).lastPathComponent
        }
        return "Claude Code"
    }
}

/// The "don't ask again" that Claude Code suggests alongside a permission
/// prompt, and that the notch can hand back with an allow.
///
/// Only suggestions that allow something are ever passed back: a rule that
/// allows, a folder to work in, or the mode that stops asking before edits.
/// Anything else Claude Code might suggest, such as a mode that stops it
/// asking about everything, is left to its own prompt.
enum AlwaysAllow {
    /// The suggestions the notch will pass back, unchanged.
    static func usable(_ suggestions: [[String: Any]]) -> [[String: Any]] {
        suggestions.filter { entry in
            switch entry["type"] as? String {
            case "addRules": return entry["behavior"] as? String == "allow" && !rules(in: entry).isEmpty
            case "addDirectories": return !((entry["directories"] as? [String]) ?? []).isEmpty
            case "setMode": return entry["mode"] as? String == "acceptEdits"
            default: return false
            }
        }
    }

    /// What to put on the button, and a line saying what it will do. Nil
    /// when there is nothing usable to offer.
    static func offer(for suggestions: [[String: Any]]) -> PromptRequest.Always? {
        let usable = usable(suggestions)
        guard let first = usable.first else { return nil }
        let label = first["type"] as? String == "setMode" ? "Allow all edits" : "Always allow"
        return PromptRequest.Always(label: label, detail: usable.map(describe).joined(separator: " "))
    }

    private static func rules(in entry: [String: Any]) -> [String] {
        ((entry["rules"] as? [[String: Any]]) ?? []).compactMap { rule in
            guard let tool = rule["toolName"] as? String, !tool.isEmpty else { return nil }
            guard let content = rule["ruleContent"] as? String, !content.isEmpty else { return tool }
            return "\(tool)(\(content))"
        }
    }

    private static func describe(_ entry: [String: Any]) -> String {
        let place: String
        switch entry["destination"] as? String {
        case "session": place = "for this session"
        case "localSettings": place = "in this project, in your own settings for it"
        case "projectSettings": place = "in this project's shared settings"
        case "userSettings": place = "in your settings, for every project"
        default: place = "where Claude Code suggests"
        }
        switch entry["type"] as? String {
        case "addRules": return "Stops Claude Code asking about \(rules(in: entry).joined(separator: ", ")), \(place)."
        case "addDirectories": return "Lets Claude Code work in \(((entry["directories"] as? [String]) ?? []).joined(separator: ", ")), \(place)."
        default: return "Stops Claude Code asking before it edits files, \(place)."
        }
    }
}

/// A prompt Claude Code is holding open that the notch can answer.
struct PromptRequest: Identifiable, Equatable {
    /// The third answer to a permission prompt: allow, and don't ask again.
    struct Always: Equatable {
        let label: String
        /// What choosing it will change, in a sentence.
        let detail: String
    }

    struct Option: Equatable, Identifiable {
        let label: String
        let detail: String?
        var id: String { label }
    }

    enum Kind: Equatable {
        /// Allow or deny a tool call.
        case permission
        /// Pick one answer to a question.
        case choice(question: String, options: [Option])
    }

    let id: UUID
    let sessionID: String
    let toolName: String
    /// One human line: the command's own description, a file name, a URL.
    let headline: String
    /// The literal thing being approved, shown in monospace. Empty when the headline says it all.
    let detail: String
    let kind: Kind
    /// Offered beside Allow and Deny when Claude Code suggests one.
    let always: Always?
    let receivedAt: Date

    /// Approvals the Claude app has to give itself, such as which apps Claude
    /// may use on this Mac. The app's answer carries more than yes or no and
    /// comes back in the tool's input under "_approval". An allow from
    /// anywhere else is sent and changes nothing: the app's dialog stays up.
    static func isAnsweredByTheApp(tool: String, input: [String: Any]) -> Bool {
        input["_approval"] != nil || tool.hasSuffix("__request_access")
    }

    /// Builds the prompt for a hook event, or nil when it isn't one the notch can answer.
    static func make(id: UUID, event: HookEvent, now: Date) -> PromptRequest? {
        guard let tool = event.toolName else { return nil }
        guard !isAnsweredByTheApp(tool: tool, input: event.toolInput) else { return nil }
        guard tool == "AskUserQuestion" else {
            let summary = ToolDescription.summary(tool: tool, input: event.toolInput)
            return PromptRequest(id: id, sessionID: event.sessionID, toolName: tool, headline: summary.headline,
                                 detail: summary.detail, kind: .permission,
                                 always: AlwaysAllow.offer(for: event.permissionSuggestions), receivedAt: now)
        }
        // One single-choice question fits a row of buttons. Anything richer is
        // left to Claude Code's own dialog.
        guard let questions = event.toolInput["questions"] as? [[String: Any]], questions.count == 1,
              let question = questions.first, question["multiSelect"] as? Bool != true,
              let text = question["question"] as? String,
              let rawOptions = question["options"] as? [[String: Any]] else { return nil }
        let options = rawOptions.compactMap { raw -> Option? in
            guard let label = raw["label"] as? String, !label.isEmpty else { return nil }
            return Option(label: label, detail: raw["description"] as? String)
        }
        guard !options.isEmpty else { return nil }
        return PromptRequest(id: id, sessionID: event.sessionID, toolName: tool, headline: text, detail: "",
                             kind: .choice(question: text, options: options), always: nil, receivedAt: now)
    }
}

extension Session {
    /// Moves to a new phase. Swapping one kind of work for another keeps the
    /// clock running, so the timer covers the whole turn.
    mutating func setPhase(_ newPhase: Phase, at date: Date) {
        guard newPhase != phase else { return }
        if case .working = phase, case .working = newPhase {
            phase = newPhase
            return
        }
        phase = newPhase
        phaseSince = date
        // A session that has just stopped to wait on you is news, the same
        // as a finished turn: unread until the panel is next opened.
        if needsAttention { seen = false }
    }
}

/// The single most important thing going on, for the compact view beside the notch.
enum Headline: Equatable {
    /// Nothing to show.
    case quiet
    /// A session has stopped until you decide something. This comes before
    /// anything else, and stays until it's answered.
    case decision
    /// A session is mid-turn.
    case working(since: Date, label: String)
    /// A finished turn hasn't been looked at yet.
    case unread
}
