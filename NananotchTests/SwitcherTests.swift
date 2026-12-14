import Carbon.HIToolbox
import XCTest
@testable import Nananotch

final class SessionSwitcherTests: XCTestCase {
    func testStartsOnTheFirstSessionAndStepsWithWrapping() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        XCTAssertEqual(switcher.selectedID, "a")
        switcher.step(reverse: false)
        XCTAssertEqual(switcher.selectedID, "b")
        switcher.step(reverse: false)
        switcher.step(reverse: false)
        XCTAssertEqual(switcher.selectedID, "a")
        switcher.step(reverse: true)
        XCTAssertEqual(switcher.selectedID, "c")
    }

    func testSteppingBackwardsStartsOnTheLast() {
        XCTAssertEqual(SessionSwitcher(order: ["a", "b", "c"], reverse: true).selectedID, "c")
    }

    func testWithNoSessionsThereIsNothingToSelect() {
        var switcher = SessionSwitcher(order: [])
        XCTAssertNil(switcher.selectedID)
        switcher.step(reverse: false)
        XCTAssertNil(switcher.selectedID)
    }

    func testTheOrderHoldsWhileSessionsChangeState() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        switcher.step(reverse: false)
        // The live list reshuffles; the switcher's doesn't.
        switcher.reconcile(open: ["c", "a", "b"], recent: [])
        XCTAssertEqual(switcher.order, ["a", "b", "c"])
        XCTAssertEqual(switcher.selectedID, "b")
    }

    func testClosedSessionsLeaveAndNewOnesJoinTheEnd() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        switcher.reconcile(open: ["d", "c", "a"], recent: ["local_r1"])
        XCTAssertEqual(switcher.order, ["a", "c", "d"])
        XCTAssertEqual(switcher.selectedID, "a")
    }

    func testAnArrowKeyTakesOverFromTheRowUnderThePointer() {
        let rows = ["a", "b", "c"]
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .active, from: "b", reverse: false).selectedID, "c")
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .active, from: "b", reverse: true).selectedID, "a")
        // From the last row, down wraps to the top.
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .active, from: "c", reverse: false).selectedID, "a")
        // With the pointer on no row, or on one that has gone: the top, or the bottom going up.
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .active, from: nil, reverse: false).selectedID, "a")
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .active, from: nil, reverse: true).selectedID, "c")
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .active, from: "gone", reverse: false).selectedID, "a")
        XCTAssertEqual(SessionSwitcher(order: rows, scope: .recent, from: "a", reverse: false).scope, .recent)
    }

    func testThePickCountsAsMovedOnlyOnceItHasBeen() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        XCTAssertFalse(switcher.hasNavigated)
        // Sessions opening and closing behind it don't count.
        switcher.reconcile(open: ["b", "c"], recent: [])
        XCTAssertFalse(switcher.hasNavigated)
        switcher.step(reverse: false)
        XCTAssertTrue(switcher.hasNavigated)

        var picked = SessionSwitcher(order: ["a", "b", "c"])
        picked.select("c")
        XCTAssertTrue(picked.hasNavigated)
        // A fresh search starts over.
        picked.setQuery("x", results: ["a"])
        XCTAssertFalse(picked.hasNavigated)

        // An arrow key that took over from the pointer has moved it, wherever it started.
        XCTAssertTrue(SessionSwitcher(order: ["a", "b"], scope: .active, from: nil, reverse: false).hasNavigated)
    }

    func testTabSwitchesBetweenTheTwoLists() {
        var switcher = SessionSwitcher(order: ["a", "b"])
        XCTAssertEqual(switcher.scope, .active)
        switcher.step(reverse: false)
        switcher.show(.recent, order: ["local_r1", "local_r2"])
        XCTAssertEqual(switcher.scope, .recent)
        XCTAssertEqual(switcher.order, ["local_r1", "local_r2"])
        // Each list starts on its first row.
        XCTAssertEqual(switcher.selectedID, "local_r1")
        XCTAssertFalse(switcher.isSearching)
        switcher.show(ListScope.recent.other, order: ["a", "b"])
        XCTAssertEqual(switcher.scope, .active)
        XCTAssertEqual(switcher.selectedID, "a")
    }

    func testTheRecentListLosesWhatGetsOpenedAndTakesNothingOn() {
        var switcher = SessionSwitcher(order: ["local_r1", "local_r2", "local_r3"], scope: .recent)
        switcher.step(reverse: false)
        // The second one is opened, and another session closes.
        switcher.reconcile(open: ["x"], recent: ["local_r9", "local_r1", "local_r3"])
        XCTAssertEqual(switcher.order, ["local_r1", "local_r3"])
        XCTAssertEqual(switcher.selectedID, "local_r3")
    }

    func testARowCanBePickedOutright() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        switcher.select("c")
        XCTAssertEqual(switcher.selectedID, "c")
        switcher.select("not there")
        XCTAssertEqual(switcher.selectedID, "c")
    }

    func testWhenTheSelectedSessionClosesItsNeighbourTakesOver() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        switcher.step(reverse: false)
        switcher.reconcile(open: ["a", "c"], recent: [])
        XCTAssertEqual(switcher.selectedID, "c")

        switcher.reconcile(open: ["a"], recent: [])
        XCTAssertEqual(switcher.selectedID, "a")

        switcher.reconcile(open: [], recent: [])
        XCTAssertNil(switcher.selectedID)
    }

    func testTheRowsMoveOnlyAsFarAsThePickNeeds() {
        var switcher = SessionSwitcher(order: (1...10).map(String.init), rowLimit: 6)
        XCTAssertEqual(switcher.visibleRange, 0..<6)
        for _ in 0..<5 { switcher.step(reverse: false) } // on "6", the last row on show
        XCTAssertEqual(switcher.visibleRange, 0..<6)
        switcher.step(reverse: false) // on "7": one row further
        XCTAssertEqual(switcher.visibleRange, 1..<7)
        for _ in 0..<3 { switcher.step(reverse: false) } // on "10", the last
        XCTAssertEqual(switcher.visibleRange, 4..<10)

        // Picking a row that's already on show, as the pointer does, moves nothing.
        switcher.select("6")
        XCTAssertEqual(switcher.visibleRange, 4..<10)
        switcher.select("5")
        XCTAssertEqual(switcher.visibleRange, 4..<10)
        // Stepping up past the top row brings the one above into view.
        switcher.step(reverse: true)
        XCTAssertEqual(switcher.selectedID, "4")
        XCTAssertEqual(switcher.visibleRange, 3..<9)

        // Wrapping round from the last row goes back to the top.
        switcher.select("10")
        switcher.step(reverse: false)
        XCTAssertEqual(switcher.selectedID, "1")
        XCTAssertEqual(switcher.visibleRange, 0..<6)

        XCTAssertEqual(SessionSwitcher(order: ["a", "b"], rowLimit: 6).visibleRange, 0..<2)
        // Starting from the bottom shows the bottom.
        XCTAssertEqual(SessionSwitcher(order: (1...10).map(String.init), reverse: true, rowLimit: 6).visibleRange, 4..<10)
    }
}

final class SessionSearchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func open(_ id: String, _ title: String, folder: String, host: String? = nil) -> Session {
        var session = Session(id: id, phaseSince: now)
        session.title = title
        session.directory = "/work/" + folder
        session.hostSessionID = host
        return session
    }

    private func recent(_ id: String, _ title: String, folder: String, daysAgo: Double) -> RecentSession {
        RecentSession(id: id, title: title, directory: "/work/" + folder, lastActivity: now.addingTimeInterval(-daysAgo * 86400))
    }

    private var openSessions: [Session] {
        [open("s1", "Tide table importer", folder: "harbour", host: "local_tide"), open("s2", "Fix flaky ferry tests", folder: "ferry-api")]
    }

    private var recents: [RecentSession] {
        [
            recent("local_tide", "Tide table importer", folder: "harbour", daysAgo: 0),
            recent("local_cafe", "Café menu redesign", folder: "site", daysAgo: 1),
            recent("local_tide2", "Tide chart colours", folder: "harbour", daysAgo: 3),
            recent("local_inv", "Invoice export", folder: "ledger", daysAgo: 9),
        ]
    }

    private func ids(_ query: String) -> [String] {
        SessionSearch.results(query: query, open: openSessions, recent: recents).map(\.id)
    }

    func testWithNothingTypedOpenSessionsComeFirstThenRecentOnes() {
        // The session that's open isn't listed a second time as a recent one.
        XCTAssertEqual(ids(""), ["s1", "s2", "local_cafe", "local_tide2", "local_inv"])
        XCTAssertEqual(ids("   "), ids(""))
    }

    func testMatchesTitlesAndFoldersWhateverTheCase() {
        XCTAssertEqual(ids("tide"), ["s1", "local_tide2"])
        XCTAssertEqual(ids("HARBOUR"), ["s1", "local_tide2"])
        XCTAssertEqual(ids("ferry"), ["s2"])
        XCTAssertEqual(ids("nothing like this"), [])
    }

    func testEveryWordHasToMatchInAnyOrder() {
        XCTAssertEqual(ids("colours tide"), ["local_tide2"])
        XCTAssertEqual(ids("tide ledger"), [])
        XCTAssertEqual(ids("harbour chart"), ["local_tide2"])
    }

    func testAccentsDoNotGetInTheWay() {
        XCTAssertEqual(ids("cafe"), ["local_cafe"])
        XCTAssertEqual(ids("café"), ["local_cafe"])
    }

    func testOnlyAFewRecentSessionsAreSuggestedBeforeTyping() {
        let many = (0..<30).map { recent("local_\($0)", "Session \($0)", folder: "x", daysAgo: Double($0)) }
        let suggested = SessionSearch.results(query: "", open: [], recent: many)
        XCTAssertEqual(suggested.count, SessionSearch.suggestedRecents)
        XCTAssertEqual(SessionSearch.results(query: "session", open: [], recent: many).count, 30)
    }

    func testTheTwoListsBeforeAnythingIsTyped() {
        let active = SessionSearch.rows(in: .active, open: openSessions, recent: recents)
        XCTAssertEqual(active.map(\.id), ["s1", "s2"])
        // The session that's open isn't listed among the recent ones.
        let recent = SessionSearch.rows(in: .recent, open: openSessions, recent: recents)
        XCTAssertEqual(recent.map(\.id), ["local_cafe", "local_tide2", "local_inv"])
        XCTAssertEqual(SessionSearch.rows(in: .active, open: [], recent: recents).count, 0)
    }

    func testTheRowsOnShowDependOnWhatOpenedTheList() {
        let open = (1...11).map { self.open("s\($0)", "Open \($0)", folder: "x") }
        let all = SessionSearch.rows(in: .active, open: open, recent: [])
        XCTAssertEqual(all.count, 11)

        // By pointer: the first five.
        let byPointer = SessionSearch.visibleRows(of: all, switcher: nil)
        XCTAssertEqual(byPointer.map(\.id), ["s1", "s2", "s3", "s4", "s5"])

        // By keyboard: eight rows that move to keep the pick in view.
        var switcher = SessionSwitcher(order: all.map(\.id))
        XCTAssertEqual(SessionSearch.visibleRows(of: all, switcher: switcher).map(\.id).first, "s1")
        XCTAssertEqual(SessionSearch.visibleRows(of: all, switcher: switcher).count, SessionSearch.keyboardRows)
        switcher.select("s11")
        let scrolled = SessionSearch.visibleRows(of: all, switcher: switcher)
        XCTAssertEqual(scrolled.map(\.id).last, "s11")
        XCTAssertEqual(scrolled.count, SessionSearch.keyboardRows)
    }

    func testRowsKeepTheirPlacesWhileThePanelIsOpen() {
        let rows = SessionSearch.rows(in: .active, open: openSessions + [open("s3", "New one", folder: "x")], recent: [])
        XCTAssertEqual(rows.map(\.id), ["s1", "s2", "s3"])
        // The order they were in when the panel opened wins; a session that
        // has since closed is simply gone, and a new one goes after the rest.
        XCTAssertEqual(SessionSearch.holding(["s2", "gone", "s1"], rows).map(\.id), ["s2", "s1", "s3"])
        XCTAssertEqual(SessionSearch.holding([], rows).map(\.id), ["s1", "s2", "s3"])
    }

    func testTypingTurnsTheSwitcherIntoASearchAndPicksTheBestMatch() {
        var switcher = SessionSwitcher(order: ["s1", "s2"])
        XCTAssertFalse(switcher.isSearching)
        switcher.step(reverse: false)
        switcher.setQuery("tide", results: ["s1", "local_tide2"])
        XCTAssertTrue(switcher.isSearching)
        XCTAssertEqual(switcher.selectedID, "s1")
        switcher.step(reverse: false)
        XCTAssertEqual(switcher.selectedID, "local_tide2")
        switcher.setQuery("zzz", results: [])
        XCTAssertNil(switcher.selectedID)
    }

    func testSearchResultsDoNotGrowOnTheirOwn() {
        var switcher = SessionSwitcher.searching(results: ["s1", "s2"])
        XCTAssertEqual(switcher.query, "")
        XCTAssertFalse(switcher.hasQuery)
        switcher.setQuery("tide", results: ["s1", "local_cafe"])
        XCTAssertTrue(switcher.hasQuery)
        // A new session opens and one of the results is archived.
        switcher.reconcile(open: ["s1", "s9"], recent: [])
        XCTAssertEqual(switcher.order, ["s1"])
    }

    func testClickingTheSearchFieldKeepsTheRowsAsTheyAre() {
        var switcher = SessionSwitcher(order: ["a", "b", "c"])
        switcher.step(reverse: false)
        switcher.beginSearch()
        XCTAssertTrue(switcher.isSearching)
        XCTAssertFalse(switcher.hasQuery)
        XCTAssertEqual(switcher.order, ["a", "b", "c"])
        XCTAssertEqual(switcher.selectedID, "b")
    }
}

final class DesktopSessionIndexTests: XCTestCase {
    private func record(id: String, title: String?, archived: Bool = false, lastActivity: Int = 1_797_100_000_000) -> Data {
        var object: [String: Any] = ["sessionId": id, "cwd": "/work/harbour", "isArchived": archived,
                                     "lastActivityAt": lastActivity, "enabledMcpTools": ["a": true]]
        if let title { object["title"] = title }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testReadsWhatSearchNeedsFromARecord() throws {
        let session = try XCTUnwrap(DesktopSessionIndex.session(from: record(id: "local_abc-123", title: " Tide table importer ")))
        XCTAssertEqual(session.id, "local_abc-123")
        XCTAssertEqual(session.title, "Tide table importer")
        XCTAssertEqual(session.folder, "harbour")
        XCTAssertEqual(session.lastActivity, Date(timeIntervalSince1970: 1_797_100_000))
    }

    func testSkipsArchivedUntitledAndOddRecords() {
        XCTAssertNil(DesktopSessionIndex.session(from: record(id: "local_abc", title: "Old", archived: true)))
        XCTAssertNil(DesktopSessionIndex.session(from: record(id: "local_abc", title: nil)))
        XCTAssertNil(DesktopSessionIndex.session(from: record(id: "local_abc", title: "   ")))
        XCTAssertNil(DesktopSessionIndex.session(from: record(id: "session_01ABC", title: "Cloud")))
        XCTAssertNil(DesktopSessionIndex.session(from: Data("not json".utf8)))
    }

    func testASessionTheClaudeAppHasNoRecordForIsASpare() throws {
        let files = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nananotch-spare-\(UUID().uuidString)")
        let records = root.appendingPathComponent("records/account/organisation")
        let registry = root.appendingPathComponent("registry")
        try files.createDirectory(at: records, withIntermediateDirectories: true)
        try files.createDirectory(at: registry, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try record(id: "local_begun", title: "Importer").write(to: records.appendingPathComponent("local_begun.json"))

        let folders = try XCTUnwrap(DesktopSessionIndex.recordFolders(in: root.appendingPathComponent("records")))
        XCTAssertTrue(DesktopSessionIndex.hasRecord(for: "local_begun", in: folders))
        XCTAssertFalse(DesktopSessionIndex.hasRecord(for: "local_waiting", in: folders))
        // Only the app's own ids are ever looked for.
        XCTAssertFalse(DesktopSessionIndex.hasRecord(for: "../organisation/local_begun", in: folders))
        // With nowhere to look, nothing can be said about any session.
        XCTAssertNil(DesktopSessionIndex.recordFolders(in: root.appendingPathComponent("missing")))
        XCTAssertNil(DesktopSessionIndex.recordFolders(in: registry))

        // This test's own process stands in for the sessions: the registry lists only ones still running.
        func list(_ id: String, host: String?) throws {
            var object: [String: Any] = ["pid": Int(getpid()), "sessionId": id, "kind": "interactive", "status": "busy"]
            if let host { object["hostSessionId"] = host }
            try JSONSerialization.data(withJSONObject: object).write(to: registry.appendingPathComponent(id + ".json"))
        }
        try list("begun", host: "local_begun")
        try list("waiting", host: "local_waiting")
        try list("terminal", host: nil)

        let entries = try XCTUnwrap(RegistryWatcher.read(registry, recordFolders: folders))
        XCTAssertEqual(entries.map(\.sessionID), ["begun", "terminal", "waiting"])
        XCTAssertEqual(entries.map(\.isSpare), [false, false, true])
        // When the app's records can't be looked in, no session is taken for a spare.
        XCTAssertEqual(try XCTUnwrap(RegistryWatcher.read(registry, recordFolders: nil)).map(\.isSpare), [false, false, false])

        var store = SessionStore()
        store.apply(registry: entries, now: Date())
        XCTAssertEqual(store.sessions.keys.sorted(), ["begun", "terminal"])

        // Someone begins a chat in the spare one: the app writes its record, and it shows.
        try record(id: "local_waiting", title: "Tide tables").write(to: records.appendingPathComponent("local_waiting.json"))
        store.apply(registry: try XCTUnwrap(RegistryWatcher.read(registry, recordFolders: folders)), now: Date())
        XCTAssertEqual(store.sessions.keys.sorted(), ["begun", "terminal", "waiting"])
    }

    func testScansTheFolderAndNoticesChanges() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nananotch-index-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("account/organisation")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try record(id: "local_old", title: "Older", lastActivity: 1_797_000_000_000).write(to: folder.appendingPathComponent("local_old.json"))
        try record(id: "local_new", title: "Newer", lastActivity: 1_797_100_000_000).write(to: folder.appendingPathComponent("local_new.json"))
        try record(id: "local_gone", title: "Archived", archived: true).write(to: folder.appendingPathComponent("local_gone.json"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("something-else.json"))

        let index = DesktopSessionIndex(root: root)
        var published: [[RecentSession]] = []
        let first = expectation(description: "first scan")
        index.onChange = { sessions in
            published.append(sessions)
            if published.count == 1 { first.fulfill() }
        }
        index.refresh()
        wait(for: [first], timeout: 5)
        XCTAssertEqual(published[0].map(\.title), ["Newer", "Older"])

        let second = expectation(description: "second scan")
        index.onChange = { sessions in
            published.append(sessions)
            second.fulfill()
        }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("local_old.json"))
        index.refresh()
        wait(for: [second], timeout: 5)
        XCTAssertEqual(published.last?.map(\.title), ["Newer"])
    }
}

final class SessionLinkTests: XCTestCase {
    func testBuildsTheDesktopLink() {
        let url = SessionLink.desktopURL(hostSessionID: "local_2dc28834-3046-4111-a115-30be8f030870")
        XCTAssertEqual(url?.absoluteString, "claude://code/continue?session=local_2dc28834-3046-4111-a115-30be8f030870")
    }

    func testRefusesAnythingThatIsNotASessionID() {
        for bad in ["", "last", "session_01ABC", "local_", "local_abc&window=new", "local_a b", "local_../../x", "LOCAL_abc"] {
            XCTAssertNil(SessionLink.desktopURL(hostSessionID: bad), bad)
        }
    }

    func testTheRegistryCarriesTheDesktopID() throws {
        let json = #"{"pid":1,"sessionId":"abc","cwd":"/work","kind":"interactive","entrypoint":"claude-desktop","hostSessionId":"local_76766f06","name":"Importer","status":"idle","statusUpdatedAt":1797099794666}"#
        let entry = try XCTUnwrap(RegistryWatcher.entry(from: Data(json.utf8)))
        XCTAssertEqual(entry.hostSessionID, "local_76766f06")
        XCTAssertEqual(entry.name, "Importer")
        XCTAssertEqual(entry.statusUpdatedAt, Date(timeIntervalSince1970: 1_797_099_794.666))

        var store = SessionStore()
        store.apply(registry: [entry], now: Date())
        XCTAssertEqual(store.sessions["abc"]?.hostSessionID, "local_76766f06")

        // A terminal session has no desktop id, and headless runs aren't listed.
        let terminal = #"{"pid":1,"sessionId":"t","kind":"interactive","entrypoint":"cli","status":"busy"}"#
        XCTAssertNil(try XCTUnwrap(RegistryWatcher.entry(from: Data(terminal.utf8))).hostSessionID)
        let headless = #"{"pid":1,"sessionId":"h","kind":"print","status":"busy"}"#
        XCTAssertNil(RegistryWatcher.entry(from: Data(headless.utf8)))
    }
}

final class TerminalTabTests: XCTestCase {
    func testTheScriptNamesTheDeviceAndNothingElse() throws {
        let script = try XCTUnwrap(TerminalTab.script(selecting: "/dev/ttys001"))
        XCTAssertTrue(script.contains("if tty of aTab is \"/dev/ttys001\" then"))
        XCTAssertTrue(script.contains("set selected of aTab to true"))
    }

    func testAnythingThatIsNotATerminalDeviceIsRefused() {
        for bad in ["", "ttys001", "/dev/disk0", "/dev/ttys001\" then\ndo shell script \"x", "/dev/ttys001 ", "/dev/tty../x", "/dev/TTYS001"] {
            XCTAssertNil(TerminalTab.script(selecting: bad), bad)
        }
    }

    func testAProcessIsTracedBackToTheOneThatStartedIt() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["5"]
        try child.run()
        defer { child.terminate() }
        XCTAssertEqual(ProcessTree.parent(of: child.processIdentifier), getpid())
        // The first process has no parent, and nor does one that doesn't exist.
        XCTAssertNil(ProcessTree.parent(of: 1))
        XCTAssertNil(ProcessTree.parent(of: -5))
    }

    func testOnlyARexBlockNameIsPassedToRex() {
        XCTAssertTrue(TerminalTab.isRexBlock("block:01a26f5c-88d3-75ad-880d-241db273b657"))
        for bad in ["", "block:", "window:01a26f5c-88d3-75ad", "block:01a26f5c --help", "block:../x", "-s", "block:01A26F5C-88D3"] {
            XCTAssertFalse(TerminalTab.isRexBlock(bad), bad)
        }
    }

    func testOnlyRexNamesOfTheRightKindArePassedToRex() {
        XCTAssertTrue(TerminalTab.isRexName("session:0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b", "session"))
        XCTAssertTrue(TerminalTab.isRexName("window:0190a1b2-c3d4-7e5f-8a9b-1c1d2e3f4a5b", "window"))
        XCTAssertFalse(TerminalTab.isRexName("window:0190a1b2-c3d4-7e5f-8a9b-1c1d2e3f4a5b", "session"))
        XCTAssertFalse(TerminalTab.isRexName("session:0190a1b2 window_id=x", "session"))
        XCTAssertFalse(TerminalTab.isRexName("--help", "client"))
    }

    func testRexSaysWhichSessionAndTabABlockIsIn() throws {
        let answer = Data(#"{"account": "sam", "pid": 2100, "session_id": "session:0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b", "window_id": "window:0190a1b2-c3d4-7e5f-8a9b-1c1d2e3f4a5b", "block_id": "block:0190a1b2-c3d4-7e5f-8a9b-6c1d2e3f4a5b"}"#.utf8)
        let place = try XCTUnwrap(TerminalTab.rexPlace(in: answer))
        XCTAssertEqual(place.session, "session:0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b")
        XCTAssertEqual(place.window, "window:0190a1b2-c3d4-7e5f-8a9b-1c1d2e3f4a5b")

        // A block Rex no longer has: it answers without a session or a tab.
        XCTAssertNil(TerminalTab.rexPlace(in: Data(#"{"account": "sam", "pid": 2100}"#.utf8)))
        // Names that aren't Rex's are never passed on.
        XCTAssertNil(TerminalTab.rexPlace(in: Data(#"{"session_id": "session:0190a1b2 --all", "window_id": "window:0190a1b2-c3d4-7e5f-8a9b-1c1d2e3f4a5b"}"#.utf8)))
        XCTAssertNil(TerminalTab.rexPlace(in: Data("not json".utf8)))
    }

    func testTheRexAppInFrontIsPickedOutOfRexsClients() {
        let list = Data(#"""
        {"clients": [
          {"client_id": "client:0190a1b2-c3d4-7e5f-8a9b-2c1d2e3f4a5b", "info": {"kind": "cli", "name": "rex"}, "principal": {"pid": 4321}},
          {"client_id": "client:0190a1b2-c3d4-7e5f-8a9b-3c1d2e3f4a5b", "principal": {"pid": 4321}},
          {"client_id": "client:0190a1b2-c3d4-7e5f-8a9b-4c1d2e3f4a5b", "info": {"kind": "app", "name": "Rex"}, "principal": {"pid": 4321}},
          {"client_id": "client:0190a1b2-c3d4-7e5f-8a9b-5c1d2e3f4a5b", "info": {"kind": "app", "name": "Rex"}, "principal": {"pid": 512}}
        ]}
        """#.utf8)
        XCTAssertEqual(TerminalTab.rexClient(in: list, pid: 4321), "client:0190a1b2-c3d4-7e5f-8a9b-4c1d2e3f4a5b")
        XCTAssertEqual(TerminalTab.rexClient(in: list, pid: 512), "client:0190a1b2-c3d4-7e5f-8a9b-5c1d2e3f4a5b")
        XCTAssertNil(TerminalTab.rexClient(in: list, pid: 7))
        XCTAssertNil(TerminalTab.rexClient(in: Data("[]".utf8), pid: 4321))
    }

    func testOneValueCanBeReadFromAProcessEnvironment() throws {
        // Read back from this process itself. (macOS withholds the
        // environment of its own system tools, so one of those won't do.)
        let home = try XCTUnwrap(ProcessInfo.processInfo.environment["HOME"])
        XCTAssertEqual(ProcessTree.environmentValue("HOME", of: getpid()), home)
        XCTAssertNil(ProcessTree.environmentValue("NANANOTCH_NOT_SET", of: getpid()))
        // A name that is only the start of another doesn't match it.
        XCTAssertNil(ProcessTree.environmentValue("HOM", of: getpid()))
        XCTAssertNil(ProcessTree.environmentValue("HOME", of: -5))
    }

    func testAProgramInsideAnAppBundleIsTracedToThatBundle() throws {
        // This test runs inside the app, so its own program sits in the app's bundle.
        let program = try XCTUnwrap(ProcessTree.executable(of: getpid()))
        XCTAssertEqual(ProcessTree.bundleIdentifier(enclosing: program), Bundle.main.bundleIdentifier)
        XCTAssertNil(ProcessTree.bundleIdentifier(enclosing: URL(fileURLWithPath: "/bin/zsh")))
        XCTAssertEqual(ProcessTree.ancestorExecutable(of: getpid(), inBundle: try XCTUnwrap(Bundle.main.bundleIdentifier)), program)
        XCTAssertNil(ProcessTree.ancestorExecutable(of: getpid(), inBundle: "example.not.running"))
    }

    func testAProcessWithoutATerminalHasNoDevice() {
        // The test runner isn't attached to a terminal, and process 0 doesn't exist.
        XCTAssertNil(ProcessTree.tty(of: 0))
    }
}

final class ShortcutTests: XCTestCase {
    func testTheDefaultShortcut() {
        let shortcut = Shortcut.switchSessions
        XCTAssertEqual(shortcut.keycaps, ["⌥", "Tab"])
        // Escape with the same modifier closes the list while that's still held.
        XCTAssertEqual(shortcut.with(keyCode: kVK_Escape).keycaps, ["⌥", "Esc"])
        XCTAssertEqual(shortcut.adding(shiftKey).keycaps, ["⌥", "⇧", "Tab"])
    }
}
