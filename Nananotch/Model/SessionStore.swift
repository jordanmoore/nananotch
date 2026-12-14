import Foundation

/// A session as Claude Code lists it in its own registry of running sessions.
struct RegistryEntry: Equatable {
    let sessionID: String
    let pid: Int32
    let directory: String?
    let name: String?
    /// "busy" or "idle" in the versions seen so far.
    let status: String?
    let statusUpdatedAt: Date?
    /// The Claude desktop app's id for the session, when the app hosts it.
    var hostSessionID: String? = nil
    /// A session the Claude desktop app started ahead of time, to have one
    /// ready for the next new chat. Nobody has begun it: the app keeps no
    /// record for it until somebody does.
    var isSpare = false
}

/// Works out what each session is doing from two feeds: hook events, which say
/// exactly what is happening, and Claude Code's session registry, which says
/// which sessions exist and whether each is busy.
struct SessionStore {
    private(set) var sessions: [String: Session] = [:]
    private var registryIDs: Set<String> = []

    // MARK: Hook events

    /// Applies a hook event. `requestID` is set when the helper is waiting for an
    /// answer; the returned prompt is the one to show, or nil to decline it.
    @discardableResult
    mutating func apply(_ event: HookEvent, requestID: UUID? = nil, now: Date) -> PromptRequest? {
        if event.name == "SessionEnd" {
            sessions[event.sessionID] = nil
            return nil
        }
        // Claude Code starts short-lived sessions of its own that never do
        // anything. A session is shown once it is listed or has acted.
        if event.name == "SessionStart", sessions[event.sessionID] == nil { return nil }
        // Claude Code compacts a session that has sat unused for most of an
        // hour, by itself, to have it ready for the next turn. That isn't
        // the session doing anything, and nothing says when it's over. A
        // compaction relabels a turn that's under way; it never starts one.
        if event.name == "PreCompact", sessions[event.sessionID]?.isWorking != true { return nil }

        var session = sessions[event.sessionID] ?? Session(id: event.sessionID, phaseSince: now)
        if let directory = event.directory { session.directory = directory }
        session.lastHookEvent = now
        var prompt: PromptRequest?

        switch event.name {
        case "UserPromptSubmit":
            // Sending a prompt is proof of having been there.
            session.lastVisited = now
            session.turnStarted = now
            session.request = nil
            session.lastMessage = nil
            session.seen = true
            session.setPhase(.working("Thinking"), at: now)

        case "PreToolUse":
            session.request = nil
            if session.turnStarted == nil { session.turnStarted = now }
            switch event.toolName {
            case "AskUserQuestion": session.setPhase(.needsAnswer, at: now)
            case "ExitPlanMode": session.setPhase(.needsApproval, at: now)
            default: session.setPhase(.working(ToolDescription.activity(for: event.toolName)), at: now)
            }

        case "PostToolUse", "PostToolUseFailure":
            session.request = nil
            if session.turnStarted == nil { session.turnStarted = now }
            session.setPhase(.working("Thinking"), at: now)

        case "PreCompact":
            session.setPhase(.working("Compacting"), at: now)

        case "PermissionRequest":
            if case .working(let label) = session.phase { session.labelBeforePrompt = label }
            prompt = requestID.flatMap { PromptRequest.make(id: $0, event: event, now: now) }
            session.request = prompt
            session.setPhase(event.toolName == "AskUserQuestion" ? .needsAnswer : .needsApproval, at: now)

        case "Notification":
            switch event.notificationType {
            case "permission_prompt":
                if !session.needsAttention {
                    if case .working(let label) = session.phase { session.labelBeforePrompt = label }
                    session.setPhase(.needsApproval, at: now)
                }
            case "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input":
                if !session.needsAttention { session.setPhase(.needsAnswer, at: now) }
            case "idle_prompt":
                if session.isWorking { finish(&session, message: nil, at: now) }
            default:
                break
            }

        case "Stop", "StopFailure":
            finish(&session, message: event.lastAssistantMessage, at: now)

        case "Interrupt":
            session.request = nil
            session.turnStarted = nil
            session.setPhase(.idle, at: now)

        default:
            break
        }

        sessions[event.sessionID] = session
        return prompt
    }

    private func finish(_ session: inout Session, message: String?, at date: Date) {
        session.request = nil
        session.turnStarted = nil
        session.lastMessage = Self.firstLine(of: message)
        session.seen = false
        session.setPhase(.finished, at: date)
    }

    /// Takes a prompt off its session once it's been dealt with.
    /// - Parameter resolved: true when the prompt was answered (here or in Claude
    ///   Code); false when it's still open but can no longer be answered here.
    mutating func clearRequest(_ id: UUID, resolved: Bool, now: Date) {
        guard var session = sessions.values.first(where: { $0.request?.id == id }) else { return }
        session.request = nil
        if resolved, session.needsAttention {
            session.setPhase(.working(session.labelBeforePrompt ?? "Working"), at: now)
        }
        sessions[session.id] = session
    }

    // MARK: Registry

    /// Applies the current registry listing, or nil when there is no registry.
    mutating func apply(registry entries: [RegistryEntry]?, now: Date) {
        guard let entries else {
            registryIDs = []
            return
        }
        var listed = Set<String>()
        for entry in entries {
            // A spare session isn't one the person has started, whatever its
            // process says it's doing. It's shown once it has acted.
            if entry.isSpare, sessions[entry.sessionID] == nil { continue }
            listed.insert(entry.sessionID)
            let statusDate = entry.statusUpdatedAt ?? now
            var session = sessions[entry.sessionID] ?? Session(id: entry.sessionID, phaseSince: statusDate)
            if let name = entry.name, !name.isEmpty { session.title = name }
            if let directory = entry.directory { session.directory = directory }
            session.pid = entry.pid
            if let hostSessionID = entry.hostSessionID { session.hostSessionID = hostSessionID }
            reconcile(&session, status: entry.status, statusDate: statusDate)
            sessions[entry.sessionID] = session
        }
        // A session the registry listed and no longer does has exited.
        for id in registryIDs.subtracting(listed) { sessions[id] = nil }
        registryIDs = listed
    }

    private func reconcile(_ session: inout Session, status: String?, statusDate: Date) {
        guard let status else { return }
        // Hooks say more than the registry does, so the registry only overrules
        // them when its news is more recent than the last hook event.
        if let lastHook = session.lastHookEvent, lastHook >= statusDate { return }

        switch status {
        case "busy":
            guard !session.isWorking, !session.needsAttention else { return }
            session.turnStarted = statusDate
            session.lastMessage = nil
            session.seen = true
            session.setPhase(.working("Working"), at: statusDate)

        case "idle":
            guard session.isWorking || session.needsAttention else { return }
            if session.lastHookEvent == nil {
                // No hooks: going quiet is the only sign that the turn finished.
                finish(&session, message: nil, at: statusDate)
            } else {
                // Hooks announce a finished turn themselves. Going quiet without
                // one means the turn was interrupted.
                session.request = nil
                session.turnStarted = nil
                session.setPhase(.idle, at: statusDate)
            }

        default:
            // A status this version doesn't know. Anything that reads like
            // waiting on the person is worth flagging; the rest is left alone.
            let waiting = ["wait", "input", "permission", "approv"].contains { status.lowercased().contains($0) }
            if waiting, !session.needsAttention {
                if case .working(let label) = session.phase { session.labelBeforePrompt = label }
                session.setPhase(.needsAnswer, at: statusDate)
            }
        }
    }

    // MARK: Housekeeping

    /// Marks every finished turn as read. Returns whether anything changed.
    @discardableResult
    mutating func markSeen() -> Bool {
        var changed = false
        for (id, session) in sessions where !session.seen {
            sessions[id]?.seen = true
            changed = true
        }
        return changed
    }

    /// Drops sessions known only through hooks once their process has gone, or
    /// once they've been silent for half a day.
    mutating func prune(now: Date, isAlive: (Int32) -> Bool) {
        for (id, session) in sessions where !registryIDs.contains(id) {
            if let pid = session.pid, !isAlive(pid) {
                sessions[id] = nil
            } else if let last = session.lastHookEvent, now.timeIntervalSince(last) > 12 * 3600 {
                sessions[id] = nil
            }
        }
    }

    mutating func setPID(_ pid: Int32, for sessionID: String) {
        guard sessions[sessionID]?.pid == nil else { return }
        sessions[sessionID]?.pid = pid
    }

    // MARK: Reading

    /// Sessions in the order they need you: blocked on a prompt, finished and
    /// waiting to be read, still working, then the rest.
    var ordered: [Session] {
        sessions.values.sorted { first, second in
            let ranks = (Self.rank(first), Self.rank(second))
            if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
            if first.phaseSince != second.phaseSince { return first.phaseSince > second.phaseSince }
            return first.id < second.id
        }
    }

    /// The session that most needs you, if any does: one waiting on a
    /// decision, else one that has finished and not been looked at.
    var mostPressing: Session? {
        ordered.first { Self.rank($0) <= 1 }
    }

    /// The session where something happened most recently, whatever it was:
    /// a turn starting, finishing, or the session going idle.
    var mostRecent: Session? {
        ordered.max { $0.phaseSince < $1.phaseSince }
    }

    /// Notes that the person has gone to a session.
    mutating func visit(_ id: String, at date: Date) {
        sessions[id]?.lastVisited = date
    }

    /// The session you were in most recently, if you've been in any.
    var lastVisited: Session? {
        Self.latestVisit(among: Array(sessions.values))
    }

    /// Where Space goes: somewhere worth going that isn't where you are.
    ///
    /// A session stopped on a decision comes first, even the one you're in:
    /// nothing moves there until it's answered. Then a finished turn you
    /// haven't looked at. With nothing asking for you, it's the session you
    /// were in before this one, so that Space twice takes you there and back.
    /// Failing all of those, wherever something happened last.
    ///
    /// - Parameter here: the session you're taken to be in, if any.
    func spaceTarget(here: String?) -> Session? {
        let ordered = ordered
        if let waiting = ordered.first(where: \.needsAttention) { return waiting }
        let elsewhere = ordered.filter { $0.id != here }
        if let unread = elsewhere.first(where: { $0.phase == .finished && !$0.seen }) { return unread }
        if let before = Self.latestVisit(among: elsewhere) { return before }
        return elsewhere.max { $0.phaseSince < $1.phaseSince } ?? ordered.first
    }

    private static func latestVisit(among sessions: [Session]) -> Session? {
        sessions.filter { $0.lastVisited != nil }.max { first, second in
            let dates = (first.lastVisited ?? .distantPast, second.lastVisited ?? .distantPast)
            return dates.0 != dates.1 ? dates.0 < dates.1 : first.id > second.id
        }
    }

    var headline: Headline {
        let all = sessions.values
        // A session waiting on a decision is stopped until it gets one, so
        // it shows ahead of everything, work in progress included.
        if all.contains(where: \.needsAttention) { return .decision }
        let working = all.filter(\.isWorking).max { first, second in
            (first.turnStarted ?? first.phaseSince) < (second.turnStarted ?? second.phaseSince)
        }
        if let working, case .working(let label) = working.phase {
            return .working(since: working.turnStarted ?? working.phaseSince, label: label)
        }
        if all.contains(where: { !$0.seen && $0.phase == .finished }) { return .unread }
        return .quiet
    }

    private static func rank(_ session: Session) -> Int {
        switch session.phase {
        case .needsApproval, .needsAnswer: return 0
        case .finished: return session.seen ? 3 : 1
        case .working: return 2
        case .idle: return 4
        }
    }

    private static func firstLine(of message: String?) -> String? {
        guard let message else { return nil }
        let line = message
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        guard let line else { return nil }
        // Markdown markers read as noise in a one-line preview.
        let plain = line
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "#>-* "))
        return plain.isEmpty ? nil : String(plain.prefix(160))
    }
}

/// The text the helper prints for Claude Code in answer to a prompt.
enum PromptReply {
    /// - Parameter suggestions: Claude Code's own suggested permission
    ///   changes, handed back unchanged so that it applies them: its
    ///   "don't ask again".
    static func allow(applying suggestions: [[String: Any]] = []) -> String {
        suggestions.isEmpty ? line(["behavior": "allow"]) : line(["behavior": "allow", "updatedPermissions": suggestions])
    }

    static func deny(message: String = "Denied from the notch.") -> String {
        line(["behavior": "deny", "message": message])
    }

    /// Answers a single-choice question by echoing the tool input with the choice added.
    static func answer(question: String, label: String, originalInput: [String: Any]) -> String {
        var input = originalInput
        input["answers"] = [question: label]
        return line(["behavior": "allow", "updatedInput": input])
    }

    private static func line(_ decision: [String: Any]) -> String {
        let output: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PermissionRequest",
                "decision": decision,
            ] as [String: Any],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }
}
