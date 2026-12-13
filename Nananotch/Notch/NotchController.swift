import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A borderless window that floats above the menu bar and never takes focus.
final class NotchPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // The window is larger than the panel it draws, and a window takes
        // clicks across its whole frame. It starts out letting everything
        // through; the controller turns that off only while the pointer is on
        // the open panel itself.
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
    }

    // Taking key status would pull typing away from whatever the person is working in.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A second, all-but-invisible window exactly over the hardware notch. The system tells
/// it the moment the pointer arrives, which doesn't depend on watching the
/// pointer everywhere else. Nothing can be clicked behind a notch, so it
/// costs nothing to have it there.
private final class NotchSensor: NSPanel {
    init(onPointer: @escaping () -> Void) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = SensorView(onPointer: onPointer)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private final class SensorView: NSView {
        let onPointer: () -> Void

        init(onPointer: @escaping () -> Void) {
            self.onPointer = onPointer
            super.init(frame: .zero)
            // A window with nothing drawn in it gets no pointer events, so
            // there has to be a fill. It's kept too faint to see: a solid one
            // shows its square corners past the notch's rounded ones, and
            // turns up as a black box in screenshots.
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.withAlphaComponent(0.02).cgColor
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { onPointer() }
        override func mouseMoved(with event: NSEvent) { onPointer() }
        override func mouseExited(with event: NSEvent) { onPointer() }
    }
}

/// A window whose only job is to hold the keyboard while the list is up, so
/// Tab, Return and typing land here and not in whatever app is in front.
/// Putting it away hands the keyboard straight back.
///
/// The panel itself never takes the keyboard: it's on screen all the time,
/// and this way it can't be left holding it.
final class KeyCatcher: NSPanel {
    /// Returns true when the key was dealt with.
    var onKeyDown: ((NSEvent) -> Bool)?
    /// A modifier key went down or came up.
    var onModifiers: ((NSEvent.ModifierFlags) -> Void)?
    /// The keyboard went elsewhere: a click in another window, or another app coming forward.
    var onLostKeyboard: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 4, height: 4), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // The system only hands the keyboard to a window it counts as really
        // there: one with something drawn in it that takes events. So this one
        // is solid black and sits behind the notch, where it can't be seen.
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            DebugLog.note("key down: code \(event.keyCode) repeat \(event.isARepeat)")
            if onKeyDown?(event) == true { return }
        case .flagsChanged:
            onModifiers?(event.modifierFlags)
        default:
            break
        }
        super.sendEvent(event)
    }

    // A key nothing handled would otherwise make the system beep.
    override func keyDown(with event: NSEvent) {}

    override func resignKey() {
        super.resignKey()
        onLostKeyboard?()
    }
}

/// Lets buttons respond to the first click even though the window is never key.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the window: keeps it on the notch, opens and closes the panel as the
/// pointer arrives and leaves, and runs the keyboard switcher.
@MainActor
final class NotchController {
    private let model: AppModel
    private let panel: NotchPanel
    private var sensor: NotchSensor?
    private var screen: NSScreen?
    private var monitors: [Any] = []
    private var pendingOpen: DispatchWorkItem?
    private var pendingClose: DispatchWorkItem?
    private var leaveCheck: Timer?

    private let hotKeys = HotKeyCenter()
    private let shortcut = Shortcut.switchSessions
    private var listKey: HotKeyCenter.Registration?
    private var escapeKey: HotKeyCenter.Registration?
    private let catcher = KeyCatcher()
    private var pendingNumbers: DispatchWorkItem?
    private var pointerNumbersWatch: Timer?
    private var modifierDownSince: Date?
    private var numberKeys: [HotKeyCenter.Registration] = []
    /// With the panel opened by the pointer, how long the modifier has to be
    /// held before the numbers appear and the number keys go live. Long
    /// enough that typing a character with the same modifier in another app,
    /// while the pointer happens to rest on the panel, goes where it was meant.
    private let pointerNumbersDelay: TimeInterval = 0.2
    /// How long the shortcut's modifier has to stay down after opening the
    /// list before the row numbers appear. Shorter and they'd flash up every
    /// time, in the moment before the shortcut is let go.
    private let numbersDelay: TimeInterval = 0.35
    /// True while the app itself is putting the key catcher away.
    private var releasingKeyboard = false
    /// Where the pointer was at the last key press, while the keyboard is
    /// driving the list. The pointer joins in once it has left this spot.
    private var pointerAnchor: CGPoint?
    /// The up and down arrows and slash, registered while the pointer is on the list.
    private var arrowKeys: [HotKeyCenter.Registration] = []
    /// The keyboard took the list over from the pointer with an arrow key.
    /// It still closes when the pointer leaves, as it would have before.
    private var keyboardFollowsPointer = false

    /// How long the pointer must rest on the notch before the panel opens.
    /// Long enough that crossing the menu bar doesn't trigger it.
    private let openDelay: TimeInterval = 0.09
    /// How long the pointer may be outside before the panel closes.
    private let closeDelay: TimeInterval = 0.22

    init(model: AppModel) {
        self.model = model
        panel = NotchPanel(size: Layout.windowSize)
        panel.contentView = FirstClickHostingView(rootView: NotchRootView(model: model))

        reposition()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) {
            monitors.append(local)
        }

        // Following the display in use: look again whenever another app comes
        // forward, the space changes, or a click may have moved the focus.
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followActiveDisplay() }
            }
        }
        if let clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                MainActor.assumeIsolated { self?.followActiveDisplay() }
            }
        }) {
            monitors.append(clicks)
        }
        model.followsActiveDisplayChanged = { [weak self] in
            MainActor.assumeIsolated { self?.reposition() }
        }

        model.closePanel = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.model.switcher != nil {
                    self.endSwitcher(open: false)
                } else {
                    self.setExpanded(false)
                }
            }
        }
        model.searchRequested = { [weak self] in
            MainActor.assumeIsolated { self?.beginSearch() }
        }
        catcher.onKeyDown = { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false }
        }
        catcher.onModifiers = { [weak self] flags in
            MainActor.assumeIsolated { self?.modifiersChanged(flags) }
        }
        catcher.onLostKeyboard = { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.releasingKeyboard else { return }
                DebugLog.note("keyboard went elsewhere")
                self.endSwitcher(open: false)
            }
        }
        model.switcherEnabledChanged = { [weak self] enabled in
            MainActor.assumeIsolated { self?.setSwitcherShortcuts(enabled: enabled) }
        }
        setSwitcherShortcuts(enabled: model.switcherEnabled)
    }

    // MARK: Placement

    /// The display the panel belongs on: the one in use when following it,
    /// else the one with the notch.
    private func chosenScreen() -> NSScreen? {
        if model.followsActiveDisplay, let active = NotchMetrics.activeScreen() { return active }
        if model.followsActiveDisplay, let screen, NSScreen.screens.contains(screen) { return screen }
        return NotchMetrics.preferredScreen()
    }

    /// The display in use may have changed: move there. Not while the panel
    /// is open, which would pull it out from under the pointer.
    private func followActiveDisplay() {
        guard model.followsActiveDisplay, !model.isExpanded, model.switcher == nil,
              let active = NotchMetrics.activeScreen(), active != screen else { return }
        reposition()
    }

    /// Centres the window on the notch, flush with the top of the screen.
    private func reposition() {
        guard let screen = chosenScreen() else { return }
        self.screen = screen
        model.metrics = NotchMetrics.measure(screen)
        let size = Layout.windowSize
        let origin = CGPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        placeSensor(on: screen)
    }

    private func placeSensor(on screen: NSScreen) {
        let metrics = model.metrics
        // Only over a real notch. On other displays that strip is live menu bar.
        guard metrics.hasPhysicalNotch else {
            sensor?.orderOut(nil)
            return
        }
        if sensor == nil {
            sensor = NotchSensor { [weak self] in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
        }
        let frame = NSRect(x: screen.frame.midX - metrics.notchWidth / 2, y: screen.frame.maxY - metrics.notchHeight,
                           width: metrics.notchWidth, height: metrics.notchHeight)
        sensor?.setFrame(frame, display: false)
        // Beneath the panel, so the open panel is what the pointer meets.
        sensor?.order(.below, relativeTo: panel.windowNumber)
    }

    /// The area that opens the panel: the notch, plus the indicator to its left when shown.
    private var hotZone: CGRect {
        guard let screen else { return .zero }
        let metrics = model.metrics
        let ear = Layout.earWidth(for: model.headline)
        // On a display without a notch, with nothing drawn to point at, the
        // pointer has to be pushed against the very top edge, in the middle,
        // the way a hidden menu bar is brought down. Anything lower would
        // open the panel every time a window's toolbar was reached for.
        if !metrics.hasPhysicalNotch, ear == 0 {
            return CGRect(x: screen.frame.midX - metrics.notchWidth / 2, y: screen.frame.maxY - 3, width: metrics.notchWidth, height: 5)
        }
        return CGRect(x: screen.frame.midX - metrics.notchWidth / 2 - ear, y: screen.frame.maxY - metrics.notchHeight,
                      width: metrics.notchWidth + ear, height: metrics.notchHeight + 2)
    }

    /// The panel as laid out on screen.
    private var panelRect: CGRect {
        guard let screen else { return .zero }
        let size = model.islandSize
        return CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                      width: size.width, height: size.height + 2)
    }

    /// The open panel with a margin, so a slight overshoot doesn't close it.
    private var openZone: CGRect {
        panelRect.insetBy(dx: -14, dy: -14)
    }

    /// Whether a click at this point should pass through the window to
    /// whatever is beneath: always, except on the open panel.
    private func passesClicksThrough(at point: CGPoint) -> Bool {
        !(model.isExpanded && panelRect.contains(point))
    }

    // MARK: Pointer

    private func pointerMoved() {
        let pointer = NSEvent.mouseLocation
        let passThrough = passesClicksThrough(at: pointer)
        if panel.ignoresMouseEvents != passThrough { panel.ignoresMouseEvents = passThrough }

        // While the keyboard is driving, the pointer neither opens nor closes
        // the panel. It can move the pick, but only once it has actually
        // moved: one that happens to be resting on the list shouldn't take
        // the pick away from the keys.
        guard model.switcher == nil else {
            if let anchor = pointerAnchor, hypot(pointer.x - anchor.x, pointer.y - anchor.y) > 3 {
                pointerAnchor = nil
                model.setPointerSelects(true)
            }
            if keyboardFollowsPointer {
                if openZone.contains(pointer) || hotZone.contains(pointer) {
                    pendingClose?.cancel()
                    pendingClose = nil
                } else if pendingClose == nil {
                    scheduleClose()
                }
            }
            return
        }

        // With the pointer on the list, the arrow keys are the notch's.
        setArrowKeys(live: model.isExpanded && model.page == .overview && listZone.contains(pointer))

        if model.isExpanded {
            if openZone.contains(pointer) || hotZone.contains(pointer) {
                pendingClose?.cancel()
                pendingClose = nil
            } else if pendingClose == nil {
                scheduleClose()
            }
        } else if hotZone.contains(pointer), NSEvent.pressedMouseButtons == 0 {
            if pendingOpen == nil { scheduleOpen() }
        } else {
            pendingOpen?.cancel()
            pendingOpen = nil
        }
    }

    /// A key was pressed: the pointer stops counting until it next moves.
    private func holdPointerOff() {
        pointerAnchor = NSEvent.mouseLocation
        model.setPointerSelects(false)
    }

    private func scheduleOpen() {
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingOpen = nil
                // Still resting on the notch, not just passing through?
                guard self.hotZone.contains(NSEvent.mouseLocation) else { return }
                self.setExpanded(true)
            }
        }
        pendingOpen = item
        DispatchQueue.main.asyncAfter(deadline: .now() + openDelay, execute: item)
    }

    private func scheduleClose() {
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingClose = nil
                let pointer = NSEvent.mouseLocation
                guard !self.openZone.contains(pointer), !self.hotZone.contains(pointer) else { return }
                if self.model.switcher != nil {
                    self.endSwitcher(open: false, byPointer: true)
                } else {
                    self.setExpanded(false)
                }
            }
        }
        pendingClose = item
        DispatchQueue.main.asyncAfter(deadline: .now() + closeDelay, execute: item)
    }

    /// - Parameter fromKeyboard: opened or closed by a key, which is over in a fraction of the time.
    private func setExpanded(_ expanded: Bool, fromKeyboard: Bool = false) {
        guard expanded != model.isExpanded else { return }
        // Switched off in Settings, nothing animates at all. That comes
        // before Reduce Motion, which would otherwise fade.
        let off = Motion.isOff
        let reduced = !off && Motion.isReduced
        let animation: Animation?
        let hold: TimeInterval
        if off {
            (animation, hold) = (nil, 0)
        } else if reduced {
            (animation, hold) = (Motion.reduced, 0)
        } else if fromKeyboard {
            (animation, hold) = (expanded ? Motion.keyboardOpen : Motion.keyboardClose, Motion.keyboardCloseHold)
        } else {
            (animation, hold) = (expanded ? Motion.open : Motion.close, Motion.closeHold)
        }
        model.movedByKeyboard = fromKeyboard
        // Closing, the panel stays drawn until it's back inside the notch.
        let retracts = !expanded && !reduced && !off
        model.isRetracting = retracts
        // Closing, this one animation moves everything that changes along
        // with it. Left to themselves, a session marked as read at the same
        // moment would bring in the slower resizing spring, and the panel
        // would be cut off before it had finished closing. Opening is left
        // alone: there the panel has to appear at full strength at once, and
        // that is one of the things this would switch off.
        var transaction = Transaction(animation: animation)
        transaction.disablesAnimations = !expanded || off
        withTransaction(transaction) {
            model.setExpanded(expanded)
        }
        if retracts {
            DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.model.isExpanded else { return }
                    self.model.isRetracting = false
                }
            }
        }
        panel.ignoresMouseEvents = passesClicksThrough(at: NSEvent.mouseLocation)

        leaveCheck?.invalidate()
        leaveCheck = nil
        if expanded {
            // Pointer events can stop arriving (a full-screen switch, a screen
            // lock), so the open panel also checks for itself whether the
            // pointer is still there.
            let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
            RunLoop.main.add(timer, forMode: .common)
            leaveCheck = timer
        }

        if expanded, model.switcher == nil {
            watchModifierForNumbers()
        } else {
            stopWatchingModifierForNumbers()
            setArrowKeys(live: false)
        }
    }

    // MARK: Arrow keys with the panel opened by the pointer

    /// The part of the open panel beneath the notch strip, where the rows are.
    private var listZone: CGRect {
        var zone = panelRect
        zone.size.height = max(zone.height - model.metrics.notchHeight, 0)
        return zone
    }

    /// Opened by the pointer, the notch doesn't hold the keyboard. While the
    /// pointer is on the list, though, the up and down arrows and slash
    /// are registered as shortcuts, so that reaching for them does what it
    /// looks like it should. They're the notch's only for as long as the
    /// pointer is there.
    private func setArrowKeys(live: Bool) {
        guard live == arrowKeys.isEmpty else { return }
        if live {
            arrowKeys = [(kVK_DownArrow, false), (kVK_UpArrow, true)].compactMap { code, reverse in
                hotKeys.register(Shortcut(keyCode: code, modifiers: 0)) { [weak self] in
                    MainActor.assumeIsolated { self?.arrowFromPointer(reverse: reverse) }
                }
            }
            // Slash too: it starts a search, as clicking the field does.
            let search = hotKeys.register(Shortcut(keyCode: kVK_ANSI_Slash, modifiers: 0)) { [weak self] in
                MainActor.assumeIsolated { self?.beginSearch() }
            }
            if let search { arrowKeys.append(search) }
        } else {
            for key in arrowKeys { hotKeys.unregister(key) }
            arrowKeys = []
        }
    }

    /// An arrow key with the pointer on the list: the keyboard takes over,
    /// moving on from the row the pointer is on. From here Return, Escape,
    /// Tab and typing all work as they do when the shortcut opened the list.
    private func arrowFromPointer(reverse: Bool) {
        guard model.isExpanded, model.switcher == nil else { return }
        setArrowKeys(live: false)
        stopWatchingModifierForNumbers()
        pendingClose?.cancel()
        pendingClose = nil
        model.beginSwitcherFromPointer(reverse: reverse)
        keyboardFollowsPointer = true
        takeKeyboard()
        holdPointerOff()
    }

    // MARK: Keyboard list

    private func setSwitcherShortcuts(enabled: Bool) {
        hotKeys.unregister(listKey)
        listKey = nil
        guard enabled else {
            endSwitcher(open: false)
            return
        }
        listKey = hotKeys.register(shortcut) { [weak self] in
            MainActor.assumeIsolated { self?.toggleList() }
        }
    }

    /// The shortcut was pressed: open the list, or close it if it's open.
    ///
    /// The list stays open once the shortcut is let go. Tab and the arrows
    /// move through it, Return opens the session picked, and Escape or the
    /// shortcut again closes it.
    private func toggleList() {
        guard model.switcher == nil else {
            DebugLog.note("shortcut pressed: closing")
            endSwitcher(open: false)
            return
        }
        DebugLog.note("shortcut pressed: opening")
        // The list opens on the display being worked on.
        if !model.isExpanded { followActiveDisplay() }
        // From here the keyboard is the notch's own, and it reads the number
        // keys directly.
        stopWatchingModifierForNumbers()
        model.stepSwitcher(reverse: false)

        pendingOpen?.cancel()
        pendingOpen = nil
        pendingClose?.cancel()
        pendingClose = nil

        // Escape is also registered with the shortcut's modifier, so it
        // closes the list whether or not that's still held.
        escapeKey = hotKeys.register(shortcut.with(keyCode: kVK_Escape)) { [weak self] in
            MainActor.assumeIsolated { self?.endSwitcher(open: false) }
        }
        takeKeyboard()
        holdPointerOff()
        setExpanded(true, fromKeyboard: true)
        showNumbersIfModifierStaysDown()
    }

    // MARK: Row numbers

    /// Whether the shortcut's modifier is physically down, asked of the
    /// system directly. An app in the background can't tell from its own events.
    private var modifierIsDown: Bool {
        CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
    }

    /// The list has just opened, usually with the modifier still down from
    /// the shortcut. If it's still down a moment later, that's a hold, and
    /// the numbers appear.
    private func showNumbersIfModifierStaysDown() {
        pendingNumbers?.cancel()
        guard modifierIsDown else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.model.switcher != nil, self.modifierIsDown else { return }
                self.model.setShowsRowNumbers(true)
            }
        }
        pendingNumbers = item
        DispatchQueue.main.asyncAfter(deadline: .now() + numbersDelay, execute: item)
    }

    /// The modifier pressed while the list is open shows the numbers at
    /// once; letting go hides them.
    private func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        guard model.switcher != nil else { return }
        pendingNumbers?.cancel()
        pendingNumbers = nil
        model.setShowsRowNumbers(flags.contains(.option))
    }

    // MARK: Row numbers with the panel opened by the pointer

    /// Opened by the pointer, the notch doesn't hold the keyboard, so it can't
    /// see the modifier go down or the number keys pressed. Instead it asks
    /// the system a few times a second whether the modifier is held, and
    /// while the numbers are showing it registers the number keys as
    /// shortcuts. They are live exactly as long as the numbers are visible.
    private func watchModifierForNumbers() {
        stopWatchingModifierForNumbers()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkModifierForNumbers() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerNumbersWatch = timer
    }

    private func checkModifierForNumbers() {
        guard model.isExpanded, model.switcher == nil else { return }
        guard modifierIsDown else {
            modifierDownSince = nil
            setNumberKeys(live: false)
            return
        }
        let since = modifierDownSince ?? Date()
        modifierDownSince = since
        if Date().timeIntervalSince(since) >= pointerNumbersDelay { setNumberKeys(live: true) }
    }

    private func stopWatchingModifierForNumbers() {
        pointerNumbersWatch?.invalidate()
        pointerNumbersWatch = nil
        modifierDownSince = nil
        setNumberKeys(live: false)
    }

    private func setNumberKeys(live: Bool) {
        guard live == numberKeys.isEmpty else { return }
        if live {
            let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            numberKeys = digits.enumerated().compactMap { index, code in
                hotKeys.register(shortcut.with(keyCode: code)) { [weak self] in
                    MainActor.assumeIsolated { self?.jumpFromPointer(toRow: index + 1) }
                }
            }
            model.setShowsRowNumbers(true)
        } else {
            for key in numberKeys { hotKeys.unregister(key) }
            numberKeys = []
            model.setShowsRowNumbers(false)
        }
    }

    private func jumpFromPointer(toRow number: Int) {
        let rows = model.visibleSessions
        guard model.switcher == nil, number <= rows.count else { return }
        model.open(rows[number - 1])
    }

    /// - Parameter byPointer: closed because the pointer left, which moves at the pointer's pace.
    private func endSwitcher(open: Bool, byPointer: Bool = false) {
        guard model.switcher != nil else { return }
        keyboardFollowsPointer = false
        hotKeys.unregister(escapeKey)
        escapeKey = nil
        pendingNumbers?.cancel()
        pendingNumbers = nil

        let chosen = model.endSwitcher(commit: open)
        DebugLog.note("list closed: \(open ? "picked \(chosen == nil ? "nothing" : "a session")" : "backed out")")
        releaseKeyboard()
        setExpanded(false, fromKeyboard: !byPointer)
        if let chosen { model.open(chosen) }
    }

    /// The search field was clicked: start a search with nothing typed.
    private func beginSearch() {
        guard model.switcher?.isSearching != true else { return }
        let starting = model.switcher == nil
        stopWatchingModifierForNumbers()
        model.beginSearch()
        holdPointerOff()
        if starting { takeKeyboard() }
        setExpanded(true, fromKeyboard: true)
    }

    private func takeKeyboard() {
        // From here every key comes to the notch directly.
        setArrowKeys(live: false)
        if let screen {
            let metrics = model.metrics
            // Behind the notch where there is one; otherwise a speck at the
            // very top of the screen, under the panel.
            let size = metrics.hasPhysicalNotch ? CGSize(width: metrics.notchWidth - 16, height: metrics.notchHeight - 8) : CGSize(width: 4, height: 2)
            catcher.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                                    width: size.width, height: size.height), display: true)
        }
        catcher.makeKeyAndOrderFront(nil)
        DebugLog.note("took the keyboard: \(catcher.isKeyWindow)")
    }

    private func releaseKeyboard() {
        releasingKeyboard = true
        catcher.orderOut(nil)
        releasingKeyboard = false
    }

    /// A key pressed while the notch holds the keyboard.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let switcher = model.switcher else { return false }
        holdPointerOff()
        let flags = event.modifierFlags
        switch Int(event.keyCode) {
        case kVK_Escape:
            endSwitcher(open: false)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // On a row with a prompt, Return gives the answer picked. The
            // list then goes on to the next prompt waiting, or closes.
            // Anywhere else it opens the session.
            if model.giveAnswer() {
                if !model.selectNextPrompt() { endSwitcher(open: false) }
            } else {
                endSwitcher(open: true)
            }
        case kVK_Space where !switcher.hasQuery:
            // Straight to the session that most needs you, or the most
            // recent one. With something typed, Space is just a space.
            if model.selectSpaceTarget() { endSwitcher(open: true) }
        case kVK_Tab:
            // On a row with a prompt, Tab goes round its answers. Anywhere
            // else it moves down the rows.
            if !model.cycleAnswer(reverse: flags.contains(.shift)) {
                model.stepSwitcher(reverse: flags.contains(.shift))
            }
        case kVK_DownArrow:
            model.stepSwitcher(reverse: false)
        case kVK_UpArrow:
            model.stepSwitcher(reverse: true)
        case kVK_Delete:
            if switcher.isSearching { model.deleteInSwitcher(all: flags.contains(.command)) }
        default:
            // Slash puts the cursor in the search field. Once it's there,
            // it's a character like any other.
            if !switcher.isSearching, event.charactersIgnoringModifiers == "/" {
                beginSearch()
            } else if flags.contains(.option), let number = Int(event.charactersIgnoringModifiers ?? ""), number >= 1 {
                // The modifier with a number jumps straight to that row.
                if model.selectRow(numbered: number) { endSwitcher(open: true) }
            } else if flags.contains(.command) {
                // Paste is the one Command shortcut that means something here.
                if event.charactersIgnoringModifiers?.lowercased() == "v", let pasted = NSPasteboard.general.string(forType: .string) {
                    type(pasted.components(separatedBy: .newlines).first ?? "")
                }
            } else if let text = Self.typedText(in: event) {
                type(text)
            }
        }
        return true
    }

    private func type(_ text: String) {
        guard !text.isEmpty else { return }
        let wasSearching = model.switcher?.isSearching == true
        // Someone typing a search has settled on the keyboard: the list no
        // longer closes just because the pointer wanders off.
        keyboardFollowsPointer = false
        model.typeInSwitcher(text)
        if !wasSearching, model.switcher?.isSearching == true { DebugLog.note("search began") }
    }

    /// The character a key stands for, read by its place on the keyboard so
    /// that it's the same with the shortcut's modifier still held as without.
    private static func typedText(in event: NSEvent) -> String? {
        guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty else { return nil }
        let printable = characters.unicodeScalars.allSatisfy { scalar in
            // Arrow and function keys arrive as private-use characters.
            !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
        }
        return printable ? characters : nil
    }

    #if DEBUG
    /// Sends keys through the key catcher as if typed. Return, Tab, Escape
    /// and Delete are written as \n, \t, \u{1B} and \u{7F}.
    func debugType(_ text: String) {
        if model.switcher == nil { toggleList() }
        for character in text {
            let (code, characters): (Int, String)
            switch character {
            case "\n": (code, characters) = (kVK_Return, "\r")
            case "\t": (code, characters) = (kVK_Tab, "\t")
            case "\u{1B}": (code, characters) = (kVK_Escape, "\u{1B}")
            case "\u{7F}": (code, characters) = (kVK_Delete, "\u{7F}")
            default: (code, characters) = (kVK_ANSI_A, String(character))
            }
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: catcher.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)) else { continue }
            catcher.sendEvent(event)
        }
    }

    /// Drives the switcher without the keyboard: "next", "previous", "commit", "cancel".
    func debugSwitcher(_ command: String) {
        switch command {
        case "next", "previous":
            if model.switcher == nil { toggleList() } else { model.stepSwitcher(reverse: command == "previous") }
        case "commit": endSwitcher(open: true)
        default: endSwitcher(open: false)
        }
    }

    /// Opens or closes the panel without the pointer, for checking it by hand.
    func debugSetExpanded(_ expanded: Bool, fromKeyboard: Bool = false) {
        setExpanded(expanded, fromKeyboard: fromKeyboard)
        if expanded {
            leaveCheck?.invalidate()
            leaveCheck = nil
        }
    }

    /// Draws the window's current contents into a PNG.
    func debugCapture(to url: URL) {
        guard let view = panel.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }

    var debugDescription: String {
        // Which window a click would land on: once on the panel, once on an
        // empty corner of the window well away from it.
        let onPanel = CGPoint(x: panel.frame.midX, y: panel.frame.maxY - model.metrics.notchHeight - 20)
        let offPanel = CGPoint(x: panel.frame.minX + 12, y: panel.frame.minY + 12)
        let owners = model.sessions.map { session in
            "\(session.displayTitle) → \(session.pid.flatMap { ProcessTree.owningApplication(of: $0)?.localizedName } ?? "no app found") on \(session.pid.flatMap { ProcessTree.tty(of: $0) } ?? "no terminal")"
        }
        let onNotch = CGPoint(x: panel.frame.midX, y: panel.frame.maxY - model.metrics.notchHeight / 2)
        let sensorHit = sensor.map { NSWindow.windowNumber(at: onNotch, belowWindowWithWindowNumber: 0) == $0.windowNumber } ?? false
        let selected = model.switcher?.selectedID.flatMap { id in model.sessions.first { $0.id == id }?.displayTitle } ?? (model.switcher?.selectedID != nil ? "a recent session" : nil)
        let listed = model.listedSessions.map { item -> String in
            switch item {
            case .open(let session): return "open:" + session.displayTitle
            case .recent(let recent): return "recent:" + recent.title
            }
        }
        let picked = model.switcher?.selectedID.flatMap { id in model.listedSessions.firstIndex { $0.id == id } }
        return "holdsKeyboard \(catcher.isKeyWindow) query \(model.switcher?.query.map { "\"\($0)\"" } ?? "none") indexed \(model.recentSessions.count) "
            + "listedCount \(listed.count) pickedRow \(picked.map(String.init) ?? "-") listed \(listed.prefix(3)) "
            + "shortcutsRegistered \(listKey != nil) switching \(model.switcher != nil) selected \(selected ?? "-") "
            + "links \(model.sessions.map { $0.hostSessionID.flatMap { SessionLink.desktopURL(hostSessionID: $0)?.absoluteString } ?? "app only" }) "
            + "owners \(owners) sensor \(sensor?.frame ?? .zero) sensorVisible \(sensor?.isVisible ?? false) sensorGetsPointer \(sensorHit) window \(panel.frame) level \(panel.level.rawValue) visible \(panel.isVisible) ignoresMouse \(panel.ignoresMouseEvents) "
            + "hotZone \(hotZone) panelRect \(panelRect) metrics \(model.metrics) "
            + "passesThroughOnPanel \(passesClicksThrough(at: onPanel)) passesThroughOffPanel \(passesClicksThrough(at: offPanel))"
    }
    #endif
}
