import AppKit
import CoreText
import SwiftUI

/// The panel's type.
enum Typo {
    enum Face {
        /// Inter, bundled with the app.
        case inter
        /// San Francisco, the system font.
        case system
    }

    /// Which typeface the panel is set in. One line to change, to compare the two.
    static let face: Face = .inter

    /// The row pairing in this panel: 13 over 11, both regular, each a size
    /// under the usual 14 and 12.
    static let rowTitleSize: CGFloat = 12
    static let rowTitleWeight: CGFloat = 500
    static let rowDetailSize: CGFloat = 11
    static let rowDetailWeight: CGFloat = 400

    private static let family = "Inter Variable"
    private static let weightAxis = 0x7767_6874 // 'wght'
    private static let opticalSizeAxis = 0x6F70_737A // 'opsz'
    private static var cache: [String: CTFont] = [:]
    private static var interIsAvailable = false

    /// Makes the bundled font available to this process. Call once at launch.
    static func registerFonts() {
        guard face == .inter else { return }
        if let url = Bundle.main.url(forResource: "InterVariable", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        let probe = CTFontCreateWithName(family as CFString, 14, nil)
        interIsAvailable = (CTFontCopyFamilyName(probe) as String) == family
    }

    private static var usesInter: Bool { face == .inter && interIsAvailable }

    /// Weights are given as numbers: 400 regular, 500 medium, 600 semibold.
    static func font(_ size: CGFloat, weight: CGFloat = 400, tabular: Bool = false) -> Font {
        guard usesInter else {
            let font = Font.system(size: size, weight: weight >= 600 ? .semibold : weight >= 500 ? .medium : .regular)
            return tabular ? font.monospacedDigit() : font
        }
        let key = "\(size)-\(weight)-\(tabular)"
        if let cached = cache[key] { return Font(cached) }
        var attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family,
            kCTFontVariationAttribute: [
                weightAxis: weight,
                // Inter draws small sizes sturdier and large sizes finer along this axis.
                opticalSizeAxis: min(max(size, 14), 32),
            ],
        ]
        if tabular {
            // Figures that tick over keep their width, so nothing beside them shifts.
            attributes[kCTFontFeatureSettingsAttribute] = [
                [kCTFontOpenTypeFeatureTag: "tnum", kCTFontOpenTypeFeatureValue: 1],
            ]
        }
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
        cache[key] = font
        return Font(font)
    }
}

extension View {
    /// Sets the panel's font at a size and weight. Letters are spaced as the
    /// typeface spaces them; nothing is added or taken away.
    func type(_ size: CGFloat, weight: CGFloat = 400, tabular: Bool = false) -> some View {
        font(Typo.font(size, weight: weight, tabular: tabular))
    }

    /// The first line of a row: a session's title, a setting's name.
    func rowTitle() -> some View {
        type(Typo.rowTitleSize, weight: Typo.rowTitleWeight)
    }

    /// The quiet line beneath or beside it: what a session is doing, how long ago.
    func rowDetail(tabular: Bool = false) -> some View {
        type(Typo.rowDetailSize, weight: Typo.rowDetailWeight, tabular: tabular)
    }
}

/// The colours of the panel. It hangs from a black notch, so the surface is
/// pure black and everything else is white at a few fixed strengths.
enum Palette {
    static let surface = Color.black
    static let ink = Color.white.opacity(0.92)
    /// The quiet layer for secondary lines: 40%.
    static let muted = Color.white.opacity(0.4)
    /// Muted text one step up, for hover.
    static let mutedHover = Color.white.opacity(0.5)
    /// The line under a row's title, and the time at its end. Kept apart from
    /// the muted layer so the two can be tuned separately.
    static let detail = Color.white.opacity(0.38)
    static let detailHover = Color.white.opacity(0.48)
    /// The fill behind a block set apart from its row, such as a command awaiting approval.
    static let tile = Color.white.opacity(0.07)
    /// The fill behind a row under the pointer.
    static let rowHover = Color.white.opacity(0.07)
    /// The row the keyboard switcher has picked out.
    static let selection = Color.white.opacity(0.1)
    /// Marks for sessions with nothing to report: idle, already looked at, or not open.
    static let quietMark = Color.white.opacity(0.4)
    /// The dashed circle on a session that isn't open. Broken into dashes it
    /// has less to it than the solid outline, so it's set a little stronger
    /// to look the same strength on screen.
    static let recentMark = Color.white.opacity(0.5)
    /// The wave that drifts along while a session works: #FFD60A, the
    /// system's yellow as it appears on dark surfaces, which is also the
    /// yellow of the lit side of the banana that takes the wave's place when
    /// the work is done.
    static let wave = Color(red: 0xFF / 255, green: 0xD6 / 255, blue: 0x0A / 255)
    /// The system's blue as it appears on dark surfaces, #0A84FF: the dot for
    /// a turn that has finished and hasn't been looked at, the way the Mac
    /// marks anything unread.
    static let finished = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    /// The outline of the search field: a hairline, a little stronger on
    /// hover and stronger again while typing.
    static let hairline = Color.white.opacity(0.24)
    /// The switch, as on jordanm.co.uk: a track at 14% of the ink with a ring
    /// of the same again, 19% under the pointer, and a 25% line round the knob.
    static let switchTrack = Palette.ink.opacity(0.14)
    static let switchTrackHover = Palette.ink.opacity(0.19)
    static let switchKnobEdge = Palette.ink.opacity(0.25)
    static let hairlineHover = Color.white.opacity(0.3)
    static let hairlineActive = Color.white.opacity(0.38)
    /// The orange used when something has gone wrong, such as a setting that
    /// couldn't be changed: #F76622, which the wave was before it turned yellow.
    static let attention = Color(red: 0xF7 / 255, green: 0x66 / 255, blue: 0x22 / 255)
}

/// The project's motion values.
enum Motion {
    /// The ease-out for anything that arrives, leaves or answers: away at
    /// once and soft at the end. Stronger than the system's own.
    static func easeOut(_ duration: TimeInterval) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }

    /// The standard curve for hover and other small state changes. Too short
    /// for the stronger curve to show.
    static let hover = Animation.easeOut(duration: 0.09)
    /// Pressing responds at once and faster than hover.
    static let press = Animation.easeOut(duration: 0.1)
    /// The panel dropping out of the notch. A little overshoot, because it
    /// answers the pointer arriving.
    static let open = Animation.spring(response: 0.4, dampingFraction: 0.8)
    /// The same, opened from the keyboard: over almost as it starts, and no
    /// overshoot. A key press expects its answer at once.
    static let keyboardOpen = Motion.easeOut(0.12)
    static let keyboardClose = Motion.easeOut(0.1)
    /// Drawing back into the notch: away the moment it starts, settling as
    /// it arrives.
    static let close = Motion.easeOut(0.18)
    /// How long the panel is kept drawn while it closes. A little over the
    /// animation, so it's never cut off short.
    static let closeHold: TimeInterval = 0.2
    static let keyboardCloseHold: TimeInterval = 0.12
    /// The panel changing size while open.
    static let resize = Animation.spring(response: 0.36, dampingFraction: 0.92)
    /// With Reduce Motion on, nothing moves: sizes change at once and the
    /// panel cross-fades.
    static let reduced = Animation.easeInOut(duration: 0.15)

    /// A finished turn's mark springing in: quick, with a real bounce. It
    /// happens only now and then, and it's a small celebration.
    static let pop = Animation.spring(response: 0.34, dampingFraction: 0.5)

    /// The switch's knob crossing its track: the site's `0.2s ease`.
    static let switchSlide = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.2)

    static let animatesPanelKey = "animatesPanel"

    /// The panel's animation has been switched off in Settings: it opens,
    /// closes and changes size at once, with no movement and no fade.
    static var isOff: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: animatesPanelKey) != nil && !defaults.bool(forKey: animatesPanelKey)
    }

    /// Whether movement is swapped for fades: the system's Reduce Motion
    /// setting. Debug builds can force it on to check that path.
    static var isReduced: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["NANANOTCH_REDUCE_MOTION"] != nil { return true }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Fixed measurements of the panel.
enum Layout {
    static let expandedWidth: CGFloat = 400
    /// How far the closed panel reaches out to the left of the notch: room for
    /// the mark, and the clock or count that goes with it.
    static func earWidth(for headline: Headline) -> CGFloat {
        switch headline {
        case .quiet: return 0
        case .unread, .decision: return 30
        case .working: return 68
        }
    }
    /// Radius of the outward curve where the panel meets the screen edge.
    static let collapsedFlare: CGFloat = 6
    static let expandedFlare: CGFloat = 10
    /// Radius of the closed panel's bottom corners: the notch's own.
    static let corner: CGFloat = 10
    /// Radius of the open panel's bottom corners.
    static let expandedCorner: CGFloat = 16
    /// The gap between the panel's edge and the row highlights inside it.
    static let inset: CGFloat = 10
    /// Padding inside each row. With the inset it puts every text edge 20
    /// points in, on one line with the status text beside the notch.
    static let rowPadding: CGFloat = 10
    /// Corner radius of a row's highlight and of the search field: the open
    /// panel's corner less the gap between them, so the two curves sit
    /// concentric.
    static let rowCorner: CGFloat = 6
    /// The window is this much larger than the panel can get, leaving room for its shadow.
    static let windowSize = CGSize(width: 520, height: 800)
}
