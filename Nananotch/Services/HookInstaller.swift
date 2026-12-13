import Foundation

/// Adds the app's hooks to a Claude Code settings document and takes them out
/// again. Works on the document only; reading and writing the file is
/// `ClaudeLink`'s job.
struct HookInstaller {
    struct Failure: Error, Equatable {
        let reason: String
    }

    /// What the settings currently contain.
    struct State: Equatable {
        /// Sessions report what they are doing.
        var reportsSessions = false
        /// Permission prompts can be answered from the notch.
        var answersPrompts = false
    }

    /// Events that describe what a session is doing. All have been part of
    /// Claude Code for a long time, so older versions accept the settings too.
    static let statusEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse",
        "Notification", "Stop", "PreCompact", "SessionEnd",
    ]
    static let promptEvent = "PermissionRequest"

    /// Full path of the installed helper.
    let helperPath: String
    /// Where the helper was installed under a name the app had before this
    /// one. Hooks still pointing there are cleared out along with the app's
    /// own, but don't count as connected.
    var formerHelperPaths: [String] = []

    var command: String {
        "'" + helperPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func isOurs(_ command: String) -> Bool {
        command.contains(helperPath)
    }

    private func wasEverOurs(_ command: String) -> Bool {
        isOurs(command) || formerHelperPaths.contains { command.contains($0) }
    }

    // MARK: Reading

    func state(of settings: JSONValue) -> State {
        let hooks = settings["hooks"]
        func has(_ event: String) -> Bool {
            (hooks?[event]?.arrayValue ?? []).contains { group in
                (group["hooks"]?.arrayValue ?? []).contains { isOurs($0["command"]?.stringValue ?? "") }
            }
        }
        return State(reportsSessions: Self.statusEvents.allSatisfy(has), answersPrompts: has(Self.promptEvent))
    }

    // MARK: Changing

    /// Adds the hooks. Safe to repeat: existing entries of the app's are
    /// replaced, never duplicated, and nobody else's are touched.
    func install(into settings: inout JSONValue, answerPrompts: Bool) throws {
        guard settings.members != nil else { throw Failure(reason: "The settings file isn't a JSON object.") }

        var hooks = settings["hooks"] ?? .emptyObject
        guard hooks.members != nil else { throw Failure(reason: "The “hooks” setting isn't an object.") }

        for event in Self.statusEvents {
            hooks[event] = .array(try groupsWithoutOurs(hooks[event], event: event) + [group(timeout: 5)])
        }
        let promptGroups = try groupsWithoutOurs(hooks[Self.promptEvent], event: Self.promptEvent)
        if answerPrompts {
            hooks[Self.promptEvent] = .array(promptGroups + [group(timeout: 300)])
        } else {
            hooks[Self.promptEvent] = promptGroups.isEmpty ? nil : .array(promptGroups)
        }
        settings["hooks"] = hooks
    }

    /// Removes everything `install` added.
    func uninstall(from settings: inout JSONValue) throws {
        guard settings.members != nil else { throw Failure(reason: "The settings file isn't a JSON object.") }
        guard var hooks = settings["hooks"], let members = hooks.members else { return }

        for member in members {
            let remaining = try groupsWithoutOurs(member.value, event: member.key)
            hooks[member.key] = remaining.isEmpty ? nil : .array(remaining)
        }
        settings["hooks"] = hooks.members?.isEmpty == true ? nil : hooks
    }

    private func group(timeout: Int) -> JSONValue {
        .record([
            "hooks": .array([
                .record([
                    "type": .string("command"),
                    "command": .string(command),
                    "timeout": .number(String(timeout)),
                ]),
            ]),
        ])
    }

    /// The hook groups for one event with the app's commands taken out. A group
    /// that held nothing else goes with them.
    private func groupsWithoutOurs(_ value: JSONValue?, event: String) throws -> [JSONValue] {
        guard let value else { return [] }
        guard let groups = value.arrayValue else { throw Failure(reason: "The hooks for “\(event)” aren't a list.") }
        return groups.compactMap { group in
            guard let entries = group["hooks"]?.arrayValue else { return group }
            let kept = entries.filter { !wasEverOurs($0["command"]?.stringValue ?? "") }
            if kept.count == entries.count { return group }
            if kept.isEmpty { return nil }
            var trimmed = group
            trimmed["hooks"] = .array(kept)
            return trimmed
        }
    }
}
