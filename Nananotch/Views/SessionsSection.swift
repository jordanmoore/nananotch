import SwiftUI

/// Where typing goes: a search across every session. Clicking it, pressing
/// slash, or simply typing while the list is up, starts a search.
struct SearchField: View {
    @ObservedObject var model: AppModel
    let listing: Listing
    @State private var hovering = false

    var body: some View {
        let query = listing.query
        let searching = query != nil
        // The text starts 44 in from the panel, the line the row titles
        // beneath start on: 6 from the field's edge to the keycap, 16 for
        // the keycap, 4 on to the text.
        HStack(spacing: 4) {
            // The key that puts the cursor here, where a magnifying glass
            // would otherwise be.
            Keycaps(keys: ["/"])
                .frame(width: 16, height: 16)
            HStack(spacing: 1) {
                if let query, !query.isEmpty {
                    Text(query)
                        .type(13)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        // When the text outgrows the field, keep the end in view: that's where typing happens.
                        .truncationMode(.head)
                }
                if searching {
                    RoundedRectangle(cornerRadius: 0.75)
                        .fill(Palette.ink)
                        .frame(width: 1.5, height: 14)
                }
                if query?.isEmpty ?? true {
                    Text(!listing.fromKeyboard || searching ? "Search sessions" : "Type to search")
                        .type(13)
                        .foregroundStyle(hovering && !searching ? Palette.mutedHover : Palette.muted)
                        .lineLimit(1)
                        .padding(.leading, searching ? 3 : 0)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 6)
        .padding(.trailing, Layout.rowPadding)
        .frame(height: 32)
        // An outline, not a fill: the field should sit quieter than the rows beneath it.
        .background(
            RoundedRectangle(cornerRadius: Layout.rowCorner, style: .continuous)
                .strokeBorder(searching ? Palette.hairlineActive : hovering ? Palette.hairlineHover : Palette.hairline, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        // Set in from the row highlights. The right edge is on the line the
        // times and the heading's far end finish on. The left edge is 2 out
        // from the line the status text and the heading start on, which
        // gives the keycap its room.
        .padding(.leading, Layout.rowPadding - 2)
        .padding(.trailing, Layout.rowPadding)
        .onTapGesture { model.searchRequested?() }
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Search sessions")
        .accessibilityValue(query ?? "")
        .accessibilityAddTraits(.isSearchField)
    }
}

/// The list of sessions: the ones that are open, most pressing first. A
/// search lists whatever matches, open or not. There is no heading.
struct SessionsSection: View {
    @ObservedObject var model: AppModel
    let listing: Listing

    var body: some View {
        let rows = listing.rows
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                // Held modifier: the first nine rows show their number.
                let number = listing.showsNumbers && index < 9 ? index + 1 : nil
                let isSelected = listing.selectedID == item.id
                switch item {
                case .open(let session):
                    SessionRow(session: session, model: model, isSelected: isSelected, number: number,
                               showsSpaceKey: listing.spaceTargetID == item.id)
                case .recent(let recent):
                    RecentRow(recent: recent, model: model, isSelected: isSelected, number: number,
                              showsSpaceKey: listing.spaceTargetID == item.id)
                }
            }
            if rows.isEmpty {
                Text(emptyText)
                    .rowDetail()
                    .foregroundStyle(Palette.detail)
                    .padding(.horizontal, Layout.rowPadding)
                    .padding(.vertical, 7)
            } else if listing.total > rows.count {
                Text("\(listing.total - rows.count) more")
                    .rowDetail()
                    .foregroundStyle(Palette.detail)
                    .padding(.horizontal, Layout.rowPadding)
                    .padding(.top, 4)
            }
        }
        // With the 6 between the field and the list, the first row's
        // highlight sits 10 below the search field: the panel's own inset.
        .padding(.top, 4)
    }

    private var emptyText: String {
        if listing.hasQuery { return "No sessions match" }
        return listing.scope == .active ? "No open sessions" : "No recent sessions"
    }
}

/// Makes a row pressable: lit from the moment the mouse goes down, let go of
/// if the pointer is dragged off it, and acted on when released inside.
private struct RowPress: ViewModifier {
    @Binding var pressed: Bool
    let action: () -> Void
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let inside = CGRect(origin: .zero, size: size).contains(value.location)
                        if pressed != inside { pressed = inside }
                    }
                    .onEnded { value in
                        pressed = false
                        if CGRect(origin: .zero, size: size).contains(value.location) { action() }
                    }
            )
    }
}

/// Follows the pointer over a row. Every movement is reported, not only
/// arriving and leaving, so that a pointer on the move can be told from one
/// that was already resting there when the list came up.
private struct RowHover: ViewModifier {
    @Binding var hovering: Bool
    let moved: () -> Void
    let left: () -> Void

    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                if !hovering { hovering = true }
                moved()
            case .ended:
                if hovering { hovering = false }
                left()
            }
        }
    }
}

/// A session that isn't open: its title over the folder it ran in, with when
/// it was last used at the end of the row.
struct RecentRow: View {
    let recent: RecentSession
    @ObservedObject var model: AppModel
    var isSelected = false
    var number: Int?
    /// Space goes straight to this row.
    var showsSpaceKey = false
    @State private var hovering = false
    @State private var pressed = false

    /// Lit by the pointer. While the keyboard is driving there's one
    /// highlight, the pick, and the pointer moves that instead.
    private var hot: Bool { hovering && model.switcher == nil }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let number {
                RowNumber(number: number)
            } else {
                StatusGlyph(.recent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(recent.title)
                    .rowTitle()
                    .foregroundStyle(isSelected ? Palette.ink : Palette.ink.opacity(0.7))
                    .lineLimit(1)
                if let folder = recent.folder {
                    Text(folder)
                        .rowDetail()
                        .foregroundStyle(hot ? Palette.detailHover : Palette.detail)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                if showsSpaceKey { SpaceKey() }
                // When it was last used, where an open session keeps its clock.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(TimeText.ago(recent.lastActivity, now: context.date))
                        .rowDetail(tabular: true)
                        .foregroundStyle(Palette.detail)
                }
            }
        }
        .padding(.horizontal, Layout.rowPadding)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Layout.rowCorner, style: .continuous)
                .fill(isSelected || pressed ? Palette.selection : hot ? Palette.rowHover : Color.clear)
        )
        .contentShape(Rectangle())
        .modifier(RowPress(pressed: $pressed) { model.open(.recent(recent)) })
        .modifier(RowHover(hovering: $hovering, moved: { model.pointerIsOn(recent.id) }, left: { model.pointerLeft(recent.id) }))
        .animation(Motion.hover, value: hot)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.open(.recent(recent)) }
    }

}

/// One session: its title over the folder it runs in, or over Claude's last
/// message once it has finished, and beneath that any prompt it's waiting on.
struct SessionRow: View {
    let session: Session
    @ObservedObject var model: AppModel
    /// Picked out from the keyboard.
    var isSelected = false
    /// Shown in place of the mark while the list's modifier is held.
    var number: Int?
    /// Space goes straight to this row.
    var showsSpaceKey = false
    @State private var hovering = false
    @State private var pressed = false

    /// Lit by the pointer. While the keyboard is driving there's one
    /// highlight, the pick, and the pointer moves that instead.
    private var hot: Bool { hovering && model.switcher == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                if let number {
                    RowNumber(number: number)
                } else {
                    StatusGlyph(session: session)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.displayTitle)
                        .rowTitle()
                        .foregroundStyle(titleColour)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .rowDetail()
                            .foregroundStyle(detailColour)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            if let request = session.request {
                PromptView(request: request, model: model)
                    .padding(.leading, 24)
            }
        }
        .padding(.horizontal, Layout.rowPadding)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Layout.rowCorner, style: .continuous)
                .fill(isSelected || pressed ? Palette.selection : hot ? Palette.rowHover : Color.clear)
        )
        .contentShape(Rectangle())
        .modifier(RowPress(pressed: $pressed) { model.open(.open(session)) })
        .modifier(RowHover(hovering: $hovering, moved: { model.pointerIsOn(session.id) }, left: { model.pointerLeft(session.id) }))
        // Hover eases in. The pick and the press move at once: they have to
        // keep up with fast tapping.
        .animation(Motion.hover, value: hot)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([session.displayTitle, state, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.open(.open(session)) }
    }

    /// Idle sessions sit back a little; everything else is at full strength.
    private var titleColour: Color {
        session.phase == .idle && !isSelected ? Palette.ink.opacity(0.7) : Palette.ink
    }

    private var detailColour: Color {
        hot ? Palette.detailHover : Palette.detail
    }

    /// The line under the title: the project folder. What the session is
    /// doing is said by its mark and by the end of its row. There are two
    /// exceptions. A finished session shows what Claude last said, because
    /// that is what tells you whether to go and look. A session waiting on a
    /// decision says so, because nothing else would.
    private var detail: String? {
        switch session.phase {
        case .finished:
            if let message = session.lastMessage, !message.isEmpty { return message }
        case .needsApproval, .needsAnswer:
            return state
        case .working, .idle:
            break
        }
        return folder
    }

    /// Left out when the title is the folder's name already.
    private var folder: String? {
        guard let title = session.title, !title.isEmpty, let directory = session.directory else { return nil }
        let name = URL(fileURLWithPath: directory).lastPathComponent
        return name.isEmpty ? nil : name
    }

    /// What the session is doing, in words. Not drawn; read out by VoiceOver.
    private var state: String {
        switch session.phase {
        case .working(let label): return label
        case .needsApproval: return "Waiting for your approval"
        case .needsAnswer: return "Has a question for you"
        case .finished: return "Finished"
        case .idle: return "Idle"
        }
    }

    /// The end of the row: a clock while the session works, or how long ago it
    /// finished. The row Space goes straight to has that key just before it,
    /// so the times keep to their own column.
    private var trailing: some View {
        HStack(spacing: 8) {
            if showsSpaceKey { SpaceKey() }
            switch session.phase {
            case .working:
                // A running clock for the turn.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TimeText.clock(context.date.timeIntervalSince(session.turnStarted ?? session.phaseSince)))
                        .rowDetail(tabular: true)
                        .foregroundStyle(Palette.detail)
                }
            case .finished:
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(TimeText.ago(session.phaseSince, now: context.date))
                        .rowDetail(tabular: true)
                        .foregroundStyle(Palette.detail)
                }
            case .needsApproval, .needsAnswer, .idle:
                EmptyView()
            }
        }
    }
}

/// A prompt Claude Code is holding open, with the buttons that answer it.
struct PromptView: View {
    let request: PromptRequest
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(request.headline)
                .type(12, weight: 500)
                .foregroundStyle(Palette.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if !request.detail.isEmpty {
                Text(request.detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.ink.opacity(0.75))
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: Layout.rowCorner, style: .continuous).fill(Palette.tile))
            }

            switch request.kind {
            case .permission:
                // The white button is the one Return presses. That's Allow
                // until Tab moves it, and always Allow without the keyboard.
                let picked = model.pickedAnswer(for: request) ?? 0
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    NotchButton(title: "Deny", kind: picked == (request.always == nil ? 1 : 2) ? .primary : .secondary) {
                        model.respond(to: request, allow: false)
                    }
                    // Claude Code's own "don't ask again", when it suggests one.
                    if let always = request.always {
                        NotchButton(title: always.label, kind: picked == 1 ? .primary : .secondary) {
                            model.respond(to: request, allow: true, always: true)
                        }
                        .help(always.detail)
                    }
                    NotchButton(title: "Allow", kind: picked == 0 ? .primary : .secondary) { model.respond(to: request, allow: true) }
                }
            case .choice(_, let options):
                // From the keyboard one choice is white, the first to begin
                // with: the one Return gives. Tab moves it.
                let picked = model.pickedAnswer(for: request)
                VStack(spacing: 6) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        NotchButton(title: option.label, kind: picked == index ? .primary : .secondary, fillsWidth: true) {
                            model.choose(option, for: request)
                        }
                        .help(option.detail ?? "")
                    }
                }
            }
        }
    }
}

/// The Space keycap on the row Space opens. It takes up the height of a line
/// of the title and no more, so that a row with a single line is the same
/// height with it as without; the keycap itself is a point taller each way
/// and runs past.
struct SpaceKey: View {
    var body: some View {
        Keycaps(keys: ["Space"])
            .fixedSize()
            .frame(height: 14)
    }
}

/// A row's number, shown where its mark goes while the list's modifier is
/// held: the key that jumps straight to it, set as a keycap like the others.
struct RowNumber: View {
    let number: Int

    var body: some View {
        Keycaps(keys: ["\(number)"])
            // A point larger each way than the 14-point slot it sits in,
            // which keeps its place in the row; the keycap runs past it.
            .fixedSize()
            .frame(width: 14, height: 14)
            .accessibilityLabel("Option \(number)")
    }
}
