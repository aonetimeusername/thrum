import AppKit
import ApplicationServices
import QuartzCore

// Every effect keeps plain copies of its settings (set from the main thread by AppModel)
// and only asks HapticEngine for pulses. The engine decides whether a pulse can be felt.

/// When the system itself last moved the pointer or scrolled with fingers on the pad.
/// Gestures use it as a veto: a resting thumb plus a moving finger looks like a pinch to geometry alone.
final class InputActivity {
    static let shared = InputActivity()
    private let lock = NSLock()
    // The last three event times of each kind: "busy" means a steady stream, not one stray event
    // (macOS sends a scroll "may begin" the moment two fingers land, also at the start of a pinch).
    private var pointer = [Double](repeating: -10, count: 3)
    private var scroll = [Double](repeating: -10, count: 3)
    private var pointerIndex = 0, scrollIndex = 0

    func pointerMoved(at time: Double = CACurrentMediaTime()) {
        lock.lock(); pointer[pointerIndex % 3] = time; pointerIndex += 1; lock.unlock()
    }

    func fingerScrolled(at time: Double = CACurrentMediaTime()) {
        lock.lock(); scroll[scrollIndex % 3] = time; scrollIndex += 1; lock.unlock()
    }

    func scrolling(at now: Double, within window: Double = 0.1) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return scroll.allSatisfy { now - $0 < window }
    }

    func busy(at now: Double, within window: Double = 0.1) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pointer.allSatisfy { now - $0 < window } || scroll.allSatisfy { now - $0 < window }
    }
}

/// Ratchet while scrolling: one tick per `step` points of content movement.
final class ScrollEffect {
    var enabled = true
    var step = 50.0
    var strength = 0.8
    /// Go quiet when the page doesn't move any more (its end, or nothing to scroll) and knock once.
    /// Needs Accessibility access; without it scrolling ticks as before.
    var stopAtEnd = true
    let probe = ScrollMotionProbe()
    private(set) var ticks = 0, silenced = 0, endKnocks = 0
    private var accumulated = 0.0
    private var knockedThisGesture = false
    private var gestureTicks = 0, gestureQuiet = 0
    private var lastNoted = 0.0

    init() {
        probe.onStuck = { [weak self] in
            DispatchQueue.main.async { self?.reachedEnd() }
        }
    }

    func handle(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        let momentum = !event.momentumPhase.isEmpty
        let delta = max(abs(Double(event.scrollingDeltaY)), abs(Double(event.scrollingDeltaX)))
        let fingers = !momentum && delta > 0 && (event.phase.contains(.began) || event.phase.contains(.changed))
        if fingers { InputActivity.shared.fingerScrolled() }
        guard enabled else { return }
        let point = event.cgEvent?.location ?? CGEvent(source: nil)?.location ?? .zero
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            accumulated = 0
            knockedThisGesture = false
            if stopAtEnd && event.phase.contains(.began) {
                noteGesture()
                probe.logLooks = UserDefaults.standard.bool(forKey: "scrollDebug")
                probe.began(at: point)
            }
        }
        // Momentum counts too: a flick is a fifth of a second of fingers and then a second of glide,
        // and the end of the page usually arrives during the glide.
        let gliding = momentum && delta > 0
        if stopAtEnd && (fingers || gliding) {
            probe.scrolled(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY), at: point)
        }
        // Fingers lifted or the glide ran out: read where the page ends while it rests, for the next push.
        if stopAtEnd && (event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended)) {
            probe.prefetchEnds(at: point)
        }
        accumulated += delta
        guard accumulated >= step else { return }
        accumulated = accumulated.truncatingRemainder(dividingBy: step)
        if stopAtEnd && probe.holdTicks() {
            silenced += 1
            gestureQuiet += 1
            return
        }
        if stopAtEnd && probe.current == .stuck {
            silenced += 1
            gestureQuiet += 1
            return
        }
        ticks += 1
        gestureTicks += 1
        HapticEngine.shared.play(.tick, strength: momentum ? strength * 0.7 : strength)
    }

    /// Long gestures go to the log with what the page-end check made of them, so a report like
    /// "it keeps ticking at the end" can be traced to an app. At most one line every 3 seconds.
    private func noteGesture() {
        let notes = probe.takeGestureNotes()
        defer { gestureTicks = 0; gestureQuiet = 0 }
        let now = CACurrentMediaTime()
        guard gestureTicks + gestureQuiet >= 20, now - lastNoted >= 3 else { return }
        lastNoted = now
        Log.write("scroll gesture: ticks \(gestureTicks), quiet \(gestureQuiet) | \(notes)")
    }

    /// The page stopped following the fingers: one knock per push, like hitting a wall.
    private func reachedEnd() {
        guard enabled, stopAtEnd, !knockedThisGesture else { return }
        knockedThisGesture = true
        endKnocks += 1
        HapticEngine.shared.play(.knock, strength: strength * 1.1)
    }
}

/// Pinch and rotate detents and the "it switched" thump for three/four-finger swipes.
/// Works from raw finger positions, so it does not depend on the app under the cursor.
/// The system's own reading of the hand has a veto: if it is moving the pointer or scrolling
/// right now, the fingers are pointing/scrolling (often with a resting thumb), not pinching or swiping.
final class GestureEffect {
    var tapEnabled = false
    var tapStrength = 0.9
    private(set) var tapTicks = 0
    private var tapStart: Double?
    private var tapOrigins: [Int32: CGPoint] = [:]
    private var sawTapPair = false
    private var tapCancelled = false
    var zoomEnabled = true
    var zoomStrength = 0.9
    var swipeEnabled = true
    var swipeStrength = 1.0
    var zoomStep = 0.12          // one tick per 12% of pinch
    var rotateStepDegrees = 15.0 // one tick per 15 degrees
    var swipeDistanceMM = 22.0   // detent distance for 3+ finger swipes
    var activity = InputActivity.shared

    /// Counters (stats line, --selftest).
    private(set) var zoomTicks = 0, rotateTicks = 0, swipeTicks = 0, wallKnocks = 0, vetoed = 0
    /// What macOS does with a swipe of n fingers (horizontal or not), and where the current desktop is.
    /// Replaced in tests.
    var meaning: (Int, Bool) -> Desktops.Swipe = { fingers, horizontal in
        Desktops.meaning(fingers: fingers, horizontal: horizontal, settings: Desktops.settings())
    }
    var desktopPosition: () -> (index: Int, count: Int)? = { Desktops.position() }

    private enum PairState { case undecided, scroll, gesture }
    private var pair: (Int32, Int32)?
    private var startDistance = 0.0, startCentroid = CGPoint.zero
    private var lastAngle = 0.0, turned = 0.0
    private var pairState = PairState.undecided
    private var zoomLocked = false, rotateLocked = false
    private var zoomRef = 0.0, rotateRef = 0.0
    private var zoomIndex = 0, rotateIndex = 0
    private var heldThisPair = false

    private var swipeActive = false, swipeFired = false
    private var swipeStart = CGPoint.zero
    private var swipeStarts: [Int32: CGPoint] = [:]
    private var lastMultiFinger = 0.0

    func process(_ fingers: [Finger], now: Double, surface: CGSize, play: Bool = true) {
        processTap(fingers, now: now, surface: surface, play: play)
        processPair(fingers, now: now, surface: surface, play: play)
        processSwipe(fingers, now: now, surface: surface, play: play)
    }

    private func point(_ f: Finger, _ surface: CGSize) -> CGPoint {
        CGPoint(x: Double(f.x) * surface.width, y: Double(f.y) * surface.height)
    }

    private func processTap(_ fingers: [Finger], now: Double, surface: CGSize, play: Bool) {
        if fingers.isEmpty {
            if tapEnabled, !tapCancelled, sawTapPair, let start = tapStart, now - start <= 0.22 {
                tapTicks += 1
                if play { HapticEngine.shared.play(.tap, strength: tapStrength) }
            }
            tapStart = nil
            tapOrigins.removeAll(keepingCapacity: true)
            sawTapPair = false
            tapCancelled = false
            return
        }
        guard !tapCancelled else { return }
        let start = tapStart ?? now
        tapStart = start
        guard tapEnabled, now - start <= 0.22, fingers.count <= 2 else {
            tapCancelled = true
            return
        }
        for finger in fingers {
            let position = point(finger, surface)
            let origin = tapOrigins[finger.id, default: position]
            tapOrigins[finger.id] = origin
            if tapOrigins.count > 2 || hypot(position.x - origin.x, position.y - origin.y) > 2 ||
                finger.pressure >= PressureEffect.defaultClick {
                tapCancelled = true
                return
            }
        }
        if fingers.count == 2 { sawTapPair = true }
    }

    private func processPair(_ fingers: [Finger], now: Double, surface: CGSize, play: Bool) {
        guard zoomEnabled, fingers.count == 2 else { pair = nil; return }
        let sorted = fingers.sorted { $0.id < $1.id }
        let a = point(sorted[0], surface), b = point(sorted[1], surface)
        let ids = (sorted[0].id, sorted[1].id)
        let distance = hypot(b.x - a.x, b.y - a.y)
        let angle = atan2(b.y - a.y, b.x - a.x)
        let centroid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)

        if pair == nil || pair! != ids {
            pair = ids
            startDistance = max(distance, 1)
            startCentroid = centroid
            lastAngle = angle
            turned = 0
            pairState = .undecided
            heldThisPair = false
            zoomLocked = false; rotateLocked = false
            zoomIndex = 0; rotateIndex = 0
            return
        }
        var delta = angle - lastAngle
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        turned += delta
        lastAngle = angle
        let zoom = log(max(distance, 1) / startDistance)
        let degrees = turned * 180 / .pi
        let travel = hypot(centroid.x - startCentroid.x, centroid.y - startCentroid.y)
        let busy = activity.busy(at: now)

        if pairState == .undecided {
            if abs(zoom) > log(1.08) || abs(degrees) > 10 {
                pairState = .gesture
            } else if travel > 8 {
                pairState = .scroll   // two-finger scroll: leave it to ScrollEffect
            }
        }
        guard pairState == .gesture else { return }
        if !zoomLocked && abs(zoom) > log(1.08) { zoomLocked = true; zoomRef = zoom }
        if !rotateLocked && abs(degrees) > 10 { rotateLocked = true; rotateRef = degrees }
        let zoomNow = Int(((zoom - zoomRef) / log(1 + zoomStep)).rounded(.towardZero))
        let rotateNow = Int(((degrees - rotateRef) / rotateStepDegrees).rounded(.towardZero))
        if busy {
            // The system is moving the pointer: a finger plus a resting thumb, not a pinch.
            // Follow along silently so nothing piles up for later.
            if !heldThisPair { heldThisPair = true; vetoed += 1 }
            zoomIndex = zoomNow
            rotateIndex = rotateNow
            return
        }
        if zoomLocked {
            let index = zoomNow
            if index != zoomIndex {
                zoomIndex = index
                zoomTicks += 1
                if play { HapticEngine.shared.play(.tap, strength: zoomStrength) }
            }
        }
        if rotateLocked {
            let index = rotateNow
            if index != rotateIndex {
                rotateIndex = index
                rotateTicks += 1
                if play { HapticEngine.shared.play(.tick, strength: zoomStrength * 1.1) }
            }
        }
    }

    private func processSwipe(_ fingers: [Finger], now: Double, surface: CGSize, play: Bool) {
        guard swipeEnabled else { swipeActive = false; return }
        if fingers.count >= 3 {
            let points = fingers.map { ($0.id, point($0, surface)) }
            let c = CGPoint(x: points.map(\.1.x).reduce(0, +) / Double(points.count),
                            y: points.map(\.1.y).reduce(0, +) / Double(points.count))
            lastMultiFinger = now
            if !swipeActive {
                swipeActive = true
                swipeFired = false
                swipeStart = c
                swipeStarts = Dictionary(points, uniquingKeysWith: { first, _ in first })
                return
            }
            for (id, p) in points where swipeStarts[id] == nil { swipeStarts[id] = p }
            guard !swipeFired else { return }
            let dx = c.x - swipeStart.x, dy = c.y - swipeStart.y
            let horizontal = abs(dx) > swipeDistanceMM && abs(dx) > 1.4 * abs(dy)
            let vertical = abs(dy) > swipeDistanceMM * 0.8 && abs(dy) > 1.4 * abs(dx)
            guard horizontal || vertical else { return }
            swipeFired = true
            // Every finger must travel the same way; a resting thumb does not.
            let need = (horizontal ? swipeDistanceMM : swipeDistanceMM * 0.8) * 0.5
            let total = horizontal ? dx : dy
            let allMoved = points.allSatisfy { id, p in
                guard let s = swipeStarts[id] else { return false }
                let d = horizontal ? p.x - s.x : p.y - s.y
                return d * total > 0 && abs(d) >= need
            }
            guard allMoved, !activity.busy(at: now) else {
                vetoed += 1
                return
            }
            switch meaning(min(fingers.count, 4), horizontal) {
            case .nothing:
                return        // this swipe is switched off in the trackpad settings: nothing happens
            case .desktops:
                if let position = desktopPosition(),
                   !Desktops.canMove(index: position.index, count: position.count, fingersMovedLeft: dx < 0) {
                    // No desktop on that side: macOS only bounces, so this is a wall, not a switch.
                    wallKnocks += 1
                    if play { HapticEngine.shared.play(.knock, strength: swipeStrength * 0.9) }
                    return
                }
            case .pages, .missionControl:
                break
            }
            swipeTicks += 1
            if play { HapticEngine.shared.play(.thump, strength: swipeStrength) }
        } else if swipeActive && now - lastMultiFinger > 0.15 {
            // Fingers lift one by one; wait a moment before calling the gesture finished.
            swipeActive = false
        }
    }
}

/// A knock when the cursor runs into a screen edge that has no other display behind it.
final class EdgeEffect {
    var enabled = true
    var strength = 1.0
    private var walls: Set<Wall> = []
    private(set) var hits = 0

    enum Wall: Hashable { case left, right, bottom, top }

    /// `p` in AppKit global coordinates (NSEvent.mouseLocation).
    func cursorMoved(_ p: NSPoint, screens: [NSRect] = NSScreen.screens.map(\.frame), play: Bool = true) {
        guard enabled else { return }
        guard let s = screens.first(where: { $0.insetBy(dx: -1, dy: -1).contains(p) }) else { return }
        func open(_ q: NSPoint) -> Bool { screens.contains { $0.contains(q) } }
        let tolerance = 1.5, release = 12.0
        var current = walls
        func update(_ wall: Wall, touching: Bool, distance: Double, beyond: NSPoint) {
            if touching && !open(beyond) { current.insert(wall) }
            else if distance > release { current.remove(wall) }
        }
        update(.left, touching: p.x <= s.minX + tolerance, distance: p.x - s.minX, beyond: NSPoint(x: s.minX - 3, y: p.y))
        update(.right, touching: p.x >= s.maxX - tolerance, distance: s.maxX - p.x, beyond: NSPoint(x: s.maxX + 3, y: p.y))
        update(.bottom, touching: p.y <= s.minY + tolerance, distance: p.y - s.minY, beyond: NSPoint(x: p.x, y: s.minY - 3))
        update(.top, touching: p.y >= s.maxY - tolerance, distance: s.maxY - p.y, beyond: NSPoint(x: p.x, y: s.maxY + 3))
        let fresh = current.subtracting(walls)
        walls = current
        guard !fresh.isEmpty else { return }
        hits += 1
        guard play else { return }
        if current.count >= 2 {
            HapticEngine.shared.play(.thump, strength: strength)  // corner
        } else {
            HapticEngine.shared.play(.knock, strength: strength)
        }
    }
}

/// "Ribbed" surface: a faint tick every `step` points the cursor travels.
final class TextureEffect {
    var enabled = false
    var step = 28.0
    var strength = 0.6
    private var travelled = 0.0

    func moved(dx: Double, dy: Double) {
        guard enabled else { return }
        travelled += hypot(dx, dy)
        guard travelled >= step else { return }
        travelled = travelled.truncatingRemainder(dividingBy: step)
        HapticEngine.shared.play(.tick, strength: strength)
    }
}

/// A tap when the cursor slides onto a button, link, menu item or Dock icon.
/// Needs Accessibility access; queries run off the main thread, ~30 per second at most.
final class HoverEffect {
    var enabled = false
    var strength = 0.8

    static let clickableRoles: Set<String> = [
        "AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton",
        "AXPopUpButton", "AXMenuButton", "AXDockItem", "AXDisclosureTriangle", "AXTab", "AXIncrementor",
    ]

    private let queue = DispatchQueue(label: "thrum.hover", qos: .userInitiated)
    private let lock = NSLock()
    private var busy = false
    private var lastQuery = 0.0
    private var trusted = false
    private var trustCheckedAt = -10.0
    private var current: AXUIElement?
    private let systemWide = AXUIElementCreateSystemWide()

    init() {
        AXUIElementSetMessagingTimeout(systemWide, 0.08)
    }

    var isTrusted: Bool { AXIsProcessTrusted() }

    /// `p` in CoreGraphics global coordinates (top-left origin).
    func moved(to p: CGPoint) {
        guard enabled else { return }
        let now = CACurrentMediaTime()
        if now - trustCheckedAt > 2 { trusted = AXIsProcessTrusted(); trustCheckedAt = now }
        guard trusted else { return }
        lock.lock()
        if busy || now - lastQuery < 0.033 { lock.unlock(); return }
        busy = true
        lastQuery = now
        lock.unlock()
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(systemWide, Float(p.x), Float(p.y), &hit) == .success,
                  let element = hit, let target = clickable(element) else {
                current = nil
                return
            }
            if let c = current, CFEqual(c, target) { return }
            current = target
            HapticEngine.shared.play(.tap, strength: strength)
        }
    }

    private func clickable(_ element: AXUIElement) -> AXUIElement? {
        var node: AXUIElement? = element
        for _ in 0..<4 {
            guard let n = node else { return nil }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(n, kAXRoleAttribute as CFString, &role) == .success,
               let r = role as? String, Self.clickableRoles.contains(r) {
                return n
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(n, kAXParentAttribute as CFString, &parent) == .success,
                  let p = parent, CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
            node = (p as! AXUIElement)
        }
        return nil
    }
}

/// Routes global (other apps) and local (our own panel) mouse events to the effects.
final class InputMonitor {
    let scroll = ScrollEffect()
    let edges = EdgeEffect()
    let texture = TextureEffect()
    let sand = SandTexture()
    let pressure = PressureEffect()
    let hover = HoverEffect()
    private var monitors: [Any] = []
    private(set) var events = 0

    func start() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.scrollWheel, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
                                           .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .pressure]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] in self?.dispatch($0) }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] in self?.dispatch($0); return $0 }) {
            monitors.append(local)
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func dispatch(_ event: NSEvent) {
        events += 1
        switch event.type {
        case .scrollWheel:
            scroll.handle(event)
            return
        case .leftMouseDown:
            let now = CACurrentMediaTime()
            sand.buttonChanged(at: now)
            pressure.noteClick(at: now)
            return
        case .leftMouseUp, .rightMouseDown, .rightMouseUp:
            sand.buttonChanged(at: CACurrentMediaTime())
            return
        case .pressure:
            // Only over Thrum's own windows: macOS sends stages to the app under the pointer.
            pressure.noteStage(event.stage, at: CACurrentMediaTime())
            return
        default:
            break
        }
        InputActivity.shared.pointerMoved()
        let p = NSEvent.mouseLocation
        edges.cursorMoved(p)
        texture.moved(dx: Double(event.deltaX), dy: Double(event.deltaY))
        sand.pointerMoved(dx: Double(event.deltaX), dy: Double(event.deltaY), location: p, at: CACurrentMediaTime())
        if hover.enabled {
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            hover.moved(to: CGPoint(x: p.x, y: top - p.y))
        }
    }
}
