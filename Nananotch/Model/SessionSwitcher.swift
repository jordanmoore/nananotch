import Foundation

/// A session the Claude desktop app knows about that isn't open right now.
struct RecentSession: Identifiable, Equatable {
    /// The desktop app's id for it, `local_…`.
    let id: String
    let title: String
    let directory: String?
    let lastActivity: Date

    var folder: String? {
        guard let directory, !directory.isEmpty else { return nil }
        return URL(fileURLWithPath: directory).lastPathComponent
    }
}

/// A row in the panel's list: a session that's open, or one found by searching.
enum ListedSession: Identifiable, Equatable {
    case open(Session)
    case recent(RecentSession)

    var id: String {
        switch self {
        case .open(let session): return session.id
        case .recent(let recent): return recent.id
        }
    }

    /// Open rows make up the list of active sessions; the rest are recent ones.
    var isOpen: Bool {
        if case .open = self { return true }
        return false
    }
}

/// Which of the two lists is on show before anything is typed.
enum ListScope: Equatable {
    /// The sessions that are open.
    case active
    /// The few used most recently that aren't.
    case recent

    var other: ListScope { self == .active ? .recent : .active }
}

/// Everything the list shows at one moment. The panel is handed one of
/// these, so that while it closes it goes on showing what it showed when the
/// closing began, even as the state behind it resets.
struct Listing: Equatable {
    /// The rows on show, in order.
    var rows: [ListedSession] = []
    /// How many rows there are in all, shown or not.
    var total = 0
    var selectedID: String?
    /// What's typed in the search field. Nil when not searching.
    var query: String?
    /// The keyboard is driving the list.
    var fromKeyboard = false
    var showsNumbers = false
    /// Which of the two lists this is, when nothing has been typed.
    var scope: ListScope = .active
    /// The row Space goes straight to: the session that most needs you, or
    /// with none that does, the most recent one.
    var spaceTargetID: String?

    /// Something has been typed, so the rows are search results.
    var hasQuery: Bool { !(query ?? "").isEmpty }
}

/// Keyboard control of the list.
///
/// It opens on the sessions that are open, the first picked out. The arrows
/// move the pick, Return opens it, and Tab switches to the recent sessions
/// and back. Typing turns the list into a search across every session.
///
/// The order is fixed between keystrokes. Sessions change state all the time,
/// and rows reshuffling under the selection would make it impossible to land
/// on the one you're aiming for.
struct SessionSwitcher: Equatable {
    /// Which of the two lists is up. Search results belong to neither, but
    /// this is where clearing the search goes back to.
    private(set) var scope: ListScope
    private(set) var order: [String]
    private(set) var selectedID: String?
    /// What has been typed. Nil until the first keystroke, while it's still a plain list.
    private(set) var query: String?
    /// The first row on show, when there are more rows than fit.
    private(set) var firstVisible = 0
    /// How many rows fit.
    let rowLimit: Int
    /// The pick has been moved since the list came up, by a key or by the
    /// pointer. From then on Space opens the row it's on.
    private(set) var hasNavigated = false

    var isSearching: Bool { query != nil }
    /// Something has been typed: the rows are search results, not one of the two lists.
    var hasQuery: Bool { !(query ?? "").isEmpty }

    /// A list in a fixed order. Starts on the first row, the session that
    /// most needs you, or on the last when stepping backwards.
    init(order: [String], scope: ListScope = .active, reverse: Bool = false, rowLimit: Int = SessionSearch.keyboardRows) {
        self.order = order
        self.scope = scope
        self.rowLimit = rowLimit
        selectedID = reverse ? order.last : order.first
        keepSelectionVisible()
    }

    /// A list the keyboard takes over from the pointer. The first arrow press
    /// moves on from the row the pointer is on; with the pointer on no row,
    /// it starts at the top, or at the bottom going up.
    init(order: [String], scope: ListScope, from hovered: String?, reverse: Bool) {
        self.init(order: order, scope: scope, reverse: reverse)
        if let hovered, order.contains(hovered) {
            select(hovered)
            step(reverse: reverse)
        }
        hasNavigated = true
    }

    /// A search with nothing typed yet.
    static func searching(results: [String], scope: ListScope = .active) -> SessionSwitcher {
        var switcher = SessionSwitcher(order: results, scope: scope)
        switcher.query = ""
        return switcher
    }

    /// The search field was clicked: typing goes there from now on. The rows
    /// stay as they are until something is typed.
    mutating func beginSearch() {
        if query == nil { query = "" }
    }

    /// Moves the selection one place, wrapping at either end.
    mutating func step(reverse: Bool) {
        guard !order.isEmpty else { return }
        hasNavigated = true
        guard let selectedID, let index = order.firstIndex(of: selectedID) else {
            self.selectedID = order.first
            keepSelectionVisible()
            return
        }
        let next = (index + (reverse ? -1 : 1) + order.count) % order.count
        self.selectedID = order[next]
        keepSelectionVisible()
    }

    /// Picks a row outright, as when its number is pressed or the pointer moves onto it.
    mutating func select(_ id: String) {
        guard order.contains(id) else { return }
        selectedID = id
        hasNavigated = true
        keepSelectionVisible()
    }

    /// Switches to one of the two lists, its first row picked.
    mutating func show(_ scope: ListScope, order: [String]) {
        self.scope = scope
        self.order = order
        selectedID = order.first
        hasNavigated = false
        firstVisible = 0
    }

    /// Replaces what's been typed and the rows for it. The first is picked:
    /// for a search, the best match.
    mutating func setQuery(_ query: String, results: [String]) {
        self.query = query
        order = results
        selectedID = results.first
        hasNavigated = false
        firstVisible = 0
    }

    /// Keeps up with sessions that open or close while the list is up. Ones
    /// that no longer belong drop out and everything else stays where it was.
    /// The list of open sessions also takes on newly opened ones, at the end;
    /// the recent list and search results don't grow on their own.
    mutating func reconcile(open: [String], recent: [String]) {
        let selectedIndex = selectedID.flatMap { order.firstIndex(of: $0) }
        var updated: [String]
        if hasQuery {
            let known = Set(open + recent)
            updated = order.filter(known.contains)
        } else if scope == .active {
            let live = Set(open)
            updated = order.filter(live.contains)
            updated += open.filter { !order.contains($0) }
        } else {
            let live = Set(recent)
            updated = order.filter(live.contains)
        }

        if let selectedID, updated.contains(selectedID) {
            // Still there; nothing to do.
        } else if updated.isEmpty {
            selectedID = nil
        } else {
            // The selected session went: whichever now holds its place takes over.
            selectedID = updated[min(selectedIndex ?? 0, updated.count - 1)]
        }
        order = updated
        keepSelectionVisible()
    }

    /// Which rows to show when there are more than fit. The window moves only
    /// as far as it has to for the pick to be in view, so picking a row
    /// that's already on show never moves the rows under the pointer.
    var visibleRange: Range<Int> {
        guard rowLimit > 0, order.count > rowLimit else { return 0..<order.count }
        let start = min(max(firstVisible, 0), order.count - rowLimit)
        return start..<(start + rowLimit)
    }

    private mutating func keepSelectionVisible() {
        guard rowLimit > 0, order.count > rowLimit,
              let index = selectedID.flatMap({ order.firstIndex(of: $0) }) else {
            firstVisible = 0
            return
        }
        if index < firstVisible {
            firstVisible = index
        } else if index >= firstVisible + rowLimit {
            firstVisible = index - rowLimit + 1
        }
        firstVisible = min(max(firstVisible, 0), order.count - rowLimit)
    }
}

/// Finding sessions by what's typed.
enum SessionSearch {
    /// Rows shown when the pointer opened the panel. More open sessions than
    /// this is rare; the rest are counted beneath.
    static let pointerRows = 5
    /// Rows shown from the keyboard, which slides them to keep the pick in view.
    static let keyboardRows = 8

    /// The rows actually on show out of everything listed. From the keyboard
    /// that's a window that follows the pick; from the pointer, the first few.
    static func visibleRows(of all: [ListedSession], switcher: SessionSwitcher?) -> [ListedSession] {
        guard let switcher else { return Array(all.prefix(pointerRows)) }
        let range = switcher.visibleRange
        return Array(all[min(range.lowerBound, all.count)..<min(range.upperBound, all.count)])
    }

    /// How many sessions that aren't open to offer before anything is typed.
    static let suggestedRecents = 4
    static let resultLimit = 40

    /// One of the two lists shown before anything is typed: the open
    /// sessions in the order they need you, or the few used most recently
    /// that aren't open.
    static func rows(in scope: ListScope, open: [Session], recent: [RecentSession]) -> [ListedSession] {
        switch scope {
        case .active: return open.map(ListedSession.open)
        case .recent: return closed(recent, open: open).prefix(suggestedRecents).map(ListedSession.recent)
        }
    }

    /// The recent sessions that aren't open. One that's open is listed once, as open.
    static func closed(_ recent: [RecentSession], open: [Session]) -> [RecentSession] {
        let openHostIDs = Set(open.compactMap(\.hostSessionID))
        return recent.filter { !openHostIDs.contains($0.id) }
    }

    /// The same rows put back in an order they were in before, any new ones
    /// after them. While the panel is open under the pointer its rows keep
    /// their places this way: sessions change state all the time, and a row
    /// shouldn't move out from under a click.
    static func holding(_ order: [String], _ rows: [ListedSession]) -> [ListedSession] {
        var place: [String: Int] = [:]
        for (index, id) in order.enumerated() where place[id] == nil { place[id] = index }
        let kept = rows.filter { place[$0.id] != nil }.sorted { (place[$0.id] ?? 0) < (place[$1.id] ?? 0) }
        return kept + rows.filter { place[$0.id] == nil }
    }

    /// Open sessions first, in the order they need you, then the rest, most
    /// recently used first. Every word typed has to appear in a session's
    /// title or folder name.
    static func results(query: String, open: [Session], recent: [RecentSession]) -> [ListedSession] {
        let closed = Self.closed(recent, open: open)
        let words = tokens(query)

        guard !words.isEmpty else {
            return rows(in: .active, open: open, recent: recent) + rows(in: .recent, open: open, recent: recent)
        }
        let openMatches = open.filter { matches(words, in: [$0.displayTitle, folder(of: $0.directory)]) }
        let closedMatches = closed.filter { matches(words, in: [$0.title, $0.folder]) }
        return Array((openMatches.map(ListedSession.open) + closedMatches.map(ListedSession.recent)).prefix(resultLimit))
    }

    static func tokens(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }
    }

    static func matches(_ words: [String], in fields: [String?]) -> Bool {
        let haystack = fold(fields.compactMap { $0 }.joined(separator: " "))
        return words.allSatisfy(haystack.contains)
    }

    /// Lowercased, accents removed: "café" matches "cafe".
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func folder(of directory: String?) -> String? {
        guard let directory, !directory.isEmpty else { return nil }
        return URL(fileURLWithPath: directory).lastPathComponent
    }
}

/// Where to send someone who picks a session.
enum SessionLink {
    /// The link the Claude desktop app answers by showing one of its own
    /// sessions. `hostSessionID` is the app's id for the session, as Claude
    /// Code records it. Nil for anything that doesn't look like one.
    static func desktopURL(hostSessionID: String) -> URL? {
        guard hostSessionID.range(of: "^local_[A-Za-z0-9-]{1,64}$", options: .regularExpression) != nil else { return nil }
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "code"
        components.path = "/continue"
        components.queryItems = [URLQueryItem(name: "session", value: hostSessionID)]
        return components.url
    }
}
