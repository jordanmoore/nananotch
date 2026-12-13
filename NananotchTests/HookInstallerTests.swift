import XCTest
@testable import Nananotch

final class JSONValueTests: XCTestCase {
    func testRoundTripKeepsKeyOrderAndNumberText() throws {
        let source = """
        {
          "zebra": 1.50,
          "alpha": [true, false, null, -3e2],
          "nested": {"b": "two", "a": "one"},
          "empty": {},
          "none": []
        }
        """
        let value = try JSONValue.parse(Data(source.utf8))
        XCTAssertEqual(value.members?.map(\.key), ["zebra", "alpha", "nested", "empty", "none"])
        XCTAssertEqual(value["zebra"], .number("1.50"))
        XCTAssertEqual(value["nested"]?.members?.map(\.key), ["b", "a"])

        let text = value.serialized()
        XCTAssertEqual(try JSONValue.parse(Data(text.utf8)), value)
        XCTAssertTrue(text.contains("\"zebra\": 1.50"))
        XCTAssertTrue(text.contains("\"empty\": {}"))
        XCTAssertTrue(text.hasSuffix("}\n"))
    }

    func testStringsSurviveEscaping() throws {
        let source = #"{"text": "quote \" slash \\ path \/ tab \t newline \n unicode é emoji 😀 raw é"}"#
        let value = try JSONValue.parse(Data(source.utf8))
        XCTAssertEqual(value["text"]?.stringValue, "quote \" slash \\ path / tab \t newline \n unicode é emoji 😀 raw é")
        let again = try JSONValue.parse(Data(value.serialized().utf8))
        XCTAssertEqual(again, value)
    }

    func testAgreesWithFoundationOnMeaning() throws {
        let source = #"{"a": {"b": [1, 2.5, "x", {"c": null}]}, "d": "e\nf", "g": true}"#
        let mine = try JSONValue.parse(Data(source.utf8)).serialized()
        let before = try JSONSerialization.jsonObject(with: Data(source.utf8)) as? NSDictionary
        let after = try JSONSerialization.jsonObject(with: Data(mine.utf8)) as? NSDictionary
        XCTAssertEqual(before, after)
    }

    func testRejectsBrokenDocuments() {
        for broken in ["", "{", #"{"a": }"#, #"{"a": 1,}"#, "[1 2]", #"{"a": 1} trailing"#, #"{"a": "unclosed}"#, "{'a': 1}", "// comment\n{}"] {
            XCTAssertThrowsError(try JSONValue.parse(Data(broken.utf8)), broken)
        }
    }

    func testSubscriptAddsReplacesAndRemoves() {
        var value = JSONValue.record(["a": .number("1"), "b": .number("2")])
        value["a"] = .string("changed")
        value["c"] = .bool(true)
        value["b"] = nil
        XCTAssertEqual(value.members?.map(\.key), ["a", "c"])
        XCTAssertEqual(value["a"], .string("changed"))
    }
}

final class HookInstallerTests: XCTestCase {
    private let installer = HookInstaller(helperPath: "/Users/sam/Library/Application Support/Nananotch/nananotch-hook")

    /// Settings with someone else's hooks and status line already in place.
    private let existing = """
    {
      "model": "opus",
      "hooks": {
        "Stop": [
          {"hooks": [{"type": "command", "command": "afplay /System/Library/Sounds/Glass.aiff"}]}
        ],
        "PreToolUse": [
          {"matcher": "Bash", "hooks": [{"type": "command", "command": "~/bin/audit.sh", "timeout": 10}]}
        ]
      },
      "statusLine": {"type": "command", "command": "~/.claude/statusline.sh", "padding": 0},
      "enabledPlugins": {"a@b": true}
    }
    """

    private func parse(_ text: String) throws -> JSONValue {
        try JSONValue.parse(Data(text.utf8))
    }

    private func commands(_ settings: JSONValue, _ event: String) -> [String] {
        (settings["hooks"]?[event]?.arrayValue ?? []).flatMap { group in
            (group["hooks"]?.arrayValue ?? []).compactMap { $0["command"]?.stringValue }
        }
    }

    func testInstallIntoEmptySettings() throws {
        var settings = JSONValue.emptyObject
        try installer.install(into: &settings, answerPrompts: false)
        for event in HookInstaller.statusEvents {
            XCTAssertEqual(commands(settings, event), [installer.command], event)
        }
        XCTAssertEqual(commands(settings, HookInstaller.promptEvent), [])
        XCTAssertEqual(settings.members?.map(\.key), ["hooks"])
        XCTAssertEqual(installer.state(of: settings), .init(reportsSessions: true, answersPrompts: false))
    }

    func testTheCommandIsQuotedForTheShell() {
        XCTAssertEqual(installer.command, "'/Users/sam/Library/Application Support/Nananotch/nananotch-hook'")
        let awkward = HookInstaller(helperPath: "/Users/o'brien/Nananotch/nananotch-hook")
        XCTAssertEqual(awkward.command, #"'/Users/o'\''brien/Nananotch/nananotch-hook'"#)
    }

    func testInstallLeavesEverythingElseInPlace() throws {
        let original = try parse(existing)
        var settings = original
        try installer.install(into: &settings, answerPrompts: true)

        XCTAssertEqual(settings.members?.map(\.key), ["model", "hooks", "statusLine", "enabledPlugins"])
        XCTAssertEqual(commands(settings, "Stop"), ["afplay /System/Library/Sounds/Glass.aiff", installer.command])
        XCTAssertEqual(commands(settings, "PreToolUse"), ["~/bin/audit.sh", installer.command])
        XCTAssertEqual(commands(settings, "PermissionRequest"), [installer.command])
        // Only hooks are added. The status line, and everything else, is as it was.
        XCTAssertEqual(settings["statusLine"], original["statusLine"])
        XCTAssertEqual(settings["model"], original["model"])
        XCTAssertEqual(settings["enabledPlugins"], original["enabledPlugins"])
        XCTAssertEqual(installer.state(of: settings), .init(reportsSessions: true, answersPrompts: true))
    }

    func testInstallingTwiceChangesNothing() throws {
        var once = try parse(existing)
        try installer.install(into: &once, answerPrompts: true)
        var twice = once
        try installer.install(into: &twice, answerPrompts: true)
        XCTAssertEqual(once, twice)
    }

    func testTurningPromptsOffRemovesOnlyThatHook() throws {
        var settings = try parse(existing)
        try installer.install(into: &settings, answerPrompts: true)
        try installer.install(into: &settings, answerPrompts: false)
        XCTAssertNil(settings["hooks"]?["PermissionRequest"])
        XCTAssertEqual(installer.state(of: settings), .init(reportsSessions: true, answersPrompts: false))
    }

    func testUninstallRestoresTheOriginal() throws {
        let original = try parse(existing)
        var settings = original
        try installer.install(into: &settings, answerPrompts: true)
        try installer.uninstall(from: &settings)
        XCTAssertEqual(settings, original)
    }

    func testUninstallFromSettingsThatWereEmptyLeavesThemEmpty() throws {
        var settings = JSONValue.emptyObject
        try installer.install(into: &settings, answerPrompts: true)
        try installer.uninstall(from: &settings)
        XCTAssertEqual(settings, .emptyObject)
    }

    func testAnotherHookSharingOurGroupIsKept() throws {
        var settings = try parse("""
        {"hooks": {"Stop": [{"hooks": [
          {"type": "command", "command": "'/Users/sam/Library/Application Support/Nananotch/nananotch-hook'"},
          {"type": "command", "command": "say done"}
        ]}]}}
        """)
        try installer.uninstall(from: &settings)
        XCTAssertEqual(commands(settings, "Stop"), ["say done"])
    }

    func testHooksLeftUnderAnEarlierNameAreClearedButNotCounted() throws {
        let renamed = HookInstaller(
            helperPath: "/Users/sam/Library/Application Support/Nananotch/nananotch-hook",
            formerHelperPaths: ["/Users/sam/Library/Application Support/Notch Hole/notch-hole-hook"]
        )
        var settings = try parse("""
        {"hooks": {
          "Stop": [
            {"hooks": [{"type": "command", "command": "'/Users/sam/Library/Application Support/Notch Hole/notch-hole-hook'", "timeout": 5}]},
            {"hooks": [{"type": "command", "command": "say done"}]}
          ],
          "PermissionRequest": [
            {"hooks": [{"type": "command", "command": "'/Users/sam/Library/Application Support/Notch Hole/notch-hole-hook'", "timeout": 300}]}
          ]
        }}
        """)
        // The old hooks run a helper nobody answers: that isn't connected.
        XCTAssertEqual(renamed.state(of: settings), .init())

        try renamed.install(into: &settings, answerPrompts: true)
        XCTAssertEqual(commands(settings, "Stop"), ["say done", renamed.command])
        XCTAssertEqual(commands(settings, "PermissionRequest"), [renamed.command])
        XCTAssertEqual(renamed.state(of: settings), .init(reportsSessions: true, answersPrompts: true))

        try renamed.uninstall(from: &settings)
        XCTAssertEqual(commands(settings, "Stop"), ["say done"])
        XCTAssertNil(settings["hooks"]?["PermissionRequest"])

        // An installer that knows no earlier name leaves those hooks alone.
        var untouched = try parse(#"{"hooks": {"Stop": [{"hooks": [{"type": "command", "command": "'/x/Notch Hole/notch-hole-hook'"}]}]}}"#)
        try installer.uninstall(from: &untouched)
        XCTAssertEqual(commands(untouched, "Stop"), ["'/x/Notch Hole/notch-hole-hook'"])
    }

    func testRefusesSettingsItDoesNotUnderstand() throws {
        var notObject = try parse("[1, 2]")
        XCTAssertThrowsError(try installer.install(into: &notObject, answerPrompts: false))

        var oddHooks = try parse(#"{"hooks": "nope"}"#)
        XCTAssertThrowsError(try installer.install(into: &oddHooks, answerPrompts: false))

        var oddEvent = try parse(#"{"hooks": {"Stop": {"not": "a list"}}}"#)
        XCTAssertThrowsError(try installer.install(into: &oddEvent, answerPrompts: false))
        // And leaves them as they were.
        XCTAssertEqual(oddEvent, try parse(#"{"hooks": {"Stop": {"not": "a list"}}}"#))
    }
}

final class ClaudeLinkTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nananotch-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeLink(settings: String?) throws -> ClaudeLink {
        let settingsURL = folder.appendingPathComponent("claude/settings.json")
        try FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let settings { try Data(settings.utf8).write(to: settingsURL) }
        // Any executable will do as the helper for these tests.
        return ClaudeLink(settingsURL: settingsURL, supportDirectory: folder.appendingPathComponent("support"),
                          bundledHelper: URL(fileURLWithPath: "/bin/echo"))
    }

    func testConnectWritesHooksKeepsABackupAndDisconnectPutsItBack() throws {
        let original = """
        {
          "statusLine": {"type": "command", "command": "~/mine.sh"},
          "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]},
          "theme": "dark"
        }
        """
        let link = try makeLink(settings: original)
        XCTAssertEqual(link.state(), HookInstaller.State())

        try link.connect(answerPrompts: true)
        XCTAssertEqual(link.state(), .init(reportsSessions: true, answersPrompts: true))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: link.helperURL.path))
        XCTAssertEqual(try String(contentsOf: link.backupURL, encoding: .utf8), original)
        // The status line is somebody else's and stays exactly as it was.
        let written = try JSONValue.parse(Data(contentsOf: link.settingsURL))
        XCTAssertEqual(written["statusLine"]?["command"]?.stringValue, "~/mine.sh")

        try link.disconnect()
        XCTAssertEqual(link.state(), HookInstaller.State())
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: link.settingsURL)) as? NSDictionary
        let before = try JSONSerialization.jsonObject(with: Data(original.utf8)) as? NSDictionary
        XCTAssertEqual(restored, before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.helperURL.path))
    }

    func testConnectCreatesSettingsWhenThereAreNone() throws {
        let link = try makeLink(settings: nil)
        try link.connect(answerPrompts: false)
        XCTAssertEqual(link.state(), .init(reportsSessions: true, answersPrompts: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.backupURL.path))
    }

    func testBrokenSettingsAreLeftUntouched() throws {
        let broken = "{ \"hooks\": { // my notes\n } }"
        let link = try makeLink(settings: broken)
        XCTAssertThrowsError(try link.connect(answerPrompts: false))
        XCTAssertEqual(try String(contentsOf: link.settingsURL, encoding: .utf8), broken)
    }

    func testASymlinkedSettingsFileStaysASymlink() throws {
        let link = try makeLink(settings: nil)
        let real = folder.appendingPathComponent("dotfiles/settings.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link.settingsURL, withDestinationURL: real)

        try link.connect(answerPrompts: false)
        let attributes = try FileManager.default.attributesOfItem(atPath: link.settingsURL.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeSymbolicLink)
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains("nananotch-hook"))
    }
}
