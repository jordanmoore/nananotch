import AppKit
import QuartzCore
import SwiftUI

/// The small mark that says what a session is doing.
struct StatusGlyph: View {
    enum Kind: Equatable {
        /// Stopped until you decide something.
        case decision
        /// Mid-turn.
        case working
        /// Finished, not yet looked at.
        case unread
        /// Finished and looked at.
        case read
        /// Open, nothing happening.
        case idle
        /// Not open: a session from the recent list.
        case recent
    }

    /// The side of the circle marks. The number that replaces a mark while
    /// the modifier is held is centred on the same spot, so one swaps for
    /// the other without anything appearing to move.
    static let dot: CGFloat = 9

    let kind: Kind

    init(_ kind: Kind) {
        self.kind = kind
    }

    init(session: Session) {
        switch session.phase {
        case .working: kind = .working
        case .needsApproval, .needsAnswer: kind = .decision
        case .finished: kind = session.seen ? .read : .unread
        case .idle: kind = .idle
        }
    }

    init?(headline: Headline) {
        switch headline {
        case .quiet: return nil
        case .working: kind = .working
        case .unread: kind = .unread
        case .decision: kind = .decision
        }
    }

    var body: some View {
        ZStack {
            switch kind {
            case .decision:
                // A small white block, the shape and colour of the button
                // that answers it.
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Palette.ink)
                    .frame(width: 11, height: 7)
                    .transition(.identity)
            case .working:
                WorkingWave().frame(width: 14, height: 10)
                    .transition(.identity)
            // The circles are SF Symbols, one family: filled for a finished
            // turn, outlined for idle, dashed for a session that isn't open.
            case .unread:
                // A banana, which the app is named for. The blue dot it
                // replaced is `symbol("circle.fill", Palette.finished)`.
                Text("🍌")
                    .font(.system(size: 12.5))
                    .fixedSize()
                    // It springs in when a turn finishes in front of you.
                    // Leaving, and every other mark, simply changes.
                    .transition(.asymmetric(insertion: .pop, removal: .identity))
            case .read:
                symbol("circle.fill", Palette.quietMark)
            case .idle:
                symbol("circle", Palette.quietMark)
            case .recent:
                symbol("circle.dashed", Palette.recentMark)
            }
        }
        .frame(width: 14, height: 14)
        // Only the moment a turn finishes is animated, and not at all with
        // Reduce Motion on or the panel's animation switched off.
        .animation(Motion.isReduced || Motion.isOff ? nil : Motion.pop, value: kind == .unread)
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            // A heavier weight keeps the outline and the dots from thinning
            // away at this size.
            .fontWeight(.bold)
            .foregroundStyle(color)
            .frame(width: Self.dot, height: Self.dot)
            .transition(.identity)
    }
}

/// A mark springing in: from under half size and clear, up past full size,
/// and settling. Driven by one number so that the spring's overshoot carries
/// straight into the size.
private struct Pop: ViewModifier, Animatable {
    /// 0 is not there yet; 1 is settled. A spring takes it a little past 1.
    var amount: Double

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(0.4 + 0.6 * amount)
            .opacity(min(1, max(0, amount * 2.5)))
            .probed("pop", amount)
    }
}

private extension AnyTransition {
    static let pop = AnyTransition.modifier(active: Pop(amount: 0), identity: Pop(amount: 1))
}

/// A small sine wave drifting slowly along: work in progress.
struct WorkingWave: View {
    /// One full cycle of the wave, and how far it swings either side of centre.
    static let period: CGFloat = 12
    static let amplitude: CGFloat = 2.6
    /// How far the peaks are rounded off. Zero is a true sine, whose peaks
    /// look pointed at this size under a line this thick; higher broadens
    /// them, and much past 1.2 the wave starts to square off.
    static let roundness: CGFloat = 0.95
    static let lineWidth: CGFloat = 1.6
    /// Seconds for the wave to travel one cycle. Slow: it marks time passing,
    /// it doesn't ask for anything.
    static let cycle: Double = 1.8
    /// How many times a second the wave moves on. The whole screen is put
    /// together again each time it does, for as long as Claude works, so it
    /// moves in small steps and not on every frame. At 15 a second each step
    /// is under half a point, less than a pixel, and falls on every fourth
    /// frame of a 60 Hz display and every eighth of a 120 Hz one. Zero moves
    /// it on every frame.
    static let stepsPerSecond: Double = 15

    var body: some View {
        if LayerGlyph.drawsStatically {
            SineWave(period: Self.period, amplitude: Self.amplitude)
                .stroke(Palette.wave, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round))
        } else {
            LayerGlyph(kind: .wave)
        }
    }
}

/// The wave standing still, for previews and for Reduce Motion.
private struct SineWave: Shape {
    let period: CGFloat
    let amplitude: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(LayerGlyph.sinePath(from: rect.minX + 1, to: rect.maxX - 1, midY: rect.midY, period: period, amplitude: amplitude))
    }
}

/// The mark that moves, drawn as a Core Animation layer.
///
/// It can run for as long as Claude does. Animated in SwiftUI, the app would
/// redraw it itself on every frame; as a layer the system's compositor moves
/// it and the app stays idle.
struct LayerGlyph: NSViewRepresentable {
    enum Kind: Equatable {
        case wave
    }

    /// A sine curve between two x positions, its peaks rounded off a little.
    /// The rounding eases the curve towards its extremes smoothly, so the
    /// line never kinks where it crosses the middle.
    static func sinePath(from start: CGFloat, to end: CGFloat, midY: CGFloat, period: CGFloat, amplitude: CGFloat) -> CGPath {
        let roundness = WorkingWave.roundness
        func height(at x: CGFloat) -> CGFloat {
            let sine = sin(x / period * 2 * .pi)
            return midY + amplitude * (roundness > 0 ? tanh(roundness * sine) / tanh(roundness) : sine)
        }
        let path = CGMutablePath()
        var x = start
        path.move(to: CGPoint(x: x, y: height(at: x)))
        while x < end {
            x = min(x + 0.25, end)
            path.addLine(to: CGPoint(x: x, y: height(at: x)))
        }
        return path
    }

    /// Where the wave sits at each step of one cycle: equal moves, the last
    /// of them one step short of a whole period, so it runs on into the first.
    static func driftOffsets(period: CGFloat, cycle: Double, stepsPerSecond: Double) -> [CGFloat] {
        let count = max(2, Int((cycle * stepsPerSecond).rounded()))
        return (0..<count).map { period * CGFloat($0) / CGFloat(count) }
    }

    /// The wave's drift along one period, over and over.
    static func drift(period: CGFloat, cycle: Double, stepsPerSecond: Double) -> CAPropertyAnimation {
        let animation: CAPropertyAnimation
        if stepsPerSecond > 0 {
            let offsets = driftOffsets(period: period, cycle: cycle, stepsPerSecond: stepsPerSecond)
            let stepped = CAKeyframeAnimation(keyPath: "transform.translation.x")
            stepped.values = offsets
            stepped.keyTimes = (0...offsets.count).map { NSNumber(value: Double($0) / Double(offsets.count)) }
            stepped.calculationMode = .discrete
            animation = stepped
        } else {
            let smooth = CABasicAnimation(keyPath: "transform.translation.x")
            smooth.fromValue = 0
            smooth.toValue = period
            animation = smooth
        }
        animation.duration = cycle
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// Set while rendering design previews, which can't draw layer-backed views.
    static var drawsStatically = false

    let kind: Kind

    func makeNSView(context: Context) -> GlyphView {
        GlyphView(kind: kind)
    }

    func updateNSView(_ view: GlyphView, context: Context) {
        view.kind = kind
    }

    final class GlyphView: NSView {
        var kind: Kind {
            didSet { if kind != oldValue { rebuild() } }
        }

        private var observer: NSObjectProtocol?

        init(kind: Kind) {
            self.kind = kind
            super.init(frame: .zero)
            wantsLayer = true
            // Turning Reduce Motion on or off takes effect straight away.
            observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild() }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        deinit {
            if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        }

        override func layout() {
            super.layout()
            rebuild()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Layers drop their animations when they leave a window.
            if window != nil { rebuild() }
        }

        private func rebuild() {
            guard let layer, bounds.width > 0 else { return }
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            layer.mask = nil
            let moves = !Motion.isReduced
            switch kind {
            case .wave: buildWave(in: layer, moves: moves)
            }
        }

        private func buildWave(in host: CALayer, moves: Bool) {
            let period = WorkingWave.period
            let wave = CAShapeLayer()
            wave.frame = bounds
            // Drawn a full cycle wider than the glyph on each side, so that
            // sliding it along by one cycle and starting again shows no join.
            wave.path = LayerGlyph.sinePath(from: -period, to: bounds.width + period, midY: bounds.midY,
                                            period: period, amplitude: WorkingWave.amplitude)
            wave.fillColor = nil
            wave.strokeColor = NSColor(Palette.wave).cgColor
            wave.lineWidth = WorkingWave.lineWidth
            wave.lineCap = .round
            wave.lineJoin = .round
            host.addSublayer(wave)

            // The ends fade out, so the wave appears to run through the glyph
            // rather than being cut off at its edges.
            let fade = CAGradientLayer()
            fade.frame = bounds
            fade.startPoint = CGPoint(x: 0, y: 0.5)
            fade.endPoint = CGPoint(x: 1, y: 0.5)
            fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            fade.locations = [0, 0.22, 0.78, 1]
            host.mask = fade

            guard moves else { return }
            let drift = LayerGlyph.drift(period: period, cycle: WorkingWave.cycle, stepsPerSecond: WorkingWave.stepsPerSecond)
            // Begun on the clock, not when the layer appears, so that every
            // wave on screen moves at the same instants.
            let cycleStart = (CACurrentMediaTime() / WorkingWave.cycle).rounded(.down) * WorkingWave.cycle
            drift.beginTime = wave.convertTime(cycleStart, from: nil)
            wave.add(drift, forKey: "drift")
        }
    }
}

/// The panel's buttons: white for the action that moves things on, dark for the other.
struct NotchButton: View {
    enum Kind { case primary, secondary }

    let title: String
    var kind: Kind = .secondary
    var fillsWidth = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .type(12, weight: 500)
                .lineLimit(1)
                .foregroundStyle(kind == .primary ? Color.black : Palette.ink)
                .padding(.horizontal, 12)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(background)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }

    private var background: Color {
        switch kind {
        case .primary: return Color.white.opacity(hovering ? 1 : 0.92)
        case .secondary: return Color.white.opacity(hovering ? 0.16 : 0.1)
        }
    }
}

/// Feedback on the press itself, not on release.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// The switch from the light and dark toggle on jordanm.co.uk, in this
/// panel's colours: a 25 × 15 track and an 11-point knob the colour of the
/// surface, which slides 10 points across. Off, the track is the site's grey
/// and the knob has a fine line round it. On, the track turns white, which
/// the site's doesn't: there the whole page changes to say so, and here
/// nothing else would.
struct NotchSwitch: View {
    @Binding var isOn: Bool
    var isEnabled = true

    @State private var hovering = false

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Capsule()
                .fill(isOn ? Palette.ink : Palette.switchTrack)
                // The site's border is the track's shade laid over itself;
                // under the pointer only the border lifts.
                .overlay(Capsule().strokeBorder(edge, lineWidth: 1))
                .frame(width: 25, height: 15)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(Palette.surface)
                        // Against the white track the line would only make the knob look smaller.
                        .overlay(Circle().strokeBorder(isOn ? Color.clear : Palette.switchKnobEdge, lineWidth: 1))
                        .frame(width: 11, height: 11)
                        .offset(x: isOn ? 12 : 2)
                }
                // With Reduce Motion on the knob changes sides without the slide.
                .animation(Motion.isReduced ? nil : Motion.switchSlide, value: isOn)
                .animation(Motion.hover, value: hovering)
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .opacity(isEnabled ? 1 : 0.35)
        .disabled(!isEnabled)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private var edge: Color {
        if isOn { return hovering ? Color.white : Palette.ink }
        return hovering ? Palette.switchTrackHover : Palette.switchTrack
    }
}

/// A keyboard shortcut set as keycaps: 16-point boxes holding 10-point medium
/// type, the treatment the site uses for shortcuts, in this panel's colours.
struct Keycaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .type(10, weight: 500)
                    .foregroundStyle(Palette.ink.opacity(0.8))
                    .padding(.horizontal, 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }
}

/// A small icon button for the strip beside the notch.
struct IconButton: View {
    let systemName: String
    let label: String
    var isActive = false
    /// A small white dot at the icon's shoulder: something behind this
    /// button is new.
    var hasBadge = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isActive || hovering ? Palette.ink : Palette.muted)
                .frame(width: 24, height: 24)
                .overlay(alignment: .topTrailing) {
                    if hasBadge {
                        Circle()
                            .fill(Palette.ink)
                            .frame(width: 5, height: 5)
                            .offset(x: -3, y: 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .accessibilityLabel(label)
    }
}

/// A section's label, set like the quiet status line beside the notch: 12
/// medium, muted. An optional note sits on the right.
struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .type(12, weight: 500)
                .foregroundStyle(Palette.muted)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, Layout.rowPadding)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}
