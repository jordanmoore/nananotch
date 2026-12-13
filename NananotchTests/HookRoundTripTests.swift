import XCTest
@testable import Nananotch

/// Runs the real helper program against a real server, in a folder of its own.
final class HookRoundTripTests: XCTestCase {
    private var folder: URL!
    private var server: HookServer!

    override func setUpWithError() throws {
        // Socket paths are capped at about a hundred characters, so the folder
        // has to be shorter than the usual temporary directory.
        folder = URL(fileURLWithPath: "/tmp/nananotch-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        server = HookServer()
    }

    override func tearDownWithError() throws {
        server.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    private var helper: URL {
        get throws { try XCTUnwrap(Bundle.main.url(forAuxiliaryExecutable: "nananotch-hook"), "The helper isn't in the app bundle") }
    }

    /// Runs the helper with `input` on stdin; returns what it printed.
    private func runHelper(_ arguments: [String] = [], input: String) throws -> (output: String, status: Int32) {
        let process = Process()
        process.executableURL = try helper
        process.arguments = arguments
        process.environment = [Wire.supportDirectoryVariable: folder.path, "PATH": "/usr/bin:/bin"]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    func testAnEventReachesTheApp() throws {
        let arrived = expectation(description: "event arrives")
        server.onEvent = { envelope, connection in
            XCTAssertNil(connection)
            let event = HookEvent(envelope: envelope)
            XCTAssertEqual(event?.name, "PreToolUse")
            XCTAssertEqual(event?.sessionID, "abc")
            XCTAssertEqual(event?.toolName, "Bash")
            XCTAssertNotNil(event?.parentPID)
            arrived.fulfill()
        }
        XCTAssertTrue(server.start(at: folder.appendingPathComponent("hook.sock")))

        let result = try runHelper(input: #"{"hook_event_name":"PreToolUse","session_id":"abc","cwd":"/work","tool_name":"Bash","tool_input":{"command":"ls"}}"#)
        XCTAssertEqual(result.output, "")
        XCTAssertEqual(result.status, 0)
        wait(for: [arrived], timeout: 5)
    }

    func testAPermissionRequestWaitsForAndPrintsTheAnswer() throws {
        server.onEvent = { [server] envelope, connection in
            guard let connection else { return XCTFail("expected a waiting connection") }
            XCTAssertEqual(HookEvent(envelope: envelope)?.wantsReply, true)
            // Answer a moment later, as a person clicking would.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                server?.reply(to: connection, with: PromptReply.allow())
            }
        }
        XCTAssertTrue(server.start(at: folder.appendingPathComponent("hook.sock")))

        var result: (output: String, status: Int32)?
        let finished = expectation(description: "helper exits")
        DispatchQueue.global().async {
            result = try? self.runHelper(input: #"{"hook_event_name":"PermissionRequest","session_id":"abc","tool_name":"Bash","tool_input":{"command":"git push"}}"#)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)

        let output = try XCTUnwrap(result).output
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        let decision = (object["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any]
        XCTAssertEqual(decision?["behavior"] as? String, "allow")
    }

    func testDecliningAPromptLeavesTheHelperSilent() throws {
        server.onEvent = { [server] _, connection in
            if let connection { server?.reply(to: connection, with: nil) }
        }
        XCTAssertTrue(server.start(at: folder.appendingPathComponent("hook.sock")))

        var result: (output: String, status: Int32)?
        let finished = expectation(description: "helper exits")
        DispatchQueue.global().async {
            result = try? self.runHelper(input: #"{"hook_event_name":"PermissionRequest","session_id":"abc","tool_name":"Bash","tool_input":{}}"#)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(result?.output, "")
        XCTAssertEqual(result?.status, 0)
    }

    func testAHelperThatGoesAwayIsReported() throws {
        let abandoned = expectation(description: "abandon reported")
        var waiting: UUID?
        server.onEvent = { _, connection in waiting = connection }
        server.onAbandon = { id in
            XCTAssertEqual(id, waiting)
            abandoned.fulfill()
        }
        XCTAssertTrue(server.start(at: folder.appendingPathComponent("hook.sock")))

        let process = Process()
        process.executableURL = try helper
        process.environment = [Wire.supportDirectoryVariable: folder.path]
        let stdin = Pipe()
        process.standardInput = stdin
        process.standardOutput = Pipe()
        try process.run()
        stdin.fileHandleForWriting.write(Data(#"{"hook_event_name":"PermissionRequest","session_id":"abc","tool_name":"Bash","tool_input":{}}"#.utf8))
        try stdin.fileHandleForWriting.close()
        // Claude Code ends the hook once the prompt is answered in its own window.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { process.terminate() }
        wait(for: [abandoned], timeout: 10)
    }

    func testWithNoAppRunningTheHelperIsSilentAndQuick() throws {
        let started = Date()
        let result = try runHelper(input: #"{"hook_event_name":"PermissionRequest","session_id":"abc","tool_name":"Bash","tool_input":{}}"#)
        XCTAssertEqual(result.output, "")
        XCTAssertEqual(result.status, 0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }
}
