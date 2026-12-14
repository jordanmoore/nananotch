import XCTest
@testable import Nananotch

final class SessionStoreTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func hook(_ name: String, session: String = "s1", extra: [String: Any] = [:], reply: Bool = false) -> HookEvent {
        var payload: [String: Any] = ["hook_event_name": name, "session_id": session, "cwd": "/work/harbour"]
        payload.merge(extra) { _, new in new }
        return HookEvent(envelope: ["v": 1, "pid": 4242, "reply": reply, "hook": payload])!
    }

    private func entry(_ id: String = "s1", status: String, at offset: TimeInterval, name: String? = "Importer") -> RegistryEntry {
        RegistryEntry(sessionID: id, pid: 100, directory: "/work/harbour", name: name, status: status,
                      statusUpdatedAt: start.addingTimeInterval(offset))
    }

    // MARK: Hooks

    func testATurnMovesThroughThinkingToolAndFinished() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Thinking"))
        XCTAssertEqual(store.sessions["s1"]?.turnStarted, start)

        store.apply(hook("PreToolUse", extra: ["tool_name": "Bash"]), now: start.addingTimeInterval(5))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Running a command"))
        // Changing tools doesn't restart the clock.
        XCTAssertEqual(store.sessions["s1"]?.phaseSince, start)

        store.apply(hook("PostToolUse", extra: ["tool_name": "Bash"]), now: start.addingTimeInterval(9))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Thinking"))

        store.apply(hook("Stop", extra: ["last_assistant_message": "\n## Done\nAll **48** tests pass."]), now: start.addingTimeInterval(20))
        let session = store.sessions["s1"]
        XCTAssertEqual(session?.phase, .finished)
        XCTAssertEqual(session?.seen, false)
        XCTAssertEqual(session?.lastMessage, "Done")
        XCTAssertNil(session?.turnStarted)
        XCTAssertEqual(store.headline, .unread)

        XCTAssertTrue(store.markSeen())
        XCTAssertEqual(store.headline, .quiet)
        XCTAssertFalse(store.markSeen())
    }

    func testSessionStartAloneShowsNothing() {
        var store = SessionStore()
        store.apply(hook("SessionStart"), now: start)
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testASessionCompactedWhileItSitsUnusedIsNotWorking() {
        var store = SessionStore()
        store.apply(registry: [entry(status: "idle", at: 0)], now: start)
        store.apply(hook("UserPromptSubmit"), now: start.addingTimeInterval(1))
        store.apply(hook("Stop"), now: start.addingTimeInterval(30))
        store.markSeen()
        let before = store.sessions["s1"]

        // Most of an hour later, with nobody there, Claude Code compacts it.
        let later = start.addingTimeInterval(54 * 60)
        for trigger in ["auto", "manual"] {
            store.apply(hook("PreCompact", extra: ["trigger": trigger]), now: later)
            XCTAssertEqual(store.sessions["s1"], before, trigger)
        }
        store.apply(registry: [entry(status: "idle", at: 0)], now: later.addingTimeInterval(5))
        XCTAssertEqual(store.sessions["s1"]?.phase, .finished)
        XCTAssertEqual(store.headline, .quiet)

        // It hasn't been taken for a sign of life: the next turn starts as any other does.
        store.apply(registry: [entry(status: "busy", at: 55 * 60)], now: start.addingTimeInterval(55 * 60))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Working"))
    }

    func testACompactionAloneShowsNothing() {
        var store = SessionStore()
        store.apply(hook("PreCompact", extra: ["trigger": "auto"]), now: start)
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testACompactionDoesNotCoverUpADecision() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(hook("PreToolUse", extra: ["tool_name": "AskUserQuestion"]), now: start.addingTimeInterval(2))
        store.apply(hook("PreCompact", extra: ["trigger": "auto"]), now: start.addingTimeInterval(60))
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsAnswer)
    }

    func testACompactionPartWayThroughATurnIsShownAndTheTurnGoesOn() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(hook("PreCompact", extra: ["trigger": "auto"]), now: start.addingTimeInterval(4))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Compacting"))
        // The clock is the turn's, not the compaction's.
        XCTAssertEqual(store.sessions["s1"]?.phaseSince, start)

        store.apply(hook("PreToolUse", extra: ["tool_name": "Bash"]), now: start.addingTimeInterval(90))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Running a command"))
        store.apply(hook("Stop"), now: start.addingTimeInterval(120))
        XCTAssertEqual(store.sessions["s1"]?.phase, .finished)
    }

    func testSessionEndRemovesTheSession() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(hook("SessionEnd"), now: start.addingTimeInterval(1))
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testPermissionRequestBecomesAPromptAndResumesWhenAnswered() throws {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(hook("PreToolUse", extra: ["tool_name": "Bash"]), now: start.addingTimeInterval(1))

        let id = UUID()
        let request = store.apply(
            hook("PermissionRequest", extra: ["tool_name": "Bash", "tool_input": ["command": "git push", "description": "Push the branch"]], reply: true),
            requestID: id, now: start.addingTimeInterval(2)
        )
        let prompt = try XCTUnwrap(request)
        XCTAssertEqual(prompt.id, id)
        XCTAssertEqual(prompt.headline, "Push the branch")
        XCTAssertEqual(prompt.detail, "git push")
        XCTAssertEqual(prompt.kind, .permission)
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsApproval)
        // Waiting on a decision leads the indicator, and looking at the panel doesn't clear it.
        XCTAssertEqual(store.headline, .decision)
        store.markSeen()
        XCTAssertEqual(store.headline, .decision)

        store.clearRequest(id, resolved: true, now: start.addingTimeInterval(4))
        XCTAssertNil(store.sessions["s1"]?.request)
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Running a command"))
    }

    func testAPromptThatTimedOutStaysWaitingWithoutButtons() {
        var store = SessionStore()
        let id = UUID()
        store.apply(hook("PermissionRequest", extra: ["tool_name": "Write", "tool_input": ["file_path": "/work/a.txt"]], reply: true),
                    requestID: id, now: start)
        store.clearRequest(id, resolved: false, now: start.addingTimeInterval(290))
        XCTAssertNil(store.sessions["s1"]?.request)
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsApproval)
    }

    func testTheNextEventClearsAPrompt() {
        var store = SessionStore()
        store.apply(hook("PermissionRequest", extra: ["tool_name": "Bash", "tool_input": ["command": "ls"]], reply: true),
                    requestID: UUID(), now: start)
        store.apply(hook("PostToolUse", extra: ["tool_name": "Bash"]), now: start.addingTimeInterval(3))
        XCTAssertNil(store.sessions["s1"]?.request)
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Thinking"))
    }

    func testASingleChoiceQuestionBecomesButtons() throws {
        var store = SessionStore()
        let input: [String: Any] = ["questions": [[
            "question": "Which timezone?", "header": "Timezone", "multiSelect": false,
            "options": [["label": "UTC", "description": "Convert on display"], ["label": "Local"]],
        ]]]
        let request = store.apply(hook("PermissionRequest", extra: ["tool_name": "AskUserQuestion", "tool_input": input], reply: true),
                                  requestID: UUID(), now: start)
        let prompt = try XCTUnwrap(request)
        XCTAssertEqual(prompt.kind, .choice(question: "Which timezone?", options: [
            .init(label: "UTC", detail: "Convert on display"), .init(label: "Local", detail: nil),
        ]))
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsAnswer)
    }

    func testARicherQuestionIsLeftToClaudeCode() {
        var store = SessionStore()
        let input: [String: Any] = ["questions": [
            ["question": "One?", "options": [["label": "A"]]],
            ["question": "Two?", "options": [["label": "B"]]],
        ]]
        let request = store.apply(hook("PermissionRequest", extra: ["tool_name": "AskUserQuestion", "tool_input": input], reply: true),
                                  requestID: UUID(), now: start)
        XCTAssertNil(request)
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsAnswer)
    }

    func testAnApprovalOnlyTheClaudeAppCanGiveIsLeftToIt() {
        var store = SessionStore()
        // Asking to use an app on this Mac: the app's own dialog says which, and
        // its answer comes back in the input. An allow from the notch would do nothing.
        let input: [String: Any] = ["apps": ["Calculator"], "reason": "To add things up.", "_approval": [String: Any]()]
        let request = store.apply(hook("PermissionRequest", extra: ["tool_name": "mcp__computer-use__request_access", "tool_input": input], reply: true),
                                  requestID: UUID(), now: start)
        XCTAssertNil(request)
        XCTAssertNil(store.sessions["s1"]?.request)
        // The session still shows as waiting on you; going to it is how it's answered.
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsApproval)

        XCTAssertTrue(PromptRequest.isAnsweredByTheApp(tool: "mcp__computer-use__request_access", input: ["apps": ["Calculator"]]))
        XCTAssertTrue(PromptRequest.isAnsweredByTheApp(tool: "mcp__files__open", input: ["_approval": NSNull()]))

        // Any other tool is still answered from the notch.
        XCTAssertFalse(PromptRequest.isAnsweredByTheApp(tool: "mcp__computer-use__app_click", input: ["app": "com.apple.calculator"]))
        XCTAssertNotNil(store.apply(hook("PermissionRequest", session: "s2", extra: ["tool_name": "mcp__computer-use__app_click", "tool_input": ["app": "com.apple.calculator"]], reply: true),
                                    requestID: UUID(), now: start))
    }

    func testAskingAQuestionCountsAsWaitingEvenWithoutAPrompt() {
        var store = SessionStore()
        store.apply(hook("PreToolUse", extra: ["tool_name": "AskUserQuestion"]), now: start)
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsAnswer)
    }

    func testPermissionNotificationFlagsTheSession() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(hook("Notification", extra: ["notification_type": "permission_prompt", "message": "Claude needs your permission"]),
                    now: start.addingTimeInterval(6))
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsApproval)
        XCTAssertNil(store.sessions["s1"]?.request)
    }

    // MARK: Registry

    func testRegistryAloneDrivesWorkingAndFinished() {
        var store = SessionStore()
        store.apply(registry: [entry(status: "idle", at: 0)], now: start)
        XCTAssertEqual(store.sessions["s1"]?.phase, .idle)
        XCTAssertEqual(store.sessions["s1"]?.displayTitle, "Importer")

        store.apply(registry: [entry(status: "busy", at: 10)], now: start.addingTimeInterval(11))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Working"))
        XCTAssertEqual(store.sessions["s1"]?.turnStarted, start.addingTimeInterval(10))

        store.apply(registry: [entry(status: "idle", at: 50)], now: start.addingTimeInterval(51))
        XCTAssertEqual(store.sessions["s1"]?.phase, .finished)
        XCTAssertEqual(store.sessions["s1"]?.seen, false)
    }

    func testRegistryDoesNotOverruleNewerHookEvents() {
        var store = SessionStore()
        store.apply(registry: [entry(status: "busy", at: 0)], now: start)
        store.apply(hook("PreToolUse", extra: ["tool_name": "Read"]), now: start.addingTimeInterval(5))
        store.apply(registry: [entry(status: "busy", at: 0)], now: start.addingTimeInterval(6))
        XCTAssertEqual(store.sessions["s1"]?.phase, .working("Reading"))
    }

    func testGoingIdleWithoutAStopEventMeansInterrupted() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(registry: [entry(status: "idle", at: 8)], now: start.addingTimeInterval(9))
        XCTAssertEqual(store.sessions["s1"]?.phase, .idle)
        XCTAssertEqual(store.headline, .quiet)
    }

    func testStopThenIdleStaysFinished() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.apply(hook("Stop"), now: start.addingTimeInterval(8))
        store.apply(registry: [entry(status: "idle", at: 8.2)], now: start.addingTimeInterval(9))
        XCTAssertEqual(store.sessions["s1"]?.phase, .finished)
    }

    func testASessionLeavingTheRegistryIsRemoved() {
        var store = SessionStore()
        store.apply(registry: [entry("s1", status: "idle", at: 0), entry("s2", status: "busy", at: 0)], now: start)
        store.apply(registry: [entry("s2", status: "busy", at: 0)], now: start.addingTimeInterval(2))
        XCTAssertEqual(Array(store.sessions.keys), ["s2"])
    }

    func testAnUnknownWaitingStatusIsFlagged() {
        var store = SessionStore()
        store.apply(registry: [entry(status: "waiting_for_input", at: 0)], now: start)
        XCTAssertEqual(store.sessions["s1"]?.phase, .needsAnswer)
    }

    func testASpareSessionIsNotShownUntilItActs() {
        var store = SessionStore()
        var spare = entry("spare", status: "busy", at: 0, name: "scratch-folder")
        spare.hostSessionID = "local_spare"
        spare.isSpare = true
        store.apply(registry: [entry(status: "idle", at: 0), spare], now: start)
        // The Claude app's spare session says it's busy, and nobody has started it.
        XCTAssertNil(store.sessions["spare"])
        XCTAssertEqual(store.headline, .quiet)

        // Someone starts a chat in it: from then on it's a session like any other.
        store.apply(hook("UserPromptSubmit", session: "spare"), now: start.addingTimeInterval(5))
        XCTAssertEqual(store.sessions["spare"]?.phase, .working("Thinking"))
        store.apply(registry: [entry(status: "idle", at: 0), spare], now: start.addingTimeInterval(6))
        XCTAssertEqual(store.sessions["spare"]?.hostSessionID, "local_spare")

        // Without hooks, it shows once the app has a record for it.
        var other = SessionStore()
        other.apply(registry: [spare], now: start)
        XCTAssertNil(other.sessions["spare"])
        spare.isSpare = false
        other.apply(registry: [spare], now: start.addingTimeInterval(2))
        XCTAssertNotNil(other.sessions["spare"])
    }

    // MARK: Order and housekeeping

    func testSessionsAreOrderedByHowMuchTheyNeedYou() {
        var store = SessionStore()
        store.apply(registry: [entry("idle", status: "idle", at: 0, name: nil)], now: start)
        store.apply(hook("UserPromptSubmit", session: "done"), now: start)
        store.apply(hook("Stop", session: "done"), now: start.addingTimeInterval(1))
        store.apply(hook("UserPromptSubmit", session: "busy"), now: start.addingTimeInterval(2))
        store.apply(hook("Notification", session: "ask", extra: ["notification_type": "permission_prompt"]), now: start.addingTimeInterval(3))
        // A finished turn waiting to be read comes ahead of one still working.
        XCTAssertEqual(store.ordered.map(\.id), ["ask", "done", "busy", "idle"])
        store.markSeen()
        XCTAssertEqual(store.ordered.map(\.id), ["ask", "busy", "done", "idle"])
        // A session waiting on a decision leads the indicator, even with another at work.
        XCTAssertEqual(store.headline, .decision)
        store.apply(hook("SessionEnd", session: "ask"), now: start.addingTimeInterval(4))
        XCTAssertEqual(store.headline, .working(since: start.addingTimeInterval(2), label: "Thinking"))
    }

    func testTheSessionThatMostNeedsYou() {
        var store = SessionStore()
        XCTAssertNil(store.mostPressing)
        // A session at work doesn't need you.
        store.apply(hook("UserPromptSubmit", session: "busy"), now: start)
        XCTAssertNil(store.mostPressing)
        store.apply(hook("UserPromptSubmit", session: "done"), now: start)
        store.apply(hook("Stop", session: "done"), now: start.addingTimeInterval(1))
        XCTAssertEqual(store.mostPressing?.id, "done")
        // One waiting on a decision comes ahead of one that has finished.
        store.apply(hook("Notification", session: "ask", extra: ["notification_type": "permission_prompt"]), now: start.addingTimeInterval(2))
        XCTAssertEqual(store.mostPressing?.id, "ask")
        // Once looked at, a finished turn no longer counts. One still waiting does.
        store.markSeen()
        XCTAssertEqual(store.mostPressing?.id, "ask")
        store.apply(hook("SessionEnd", session: "ask"), now: start.addingTimeInterval(3))
        XCTAssertNil(store.mostPressing)
    }

    func testSpaceGoesBackToTheSessionYouWereInBefore() {
        var store = SessionStore()
        store.apply(registry: [entry("a", status: "idle", at: 0), entry("b", status: "idle", at: 10), entry("c", status: "idle", at: 20)], now: start)
        // Nothing has been visited yet: wherever something happened last.
        XCTAssertEqual(store.spaceTarget(here: nil)?.id, "c")

        // You go to a, then to b. In b, Space takes you back to a; in a, back to b.
        store.visit("a", at: start.addingTimeInterval(30))
        store.visit("b", at: start.addingTimeInterval(40))
        XCTAssertEqual(store.lastVisited?.id, "b")
        XCTAssertEqual(store.spaceTarget(here: "b")?.id, "a")
        store.visit("a", at: start.addingTimeInterval(50))
        XCTAssertEqual(store.spaceTarget(here: "a")?.id, "b")

        // From some other app, it's the session you were in last.
        XCTAssertEqual(store.spaceTarget(here: nil)?.id, "a")

        // Sending a prompt counts as being there.
        store.apply(hook("UserPromptSubmit", session: "c"), now: start.addingTimeInterval(60))
        XCTAssertEqual(store.lastVisited?.id, "c")
        store.apply(hook("Stop", session: "c"), now: start.addingTimeInterval(61))
        _ = store.markSeen()
        XCTAssertEqual(store.spaceTarget(here: "c")?.id, "a")
    }

    func testSpaceGoesToWhatNeedsYouBeforeGoingBack() {
        var store = SessionStore()
        store.apply(registry: [entry("a", status: "idle", at: 0), entry("b", status: "idle", at: 0), entry("c", status: "idle", at: 0)], now: start)
        store.visit("a", at: start.addingTimeInterval(1))
        store.visit("b", at: start.addingTimeInterval(2))

        // A turn finishes somewhere else: that comes before going back.
        store.apply(hook("UserPromptSubmit", session: "c"), now: start.addingTimeInterval(3))
        store.visit("b", at: start.addingTimeInterval(4))
        store.apply(hook("Stop", session: "c"), now: start.addingTimeInterval(5))
        XCTAssertEqual(store.spaceTarget(here: "b")?.id, "c")

        // A turn that finished in the session you're in doesn't keep you there.
        _ = store.markSeen()
        store.apply(hook("UserPromptSubmit", session: "b"), now: start.addingTimeInterval(6))
        store.apply(hook("Stop", session: "b"), now: start.addingTimeInterval(7))
        XCTAssertEqual(store.spaceTarget(here: "b")?.id, "c")
        // Seen from another app, it's the one to go to.
        XCTAssertEqual(store.spaceTarget(here: nil)?.id, "b")

        // A session stopped on a decision comes first, even the one you're in.
        store.apply(hook("PermissionRequest", session: "b", extra: ["tool_name": "Bash", "tool_input": ["command": "ls"]], reply: true),
                    requestID: UUID(), now: start.addingTimeInterval(8))
        XCTAssertEqual(store.spaceTarget(here: "b")?.id, "b")

        // With one session there is nowhere else to go.
        var alone = SessionStore()
        alone.apply(registry: [entry("a", status: "idle", at: 0)], now: start)
        alone.visit("a", at: start)
        XCTAssertEqual(alone.spaceTarget(here: "a")?.id, "a")
    }

    func testTheMostRecentSessionIsWhereSomethingLastHappened() {
        var store = SessionStore()
        XCTAssertNil(store.mostRecent)
        store.apply(hook("UserPromptSubmit", session: "long"), now: start)
        store.apply(hook("UserPromptSubmit", session: "done"), now: start.addingTimeInterval(1))
        store.apply(hook("Stop", session: "done"), now: start.addingTimeInterval(60))
        store.markSeen()
        // The one still working ranks first in the list, but the other finished more recently.
        XCTAssertEqual(store.ordered.first?.id, "long")
        XCTAssertEqual(store.mostRecent?.id, "done")
        XCTAssertNil(store.mostPressing)
        store.apply(hook("UserPromptSubmit", session: "long2"), now: start.addingTimeInterval(90))
        XCTAssertEqual(store.mostRecent?.id, "long2")
    }

    func testPruneDropsHookOnlySessionsWhoseProcessHasGone() {
        var store = SessionStore()
        store.apply(hook("UserPromptSubmit"), now: start)
        store.setPID(999, for: "s1")
        store.prune(now: start.addingTimeInterval(1)) { _ in true }
        XCTAssertNotNil(store.sessions["s1"])
        store.prune(now: start.addingTimeInterval(2)) { _ in false }
        XCTAssertNil(store.sessions["s1"])
    }

    // MARK: Answers

    func testDoNotAskAgainIsOfferedOnlyWhenItAllowsSomething() throws {
        let rule: [String: Any] = ["type": "addRules", "behavior": "allow", "destination": "session",
                                   "rules": [["toolName": "Bash", "ruleContent": "npm test"]]]
        let offer = try XCTUnwrap(AlwaysAllow.offer(for: [rule]))
        XCTAssertEqual(offer.label, "Always allow")
        XCTAssertTrue(offer.detail.contains("Bash(npm test)"))
        XCTAssertTrue(offer.detail.contains("this session"))

        let edits: [String: Any] = ["type": "setMode", "mode": "acceptEdits", "destination": "session"]
        XCTAssertEqual(AlwaysAllow.offer(for: [edits])?.label, "Allow all edits")

        // Nothing that denies, removes, or stops Claude Code asking about everything.
        let refused: [[String: Any]] = [
            ["type": "setMode", "mode": "bypassPermissions", "destination": "session"],
            ["type": "addRules", "behavior": "deny", "destination": "session", "rules": [["toolName": "Bash"]]],
            ["type": "addRules", "behavior": "allow", "destination": "session", "rules": []],
            ["type": "removeRules", "behavior": "allow", "destination": "session", "rules": [["toolName": "Bash"]]],
            ["type": "something new"],
        ]
        XCTAssertNil(AlwaysAllow.offer(for: refused))
        XCTAssertNil(AlwaysAllow.offer(for: []))
        XCTAssertEqual(AlwaysAllow.usable(refused + [rule]).count, 1)

        // A prompt carries the offer; a question never does.
        var store = SessionStore()
        let prompt = try XCTUnwrap(store.apply(
            hook("PermissionRequest", extra: ["tool_name": "Bash", "tool_input": ["command": "npm test"], "permission_suggestions": [rule]], reply: true),
            requestID: UUID(), now: start))
        XCTAssertEqual(prompt.always?.label, "Always allow")
        let plain = try XCTUnwrap(store.apply(
            hook("PermissionRequest", session: "s2", extra: ["tool_name": "Bash", "tool_input": ["command": "ls"]], reply: true),
            requestID: UUID(), now: start))
        XCTAssertNil(plain.always)
    }

    func testAllowAndDenyAreTheShapeClaudeCodeExpects() throws {
        func decision(_ text: String) throws -> [String: Any] {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let output = try XCTUnwrap(object["hookSpecificOutput"] as? [String: Any])
            XCTAssertEqual(output["hookEventName"] as? String, "PermissionRequest")
            return try XCTUnwrap(output["decision"] as? [String: Any])
        }
        XCTAssertFalse(PromptReply.allow().contains("\n"))
        XCTAssertEqual(try decision(PromptReply.allow())["behavior"] as? String, "allow")

        let deny = try decision(PromptReply.deny())
        XCTAssertEqual(deny["behavior"] as? String, "deny")
        XCTAssertNotNil(deny["message"] as? String)

        // "Don't ask again" hands Claude Code's own suggestion back, unchanged.
        let suggestion: [String: Any] = ["type": "addRules", "behavior": "allow", "destination": "localSettings",
                                         "rules": [["toolName": "Bash", "ruleContent": "git push:*"]]]
        let always = try decision(PromptReply.allow(applying: [suggestion]))
        XCTAssertEqual(always["behavior"] as? String, "allow")
        let applied = try XCTUnwrap(always["updatedPermissions"] as? [[String: Any]])
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(applied[0]["destination"] as? String, "localSettings")
        XCTAssertEqual((applied[0]["rules"] as? [[String: String]])?.first?["ruleContent"], "git push:*")
        XCTAssertNil(try decision(PromptReply.allow())["updatedPermissions"])

        let input: [String: Any] = ["questions": [["question": "Which?", "options": [["label": "A"], ["label": "B"]]]]]
        let answer = try decision(PromptReply.answer(question: "Which?", label: "B", originalInput: input))
        XCTAssertEqual(answer["behavior"] as? String, "allow")
        let updated = try XCTUnwrap(answer["updatedInput"] as? [String: Any])
        XCTAssertEqual(updated["answers"] as? [String: String], ["Which?": "B"])
        XCTAssertEqual((updated["questions"] as? [Any])?.count, 1)
    }
}
