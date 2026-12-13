import SwiftUI

/// Fills the window and pins the panel to the middle of its top edge.
struct NotchRootView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        let reduced = !Motion.isOff && (systemReduceMotion || Motion.isReduced)
        ZStack(alignment: .top) {
            IslandView(model: model, expanded: model.isExpanded)
                // With Reduce Motion on, the closed panel and the open one
                // are two separate views: one fades out as the other fades
                // in, each at its full size, and nothing moves.
                .id(reduced && model.isExpanded)
                .transition(.fade)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// A plain fade, written out so that debug builds can record it.
private struct Fade: ViewModifier, Animatable {
    var amount: Double

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(amount).probed("fade", amount)
    }
}

private extension AnyTransition {
    static let fade = AnyTransition.modifier(active: Fade(amount: 0), identity: Fade(amount: 1))
}

/// The panel itself. Closed it is the size of the notch, reaching out to the
/// left when there's something to show; open it drops down to fit its content.
struct IslandView: View {
    @ObservedObject var model: AppModel
    /// Open or closed. Handed down, not read from the model, so that a view
    /// on its way out under Reduce Motion stays as it was while it fades.
    let expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    /// The panel's animation is switched off in Settings: everything simply happens.
    private var isOff: Bool { !model.animatesPanel }
    private var reduceMotion: Bool { !isOff && (systemReduceMotion || Motion.isReduced) }

    var body: some View {
        let ear = Layout.earWidth(for: model.headline)
        // With nothing to show, the closed panel is exactly the notch: no
        // flare either side, so that nothing of it can be seen.
        let flare = expanded ? Layout.expandedFlare : ear > 0 ? Layout.collapsedFlare : 0
        let corner = expanded ? Layout.expandedCorner : Layout.corner
        // Closed, the indicator sits to the left of the notch only. The right
        // of the notch is where the menu bar keeps its own controls, so the
        // panel's right edge stays tucked behind the hardware.
        let width = expanded ? Layout.expandedWidth : model.metrics.notchWidth + (ear > 0 ? ear - flare : 0)
        let shift = expanded || ear == 0 ? 0 : -(ear + flare) / 2
        // With nothing to show, the closed panel isn't drawn. Behind a real
        // notch that makes no difference. On a display without one, a notch
        // the size of the real thing is drawn with the indicator beside it,
        // and only while there's something for it to say.
        let shown = expanded || ear > 0 || model.isRetracting
        // With Reduce Motion on, or the animation off, a change of size simply happens.
        let resize: Animation? = reduceMotion || isOff ? nil : Motion.resize

        VStack(spacing: 0) {
            TopRow(model: model, expanded: expanded)
                .frame(height: model.metrics.notchHeight)
            if expanded {
                PanelContent(model: model, listing: model.listing)
                    .transition(contentTransition)
            }
        }
        .frame(width: width)
        .probed("width", width)
        .padding(.horizontal, flare)
        .background(Palette.surface)
        .clipShape(NotchShape(topRadius: flare, bottomRadius: corner))
        .shadow(color: .black.opacity(expanded ? 0.32 : 0), radius: 16, y: 8)
        // With nothing to say, the closed panel isn't drawn at all. It is
        // switched off outright, never faded: closing, it stays solid until it
        // has drawn all the way back into the notch and only then goes.
        .animation(reduceMotion ? Motion.reduced : nil) { island in
            island.opacity(shown ? 1 : 0).probed("opacity", shown ? 1 : 0)
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { model.islandSize = $0 }
        .offset(x: shift)
        .animation(resize, value: ear)
        .animation(resize, value: model.page)
        .animation(resize, value: model.sessions)
        .animation(resize, value: model.link)
    }

    /// Opened by the pointer, the content fades in just after the panel
    /// starts to move. Opened from the keyboard it is simply there, and the
    /// panel's edge uncovers it: a key press expects its answer at once.
    /// Closing, it doesn't fade either: it stays put and the panel's edge
    /// travels up over it, so it looks drawn back into the notch.
    private var contentTransition: AnyTransition {
        if reduceMotion || isOff { return .identity }
        if model.movedByKeyboard { return .asymmetric(insertion: .identity, removal: .hold) }
        return .asymmetric(insertion: .opacity.animation(Motion.easeOut(0.2).delay(0.06)), removal: .hold)
    }
}

/// Keeps a view on screen, unchanged, for as long as its removal takes.
private struct Hold: ViewModifier {
    func body(content: Content) -> some View { content }
}

private extension AnyTransition {
    static let hold = AnyTransition.modifier(active: Hold(), identity: Hold())
}

#if DEBUG
/// Records how a value moves on screen, sample by sample, so that an
/// animation can be checked without watching it. The samples are written out
/// with the rest of the debug report.
///
/// It's a geometry effect that changes nothing, because that is asked for its
/// value on every frame of an animation.
struct MotionProbe: GeometryEffect {
    private static let lock = NSLock()
    private static var samples: [String] = []
    private static var last: [String: Double] = [:]
    private static let started = Date()
    private static let isOn = ProcessInfo.processInfo.environment["NANANOTCH_DEBUG_DIR"] != nil

    var value: Double
    let name: String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        Self.note(name, value)
        return ProjectionTransform()
    }

    private static func note(_ name: String, _ value: Double) {
        guard isOn else { return }
        lock.lock()
        defer { lock.unlock() }
        guard samples.count < 6000, last[name] != value else { return }
        last[name] = value
        samples.append(String(format: "%@ %.3f %.3f", name, Date().timeIntervalSince(started), value))
    }

    /// Everything recorded since the last report.
    static func report() -> String {
        lock.lock()
        defer { lock.unlock() }
        defer { samples = [] }
        return samples.joined(separator: "\n") + "\n"
    }
}
#endif

extension View {
    /// In debug builds, records how `value` moves. Otherwise nothing.
    @ViewBuilder
    func probed(_ name: String, _ value: Double) -> some View {
        #if DEBUG
        modifier(MotionProbe(value: value, name: name))
        #else
        self
        #endif
    }
}

/// The strip level with the notch. Closed, it holds the small indicator to the
/// left of it. Open, a word on what's happening on the left and settings on the right.
struct TopRow: View {
    @ObservedObject var model: AppModel
    let expanded: Bool

    var body: some View {
        let flank = (Layout.expandedWidth - model.metrics.notchWidth) / 2
        HStack(spacing: 0) {
            leading
                .frame(width: expanded ? flank : Layout.earWidth(for: model.headline), alignment: expanded ? .leading : .center)
            Spacer(minLength: 0)
            if expanded {
                trailing
                    .frame(width: flank, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var leading: some View {
        HStack(spacing: expanded ? 10 : 4) {
            // One mark, open or closed, so that it travels with the panel
            // and doesn't fade out in one place and in at another.
            if let glyph = StatusGlyph(headline: model.headline) { glyph }
            if expanded {
                if let statusText {
                    Text(statusText)
                        .type(12, weight: 500)
                        .foregroundStyle(model.headline == .quiet ? Palette.muted : Palette.ink)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            } else {
                compactNote
                    .transition(.opacity)
            }
        }
        .fixedSize()
        // Open, the same line the text inside the rows starts on.
        .padding(.leading, expanded ? Layout.inset + Layout.rowPadding : 0)
    }

    private var trailing: some View {
        IconButton(
            systemName: model.page == .settings ? "xmark" : "gearshape",
            label: model.page == .settings ? "Close settings" : (updateWaiting ? "Settings, an update is available" : "Settings"),
            isActive: model.page == .settings,
            // A newer version is out: the dot says so until Settings is opened.
            hasBadge: updateWaiting && model.page != .settings
        ) {
            model.showSettings(model.page != .settings)
        }
        .padding(.trailing, Layout.inset + 2)
        .transition(.opacity)
    }

    private var updateWaiting: Bool {
        if case .available = model.update { return true }
        return false
    }

    /// A word on what's happening. A session waiting on a decision gets none:
    /// its row says so.
    private var statusText: String? {
        switch model.headline {
        case .quiet: return model.sessions.isEmpty ? "No sessions" : "All quiet"
        case .working: return "Working"
        case .unread: return "Finished"
        case .decision: return nil
        }
    }

    /// What goes beside the mark while closed: a clock while working. Set at
    /// 12 medium, the same as the status text that takes its place when the
    /// panel opens.
    @ViewBuilder
    private var compactNote: some View {
        switch model.headline {
        case .working(let since, _):
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(TimeText.compactClock(context.date.timeIntervalSince(since)))
                    .type(12, weight: 500, tabular: true)
                    .foregroundStyle(Palette.ink.opacity(0.8))
            }
        default:
            EmptyView()
        }
    }
}

/// Everything below the notch strip.
struct PanelContent: View {
    @ObservedObject var model: AppModel
    /// The list as it was when this was last drawn by its parent. While the
    /// panel closes nothing draws it again, so this stays as it was.
    let listing: Listing

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.page {
            case .overview:
                VStack(alignment: .leading, spacing: 6) {
                    SearchField(model: model, listing: listing)
                    SessionsSection(model: model, listing: listing)
                }
            case .settings:
                SettingsPage(model: model)
            }
        }
        .padding(.horizontal, Layout.inset)
        .padding(.top, 8)
        .padding(.bottom, Layout.inset)
        .frame(width: Layout.expandedWidth, alignment: .leading)
    }
}
