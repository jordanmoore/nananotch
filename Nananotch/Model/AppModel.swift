import AppKit
import ServiceManagement
import SwiftUI

/// The size of the notch the panel hangs from.
struct NotchMetrics: Equatable {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    /// False on a display without a notch, where the panel hangs from the middle of the menu bar.
    var hasPhysicalNotch: Bool

    static let standIn = NotchMetrics(notchWidth: 185, notchHeight: 32, hasPhysicalNotch: true)

    static func measure(_ screen: NSScreen) -> NotchMetrics {
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           right.minX > left.maxX {
            return NotchMetrics(notchWidth: right.minX - left.maxX, notchHeight: screen.safeAreaInsets.top, hasPhysicalNotch: true)
        }
        // No notch here. What stands in for one is the size of this Mac's
        // real notch if it has one on another display, so that the two look
        // alike; otherwise the size of a MacBook Pro's.
        if let builtIn = NSScreen.screens.first(where: { $0 != screen && $0.safeAreaInsets.top > 0 }) {
            let real = measure(builtIn)
            if real.hasPhysicalNotch {
                return NotchMetrics(notchWidth: real.notchWidth, notchHeight: real.notchHeight, hasPhysicalNotch: false)
            }
        }
        return NotchMetrics(notchWidth: standIn.notchWidth, notchHeight: standIn.notchHeight, hasPhysicalNotch: false)
    }

    /// The display in use: the one holding the front window of the app in
    /// front, else the one the pointer is on. Nil while this app itself is in
    /// front, as it is for a moment while it holds the keyboard.
    static func activeScreen() -> NSScreen? {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              front != ProcessInfo.processInfo.processIdentifier else { return nil }
        // Asks only where windows are and whose they are, which needs no permission.
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for window in listed {
            guard (window[kCGWindowOwnerPID as String] as? pid_t) == front,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let box = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box), frame.width > 50, frame.height > 50 else { continue }
            // Window positions are measured down from the top of the primary
            // display; screens are measured up from its bottom.
            let centre = CGPoint(x: frame.midX, y: primaryHeight - frame.midY)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { return screen }
            break
        }
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) }
    }

    /// The display with a notch if there is one, else the main display.
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}

/// Everything the panel shows, and the actions it offers.
@MainActor
final class AppModel: ObservableObject {
    enum Page {
        case overview, settings
    }

    @Published private(set) var sessions: [Session] = []
    @Published private(set) var headline: Headline = .quiet
    @Published private(set) var link = HookInstaller.State()
    @Published private(set) var linkError: String?
    @Published private(set) var opensAtLogin = false
    /// Set while the keyboard is driving the list: stepping through it, or searching.
    @Published private(set) var switcher: SessionSwitcher?
    /// True while the list is up and its modifier is held: rows show numbers
    /// in place of their marks, and that number jumps straight to the row.
    @Published private(set) var showsRowNumbers = false
    /// While the keyboard is driving the list: whether the pointer has moved
    /// since the last key. Until it does, a pointer that happens to be
    /// resting on the list picks nothing out.
    @Published private(set) var pointerSelects = false
    /// Sessions the Claude desktop app knows about, for search.
    @Published private(set) var recentSessions: [RecentSession] = []
    @Published private(set) var switcherEnabled = UserDefaults.standard.object(forKey: AppModel.switcherEnabledKey) as? Bool ?? true
    /// Whether the panel moves as it opens, closes and changes size. Off, it
    /// does all three at once.
    @Published private(set) var animatesPanel = !Motion.isOff
    /// Whether the panel moves to whichever display is in use. Off, it stays
    /// on the display with the notch.
    @Published private(set) var followsActiveDisplay = UserDefaults.standard.bool(forKey: AppModel.followsActiveDisplayKey)
    /// Whether the panel makes its three sounds. Off until it's asked for.
    @Published private(set) var playsSounds = UserDefaults.standard.bool(forKey: AppModel.playsSoundsKey)
    /// What's known about a newer version of the app.
    @Published private(set) var update: UpdateState = .unchecked
    /// Where putting a newer version in has got to, once it's been asked for.
    @Published private(set) var install: UpdateInstall = .idle
    /// Whether the copy that's running can be swapped for a newer one where
    /// it is. Where it can't, the newer one is offered as a download.
    private(set) var placement = UpdateInstaller.placement(of: Bundle.main.bundleURL)
    @Published var isExpanded = false
    /// True for the moment the panel takes to draw back into the notch. It
    /// stays fully drawn until it's all the way in, then vanishes.
    @Published var isRetracting = false
    /// Set by the window controller just before the panel opens or closes:
    /// whether a key did it. The keyboard gets its answer faster.
    var movedByKeyboard = false
    @Published var page: Page = .overview
    @Published var metrics = NotchMetrics.standIn

    /// The size the panel is laid out at, flares included. The window controller
    /// reads it to know where the pointer counts as inside.
    var islandSize: CGSize = .zero

    /// Called when the panel should close of its own accord, as after picking a session.
    var closePanel: (() -> Void)?
    /// Called when the switcher preference changes.
    var switcherEnabledChanged: ((Bool) -> Void)?
    /// Called when the search field is clicked, to hand the keyboard to it.
    var searchRequested: (() -> Void)?

    private static let switcherEnabledKey = "switcherEnabled"
    private static let followsActiveDisplayKey = "followsActiveDisplay"
    private static let playsSoundsKey = "playsSounds"
    /// The tag of the latest release GitHub last reported, and when it was asked.
    private static let latestVersionKey = "latestVersion"
    private static let lastUpdateCheckKey = "lastUpdateCheck"
    /// There's no switch for this one. `defaults write uk.co.jordanm.Nananotch
    /// checksForUpdates -bool NO` stops the app looking by itself; the button
    /// in Settings still works.
    private static let checksForUpdatesKey = "checksForUpdates"

    /// Called when the display setting changes, so the window can move.
    var followsActiveDisplayChanged: (() -> Void)?

    /// Claude Code is connected: sessions report what they're doing.
    var isConnected: Bool { link.reportsSessions }

    private var store = SessionStore()
    /// The tool input behind each prompt on show, needed to build its answer.
    private var promptInputs: [UUID: [String: Any]] = [:]
    /// What Claude Code suggested for "don't ask again" with each prompt.
    private var promptSuggestions: [UUID: [[String: Any]]] = [:]
    private let server = HookServer()
    private let registry = RegistryWatcher()
    private let sessionIndex = DesktopSessionIndex()
    private let claude = ClaudeLink()
    private var housekeeping: Timer?
    private var updateTimer: Timer?
    private var isAskingGitHub = false
    private var askedByHand = false
    private let sounds = Sounds()
    /// The sessions that were waiting on a decision, and those finished and
    /// unread, the last time the list was published: a sound is for one
    /// that has just joined them.
    private var waitingIDs: Set<String> = []
    private var unreadIDs: Set<String> = []

    // MARK: Lifecycle

    func start() {
        server.onEvent = { [weak self] envelope, connection in
            MainActor.assumeIsolated { self?.receive(envelope, connection: connection) }
        }
        server.onAbandon = { [weak self] id in
            MainActor.assumeIsolated { self?.promptAbandoned(id) }
        }
        server.start(at: Wire.socketURL)

        registry.onChange = { [weak self] entries in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.store.apply(registry: entries, now: Date())
                self.publish()
            }
        }
        registry.start()

        sessionIndex.onChange = { [weak self] sessions in
            MainActor.assumeIsolated { self?.recentSessions = sessions }
        }
        sessionIndex.refresh()

        claude.refreshHelper()
        refreshLink()
        opensAtLogin = SMAppService.mainApp.status == .enabled

        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.store.prune(now: Date(), isAlive: ProcessTree.isAlive)
                self.publish()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        housekeeping = timer

        // What the last look found is known at once; the next look waits a
        // moment so that launching isn't held up by it, and after that the
        // app asks itself once an hour whether a day has gone by.
        update = storedUpdate()
        let updates = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForUpdatesIfDue() }
        }
        updates.tolerance = 10 * 60
        RunLoop.main.add(updates, forMode: .common)
        updateTimer = updates
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkForUpdatesIfDue() }
    }

    func stop() {
        housekeeping?.invalidate()
        updateTimer?.invalidate()
        registry.stop()
        server.stop()
    }

    // MARK: Sessions

    private func receive(_ envelope: [String: Any], connection: UUID?) {
        guard let event = HookEvent(envelope: envelope) else {
            if let connection { server.reply(to: connection, with: nil) }
            return
        }
        let prompt = store.apply(event, requestID: connection, now: Date())
        if let connection {
            if let prompt {
                promptInputs[prompt.id] = event.toolInput
                promptSuggestions[prompt.id] = AlwaysAllow.usable(event.permissionSuggestions)
            } else {
                // Not a prompt the notch can answer: step aside at once.
                server.reply(to: connection, with: nil)
            }
        }
        if let parent = event.parentPID, store.sessions[event.sessionID]?.pid == nil,
           let pid = ProcessTree.claudeProcess(from: parent) {
            store.setPID(pid, for: event.sessionID)
        }
        publish()
    }

    /// The helper waiting on a prompt went away before the notch answered.
    private func promptAbandoned(_ id: UUID) {
        guard promptInputs.removeValue(forKey: id) != nil else { return }
        promptSuggestions[id] = nil
        let request = store.sessions.values.compactMap(\.request).first { $0.id == id }
        // A helper that left early was dismissed because the prompt was settled
        // in Claude Code. One that waited the whole time simply gave up, and the
        // prompt is still open there.
        let waited = request.map { Date().timeIntervalSince($0.receivedAt) } ?? 0
        store.clearRequest(id, resolved: waited < Wire.replyTimeout - 10, now: Date())
        publish()
    }

    private func publish() {
        // Any prompt the store has let go of gets its helper released.
        let shown = Set(store.sessions.values.compactMap { $0.request?.id })
        for id in promptInputs.keys where !shown.contains(id) {
            server.reply(to: id, with: nil)
            promptInputs[id] = nil
            promptSuggestions[id] = nil
        }
        let ordered = store.ordered
        if ordered != sessions { sessions = ordered }
        announce(ordered)
        switcher?.reconcile(open: ordered.map(\.id), recent: SessionSearch.closed(recentSessions, open: ordered).map(\.id))
        var current = store.headline
        #if DEBUG
        // For checking how the panel opens from nothing while sessions are busy.
        if ProcessInfo.processInfo.environment["NANANOTCH_DEBUG_QUIET"] != nil { current = .quiet }
        #endif
        if current != headline { headline = current }
    }

    /// Plays the sound for a session that has just stopped for a decision,
    /// or a turn that has just finished.
    private func announce(_ sessions: [Session]) {
        let waiting = Set(sessions.filter(\.needsAttention).map(\.id))
        let unread = Set(sessions.filter { $0.phase == .finished && !$0.seen }.map(\.id))
        if let cue = Sounds.cue(waiting: waiting, wasWaiting: waitingIDs, unread: unread, wasUnread: unreadIDs) { play(cue) }
        waitingIDs = waiting
        unreadIDs = unread
    }

    private func play(_ cue: Sounds.Cue) {
        if playsSounds { sounds.play(cue) }
    }

    /// The prompt the keyboard can answer: the one on the picked row. A
    /// prompt is only ever answered from the row it belongs to, so it's
    /// always the one being looked at.
    var keyedPrompt: PromptRequest? {
        guard let switcher else { return nil }
        return sessions.first { $0.id == switcher.selectedID }?.request
    }

    /// Which of that prompt's answers is picked, counting from none: Allow,
    /// "always" where it's offered, then Deny; or a question's choices in order. Tab moves it and Return
    /// gives it. It starts on the first for each new prompt.
    @Published private var answerIndex = 0
    private var answerOwner: UUID?

    private func answerCount(of request: PromptRequest) -> Int {
        switch request.kind {
        case .permission: return request.always == nil ? 2 : 3
        case .choice(_, let options): return options.count
        }
    }

    /// The picked answer for this prompt, or nil when the keyboard isn't on it.
    func pickedAnswer(for request: PromptRequest) -> Int? {
        guard keyedPrompt?.id == request.id else { return nil }
        return answerOwner == request.id ? answerIndex : 0
    }

    /// Tab on a row with a prompt: on to its next answer, round again from
    /// the last. False when the picked row has no prompt.
    func cycleAnswer(reverse: Bool) -> Bool {
        guard let request = keyedPrompt else { return false }
        let count = answerCount(of: request)
        guard count > 0 else { return false }
        let current = pickedAnswer(for: request) ?? 0
        answerOwner = request.id
        answerIndex = (current + (reverse ? -1 : 1) + count) % count
        if count > 1 { play(.select(forward: !reverse)) }
        return true
    }

    /// Return on a row with a prompt: gives the picked answer. False when
    /// the picked row has no prompt.
    func giveAnswer() -> Bool {
        guard let request = keyedPrompt, let index = pickedAnswer(for: request) else { return false }
        switch request.kind {
        case .permission:
            // Allow, then "always" where it's offered, then Deny.
            let isAlways = request.always != nil && index == 1
            respond(to: request, allow: index == 0 || isAlways, always: isAlways)
        case .choice(_, let options):
            guard options.indices.contains(index) else { return false }
            choose(options[index], for: request)
        }
        return true
    }

    /// Moves the pick to the next session with a prompt waiting. False when there is none.
    func selectNextPrompt() -> Bool {
        guard let switcher, let next = switcher.order.first(where: { id in sessions.first { $0.id == id }?.request != nil }) else { return false }
        self.switcher?.select(next)
        return true
    }

    /// - Parameter always: allow, and have Claude Code apply what it
    ///   suggested so that it doesn't ask again.
    func respond(to request: PromptRequest, allow: Bool, always: Bool = false) {
        guard promptInputs.removeValue(forKey: request.id) != nil else { return }
        let suggestions = promptSuggestions.removeValue(forKey: request.id) ?? []
        server.reply(to: request.id, with: allow ? PromptReply.allow(applying: always ? suggestions : []) : PromptReply.deny())
        store.clearRequest(request.id, resolved: true, now: Date())
        publish()
    }

    func choose(_ option: PromptRequest.Option, for request: PromptRequest) {
        guard case .choice(let question, _) = request.kind,
              let input = promptInputs.removeValue(forKey: request.id) else { return }
        server.reply(to: request.id, with: PromptReply.answer(question: question, label: option.label, originalInput: input))
        store.clearRequest(request.id, resolved: true, now: Date())
        publish()
    }

    /// Takes the person to a session. One the Claude desktop app hosts opens
    /// there directly, whether or not it's running; one in a terminal brings
    /// that terminal forward.
    func open(_ item: ListedSession) {
        closePanel?()
        switch item {
        case .open(let session):
            store.visit(session.id, at: Date())
            if let hostSessionID = session.hostSessionID, let url = SessionLink.desktopURL(hostSessionID: hostSessionID) {
                NSWorkspace.shared.open(url)
            } else if let pid = session.pid, let app = ProcessTree.owningApplication(of: pid) {
                Self.bringForward(app)
                // And, where the terminal can be asked, to the tab it's in.
                TerminalTab.select(pid: pid, in: app)
            }
        case .recent(let recent):
            if let url = SessionLink.desktopURL(hostSessionID: recent.id) { NSWorkspace.shared.open(url) }
        }
    }

    /// Brings an app to the front the way opening it from the Dock does.
    /// Simply asking it to activate is quietly ignored by the system unless
    /// this app happens to be the one in front at that moment.
    private static func bringForward(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else {
            app.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: Keyboard switcher

    /// What the list shows before anything is typed: the open sessions.
    /// The second list, of recent ones, is parked: nothing in the panel
    /// switches to it at present, and recent sessions are found by searching.
    private var defaultScope: ListScope { .active }

    /// The list the pointer has switched to since the panel opened. Nil until it does.
    @Published private(set) var pointerScope: ListScope?

    /// The list on show when the pointer, not the keyboard, is in charge.
    private var shownScope: ListScope { pointerScope ?? defaultScope }

    /// The order the rows were in when the panel opened. They keep it for as
    /// long as it stays open, so that none moves out from under the pointer.
    private var heldOrder: [String]?

    /// The rows the panel lists: the open sessions in the order they need
    /// you, held as they were when the panel opened. While the keyboard is
    /// driving, whichever of the two lists is up, or the results of a search.
    var listedSessions: [ListedSession] {
        guard let switcher else {
            let rows = SessionSearch.rows(in: shownScope, open: sessions, recent: recentSessions)
            return heldOrder.map { SessionSearch.holding($0, rows) } ?? rows
        }
        let open = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let recent = Dictionary(recentSessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return switcher.order.compactMap { id in
            open[id].map(ListedSession.open) ?? recent[id].map(ListedSession.recent)
        }
    }

    /// A snapshot of the list as it stands.
    var listing: Listing {
        let all = listedSessions
        return Listing(
            rows: SessionSearch.visibleRows(of: all, switcher: switcher),
            total: all.count,
            selectedID: switcher?.selectedID,
            query: switcher?.query,
            fromKeyboard: switcher != nil,
            showsNumbers: showsRowNumbers,
            scope: switcher?.scope ?? shownScope,
            spaceTargetID: spaceTargetID
        )
    }

    /// The session you're taken to be in while the list is up: the one you
    /// were last in, if its app was the one in front when the list opened.
    /// The notch can't see which session an app is showing, so this is its
    /// best account of it.
    private var sessionInFront: String?

    private func findSessionInFront() -> String? {
        guard let last = store.lastVisited, let pid = last.pid,
              let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              front != ProcessInfo.processInfo.processIdentifier,
              ProcessTree.owningApplication(of: pid)?.processIdentifier == front else { return nil }
        return last.id
    }

    /// The row Space goes straight to. Among the open sessions that's the one
    /// that most needs you, or with none that does, the one you were in
    /// before the one you're in now. Among the recent ones it's the first,
    /// the one used last. There is always one while there are rows, so the
    /// key never does nothing. With something typed there's none: Space is a
    /// space.
    private var spaceTargetID: String? {
        guard let switcher, !switcher.hasQuery else { return nil }
        // Once the pick has been moved, Space opens the row it's on:
        // reaching for it there is a reflex. Until then it goes where it's
        // most needed.
        if switcher.hasNavigated, let picked = switcher.selectedID { return picked }
        if switcher.scope == .active, let id = store.spaceTarget(here: sessionInFront)?.id, switcher.order.contains(id) {
            return id
        }
        return switcher.order.first
    }

    /// Space: picks the row it goes straight to. False when the list is empty.
    func selectSpaceTarget() -> Bool {
        guard let id = spaceTargetID else { return false }
        switcher?.select(id)
        return true
    }

    /// The rows on show right now, in order. Row numbers count along these.
    var visibleSessions: [ListedSession] {
        SessionSearch.visibleRows(of: listedSessions, switcher: switcher)
    }

    func setShowsRowNumbers(_ shows: Bool) {
        if shows != showsRowNumbers { showsRowNumbers = shows }
    }

    /// Picks the row with this number, counting visible rows from one.
    /// Returns false when there's no such row.
    func selectRow(numbered number: Int) -> Bool {
        let rows = visibleSessions
        guard switcher != nil, number >= 1, number <= rows.count else { return false }
        switcher?.select(rows[number - 1].id)
        return true
    }

    /// Starts switching, or moves the selection on if already switching or searching.
    func stepSwitcher(reverse: Bool) {
        if switcher == nil {
            sessionIndex.refresh()
            sessionInFront = findSessionInFront()
            // The rows start out in the places they're already showing in.
            switcher = SessionSwitcher(order: listedSessions.map(\.id), scope: shownScope, reverse: reverse)
            if playsSounds { sounds.prepareSelect() }
        } else {
            // Opening the list is silent. Each move through it after that ticks.
            let before = switcher?.selectedID
            switcher?.step(reverse: reverse)
            if switcher?.selectedID != before { play(.select(forward: !reverse)) }
        }
    }

    /// Tab, or a click on the heading's far end: switches between the open
    /// sessions and the recent ones. In the middle of a search there's one
    /// list of results, and Tab moves along that.
    func flipList(reverse: Bool) {
        guard let current = switcher else {
            // By pointer. The new list's rows hold their places from here.
            let other = shownScope.other
            heldOrder = scopedIDs(other)
            pointerScope = other
            return
        }
        if current.hasQuery {
            switcher?.step(reverse: reverse)
        } else {
            switcher?.show(current.scope.other, order: scopedIDs(current.scope.other))
        }
    }

    /// The window controller says whether the pointer has moved since the last key.
    func setPointerSelects(_ selects: Bool) {
        if selects != pointerSelects { pointerSelects = selects }
    }

    /// The row under the pointer, if any: where the arrow keys start from
    /// when the pointer opened the panel.
    private(set) var hoveredID: String?

    /// The pointer is moving over this row. While the keyboard is driving
    /// there's one highlight, the pick, and the pointer moves that.
    func pointerIsOn(_ id: String) {
        hoveredID = id
        guard pointerSelects, let switcher, switcher.selectedID != id else { return }
        self.switcher?.select(id)
    }

    func pointerLeft(_ id: String) {
        if hoveredID == id { hoveredID = nil }
    }

    /// An arrow key pressed with the pointer on the list: the keyboard takes
    /// over, moving on from the row the pointer is on.
    func beginSwitcherFromPointer(reverse: Bool) {
        guard switcher == nil else { return }
        sessionIndex.refresh()
        sessionInFront = findSessionInFront()
        switcher = SessionSwitcher(order: listedSessions.map(\.id), scope: shownScope, from: hoveredID, reverse: reverse)
        if switcher?.selectedID != nil { play(.select(forward: !reverse)) }
    }

    /// Starts a search with nothing typed, as when the search field is clicked.
    func beginSearch() {
        guard switcher?.isSearching != true else { return }
        sessionIndex.refresh()
        if switcher == nil {
            sessionInFront = findSessionInFront()
            switcher = .searching(results: listedSessions.map(\.id), scope: shownScope)
        } else {
            switcher?.beginSearch()
        }
    }

    /// Adds typed text to the search, starting one if need be.
    func typeInSwitcher(_ text: String) {
        let current = switcher?.query ?? ""
        // A search can't begin with a space.
        let addition = current.isEmpty ? String(text.drop(while: \.isWhitespace)) : text
        guard !addition.isEmpty || switcher?.isSearching == true else { return }
        setQuery(String((current + addition).prefix(80)))
    }

    /// Deletes the last character typed, or everything.
    func deleteInSwitcher(all: Bool) {
        guard let query = switcher?.query else { return }
        setQuery(all ? "" : String(query.dropLast()))
    }

    private func setQuery(_ query: String) {
        if switcher == nil { switcher = .searching(results: [], scope: shownScope) }
        guard let scope = switcher?.scope else { return }
        // With nothing typed it's the plain list again.
        let rows = query.isEmpty ? scopedIDs(scope) : SessionSearch.results(query: query, open: sessions, recent: recentSessions).map(\.id)
        switcher?.setQuery(query, results: rows)
    }

    private func scopedIDs(_ scope: ListScope) -> [String] {
        SessionSearch.rows(in: scope, open: sessions, recent: recentSessions).map(\.id)
    }

    /// Ends switching or searching. Returns the picked row when `commit` is true.
    @discardableResult
    func endSwitcher(commit: Bool) -> ListedSession? {
        defer {
            switcher = nil
            sessionInFront = nil
            showsRowNumbers = false
            pointerSelects = false
        }
        guard commit, let id = switcher?.selectedID else { return nil }
        return listedSessions.first { $0.id == id }
    }

    func setSwitcherEnabled(_ enabled: Bool) {
        guard enabled != switcherEnabled else { return }
        switcherEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.switcherEnabledKey)
        switcherEnabledChanged?(enabled)
    }

    func setFollowsActiveDisplay(_ follows: Bool) {
        guard follows != followsActiveDisplay else { return }
        UserDefaults.standard.set(follows, forKey: Self.followsActiveDisplayKey)
        followsActiveDisplay = follows
        followsActiveDisplayChanged?()
    }

    func setPlaysSounds(_ plays: Bool) {
        guard plays != playsSounds else { return }
        UserDefaults.standard.set(plays, forKey: Self.playsSoundsKey)
        playsSounds = plays
        // Switched on, it says so in its own voice.
        if plays { sounds.play(.ready) }
    }

    // MARK: Updates

    /// What the last look at GitHub found, read against the version running now.
    private func storedUpdate() -> UpdateState {
        guard let latest = UserDefaults.standard.string(forKey: Self.latestVersionKey),
              let state = UpdateChecker.state(latest: latest, installed: UpdateChecker.installed) else { return .unchecked }
        return state
    }

    /// Whether the app looks for a new version by itself, once a day.
    var checksForUpdates: Bool {
        UserDefaults.standard.object(forKey: Self.checksForUpdatesKey) as? Bool ?? true
    }

    private func checkForUpdatesIfDue() {
        let last = UserDefaults.standard.object(forKey: Self.lastUpdateCheckKey) as? Date
        if UpdateChecker.isDue(lastCheck: last, now: Date(), automatic: checksForUpdates) { checkForUpdates(byHand: false) }
    }

    /// Asks GitHub for the latest release.
    /// - Parameter byHand: asked for in Settings, which shows it happening
    ///   and says so if there's no answer. A look the app takes by itself
    ///   shows nothing until it has found something, fails quietly, and is
    ///   tried again within the hour.
    func checkForUpdates(byHand: Bool = true) {
        if byHand {
            askedByHand = true
            update = .checking
        }
        // One request at a time. Asked by hand while the app's own look is
        // out, that look's answer is the answer.
        guard !isAskingGitHub else { return }
        isAskingGitHub = true
        Task { [weak self] in
            let tag = await UpdateChecker.fetchLatestTag()
            guard let self else { return }
            let byHand = self.askedByHand
            self.isAskingGitHub = false
            self.askedByHand = false
            guard let tag, let state = UpdateChecker.state(latest: tag, installed: UpdateChecker.installed) else {
                if byHand { self.update = .failed }
                return
            }
            UserDefaults.standard.set(tag, forKey: Self.latestVersionKey)
            UserDefaults.standard.set(Date(), forKey: Self.lastUpdateCheckKey)
            self.update = state
        }
    }

    /// Opens the page the latest release is downloaded from.
    func openUpdate() {
        NSWorkspace.shared.open(UpdateChecker.releasePage)
    }

    /// Downloads the latest release, puts it in this copy's place and starts
    /// it. The app goes and comes back as the new version. Until the two
    /// copies change places nothing on disk is touched, and if the new one
    /// won't start they change back.
    func installUpdate() {
        guard placement == .replaceable else { return openUpdate() }
        guard !install.isUnderWay, case .available(let version) = update else { return }
        install = .downloading(version)
        let app = Bundle.main.bundleURL
        let identifier = Bundle.main.bundleIdentifier ?? ""
        let installed = UpdateChecker.installed
        Task { [weak self] in
            do {
                // Asked afresh: what's installed is whatever is latest now,
                // which may be newer than the version the row was showing.
                guard let release = await UpdateChecker.fetchLatest() else { throw UpdateFailure.download }
                guard case .available(let latest) = UpdateChecker.state(latest: release.tag, installed: installed) else {
                    self?.update = .current
                    self?.install = .idle
                    return
                }
                UserDefaults.standard.set(release.tag, forKey: Self.latestVersionKey)
                self?.update = .available(latest)
                self?.install = .downloading(latest)
                let staged = try await UpdateInstaller.stage(release, for: app, identifier: identifier,
                                                             installed: installed, team: UpdateInstaller.ownTeam)
                guard let self else { return staged.discard() }
                self.install = .installing(latest)
                do {
                    try UpdateInstaller.exchange(app, staged.app)
                } catch {
                    staged.discard()
                    throw UpdateFailure.replace
                }
                guard await UpdateInstaller.start(app) else {
                    try? UpdateInstaller.exchange(app, staged.app)
                    staged.discard()
                    throw UpdateFailure.launch
                }
                // The folder now holds the copy this process came from.
                staged.discard()
                NSApp.terminate(nil)
            } catch {
                self?.install = .failed(error as? UpdateFailure ?? .replace)
            }
        }
    }

    #if DEBUG
    /// Looks for a newer release and installs it, as the two buttons in
    /// Settings would, saying on standard output how it went.
    func debugInstallUpdate() {
        // Said line by line, so that it's there to read while the app runs on.
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { [weak self] in
            guard let release = await UpdateChecker.fetchLatest(),
                  case .available(let version) = UpdateChecker.state(latest: release.tag, installed: UpdateChecker.installed) else {
                return print("update: nothing newer")
            }
            guard let self else { return }
            print("update: \(version) found, placement \(self.placement)")
            self.update = .available(version)
            self.installUpdate()
            while self.install.isUnderWay {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            print("update: \(self.install)")
        }
    }
    #endif

    func setAnimatesPanel(_ animates: Bool) {
        guard animates != animatesPanel else { return }
        // Saved first: the panel reads it as it redraws.
        UserDefaults.standard.set(animates, forKey: Motion.animatesPanelKey)
        animatesPanel = animates
    }

    // MARK: Panel

    func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        if expanded {
            page = .overview
            pointerScope = nil
            heldOrder = SessionSearch.rows(in: defaultScope, open: sessions, recent: recentSessions).map(\.id)
        } else {
            heldOrder = nil
            hoveredID = nil
            // Finished turns count as read once the panel has been opened and closed.
            if store.markSeen() { publish() }
        }
        isExpanded = expanded
    }

    func showSettings(_ show: Bool) {
        if show { refreshLink() }
        page = show ? .settings : .overview
    }

    // MARK: Claude Code connection

    func refreshLink() {
        let state = claude.state()
        if state != link { link = state }
    }

    /// Connecting turns on answering prompts from the notch as well. It's
    /// most of the point of connecting, and it can be switched off after.
    func connect() {
        change { try claude.connect(answerPrompts: true) }
    }

    func disconnect() {
        change { try claude.disconnect() }
    }

    func setAnswersPrompts(_ enabled: Bool) {
        change { try claude.connect(answerPrompts: enabled) }
    }

    private func change(_ action: () throws -> Void) {
        do {
            try action()
            linkError = nil
        } catch {
            linkError = error.localizedDescription
        }
        refreshLink()
    }

    func setOpensAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            linkError = nil
        } catch {
            linkError = "Couldn't change the login item: \(error.localizedDescription)"
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    func quit() {
        NSApp.terminate(nil)
    }

    // MARK: Previews

    #if DEBUG
    /// Fills the model with fixed content for rendering design previews.
    func loadPreview(store: SessionStore, link: HookInstaller.State, expanded: Bool, page: Page = .overview,
                     switcherSteps: Int? = nil, recents: [RecentSession] = [], typed: String? = nil, numbered: Bool = false,
                     showsRecent: Bool = false, update: UpdateState = .unchecked,
                     install: UpdateInstall = .idle, placement: Placement = .replaceable) {
        self.update = update
        self.install = install
        self.placement = placement
        playsSounds = false
        showsRowNumbers = numbered
        recentSessions = recents
        self.store = store
        self.link = link
        self.page = page
        isExpanded = expanded
        for request in store.sessions.values.compactMap(\.request) { promptInputs[request.id] = [:] }
        sessions = store.ordered
        headline = store.headline
        if let switcherSteps {
            stepSwitcher(reverse: false)
            for _ in 0..<switcherSteps { stepSwitcher(reverse: false) }
        }
        if showsRecent, switcher?.scope == .active { flipList(reverse: false) }
        if let typed {
            switcher = .searching(results: listedSessions.map(\.id), scope: shownScope)
            if !typed.isEmpty { setQuery(typed) }
        }
    }
    #endif
}
