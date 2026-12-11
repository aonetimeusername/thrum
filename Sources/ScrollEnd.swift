import AppKit
import ApplicationServices
import QuartzCore

/// Does the content under the pointer actually follow the fingers?
///
/// At the end of a page, or over something that can't scroll, apps keep receiving scroll events,
/// but nothing moves, or it only stretches a little (rubber-banding). Global scroll events can't
/// tell, so Thrum asks the Accessibility API: it remembers two elements of the page (one under the
/// pointer and one further into the window, in case the first is a header pinned to the top) and
/// compares how far they moved with how far the fingers scrolled. Without Accessibility access the
/// state stays `unknown` and scrolling ticks as before.
///
/// A scroll area Thrum has already seen move is judged quickly once it stops. One that hasn't moved
/// at all yet (a chat that sits at its bottom, a page already at its end) is judged after a longer
/// wait, and only if what is under the pointer is ordinary page content (text, images, links, small
/// blocks): a canvas, a big pane or a virtualised editor can take scrolling without their elements
/// moving, and those must keep ticking rather than go quiet.
final class ScrollMotionProbe {
    enum State { case unknown, moving, stuck }

    /// Called on a background queue for every "nothing moves" verdict.
    var onStuck: (() -> Void)?

    private let queue = DispatchQueue(label: "thrum.scroll-probe", qos: .userInitiated)
    private let lock = NSLock()
    private let systemWide = AXUIElementCreateSystemWide()
    private var state = State.unknown
    private var busy = false
    private var lastProbe = 0.0
    private var pending = CGVector.zero          // scrolled since the anchors were taken (lock)
    private var trusted = false
    private var trustCheckedAt = -10.0
    /// Which way the current push goes, and how far the fingers have come back against it (lock).
    private var heading: CGVector?
    private var against = 0.0
    private var rebase = false                    // the push turned around: fresh anchors next look
    /// Points scrolled the other way that count as turning around.
    static let turnAround = 12.0
    /// For --selftest, which runs without Accessibility access.
    var assumeTrusted = false
    /// The system's answer; the self-test stands in its own.
    var trustCheck: () -> Bool = { AXIsProcessTrusted() }

    /// Where the content under the pointer ends, read from the page's structure (lock). At the start
    /// of a gesture the page is settled, so this answers before the first tick, even in Chromium,
    /// whose positions run late while a page moves.
    struct Ends: Equatable { var bottom: Bool?; var top: Bool? }
    private var ends: Ends?
    private var endsAsked: Double?                // a structure read is on its way since then
    private var cached: (point: CGPoint, ends: Ends, at: Double)?
    private var gestureCount = 0
    private var overruled = false                 // the page moved though the structure said it was at its end
    /// Probe queue: the pane whose ends were read, and the largest gaps seen under its content
    /// (padding, say room for a chat's message box), by pane.
    private var pane: AnyObject?
    private var paddings: [String: (bottom: Double, top: Double)] = [:]

    /// How the page is read. The default asks the Accessibility API; tests put fake elements here.
    struct Reader {
        var element: (CGPoint) -> AnyObject?
        var frame: (AnyObject) -> CGRect?
        var window: (AnyObject) -> AnyObject?
        var same: (AnyObject, AnyObject) -> Bool
        /// The scroll area an element belongs to (its nearest AXScrollArea), else its window.
        var area: (AnyObject) -> AnyObject?
        var role: (AnyObject) -> String?
        var parent: (AnyObject) -> AnyObject? = { _ in nil }
        /// Up to `count` children from the end (last first) or from the start.
        var children: (AnyObject, _ fromEnd: Bool, _ count: Int) -> [AnyObject] = { _, _, _ in [] }
        /// The value (0…1) of a scroll area's vertical scroll bar, if it has one.
        var verticalScroll: (AnyObject) -> Double? = { _ in nil }
    }
    var reader: Reader!

    // Probe queue only.
    /// `rest`: where the anchor stood before a still stretch began. A rubber band stretched at the
    /// verdict snaps back there when the fingers let go.
    private struct Anchor { let element: AnyObject; var origin: CGPoint; var rest: CGPoint? = nil }
    private var anchors: [Anchor] = []
    private var anchoredAt = 0.0                  // when the anchors' origins were read
    private var freshAnchors = false              // taken since the last move seen: no gap to measure
    private var currentArea: AnyObject?
    /// Scroll areas seen following the fingers, newest last, with how long their positions have
    /// stayed stale while the fingers kept scrolling. Chromium (Chrome, Electron apps) refreshes them
    /// in batches about every 0.36 s; AppKit and Safari at once.
    private struct Area { let object: AnyObject; var maxStale = 0.0; var moves = 0 }
    private var areas: [Area] = []
    private var stillSince: Double?               // first look that saw no movement since the last move
    private var windowHeight: Double?             // of the window the anchors are in
    private var lastLookAt = 0.0

    /// What happened during the current gesture, for the log (lock).
    private struct GestureNotes { var place = ""; var moving = 0, stuck = 0, unknown = 0, lost = 0, events = 0, looks = 0 }
    private var notes = GestureNotes()

    /// Moving content must cover at least this share of the scroll; a rubber band covers far less.
    static let followShare = 0.4
    /// Seconds between two looks at the page while scrolling.
    static let interval = 0.06
    /// Prints what each look measured (`--scroll-probe`).
    var debug = false
    /// Writes every look to the log (`defaults write studio.nazaroff.thrum scrollDebug -bool YES`).
    var logLooks = false
    private var lookInfo = ""                     // what the last look measured (probe queue)

    init() {
        AXUIElementSetMessagingTimeout(systemWide, 0.05)
        let systemWide = self.systemWide
        reader = Reader(
            element: { point in
                var hit: AXUIElement?
                guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success else { return nil }
                return hit
            },
            frame: { Self.frame(of: $0 as! AXUIElement) },
            window: { element in
                guard let w = Self.attribute(element as! AXUIElement, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
                return w
            },
            same: { CFEqual($0, $1) },
            area: { element in
                var node = element as! AXUIElement
                for _ in 0..<20 {
                    if (Self.attribute(node, kAXRoleAttribute) as? String) == (kAXScrollAreaRole as String) { return node }
                    guard let parent = Self.attribute(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                    node = parent as! AXUIElement
                }
                guard let w = Self.attribute(element as! AXUIElement, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
                return w
            },
            role: { Self.attribute($0 as! AXUIElement, kAXRoleAttribute) as? String },
            parent: { element in
                guard let p = Self.attribute(element as! AXUIElement, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
                return p
            },
            children: { Self.children(of: $0 as! AXUIElement, fromEnd: $1, count: $2) },
            verticalScroll: { element in
                guard let bar = Self.attribute(element as! AXUIElement, kAXVerticalScrollBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
                return (Self.attribute(bar as! AXUIElement, kAXValueAttribute) as? NSNumber)?.doubleValue
            })
    }

    private static func children(of element: AXUIElement, fromEnd: Bool, count wanted: Int) -> [AnyObject] {
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count) == .success, count > 0 else { return [] }
        let n = min(count, wanted)
        var values: CFArray?
        guard AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, fromEnd ? count - n : 0, n, &values) == .success,
              let list = values as? [AnyObject] else { return [] }
        let elements = list.filter { CFGetTypeID($0) == AXUIElementGetTypeID() }
        return fromEnd ? elements.reversed() : elements
    }

    var current: State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    private func checkTrust(_ now: Double) -> Bool {
        if assumeTrusted { return true }
        // Asked at most every 2 s either way: without access, every scroll event would otherwise ask the
        // system on the main thread, 60–120 times a second. Access given in System Settings counts within 2 s.
        if now - trustCheckedAt > 2 { trusted = trustCheck(); trustCheckedAt = now }
        if !trusted {
            // Without access nothing updates the verdict, so the last one must not stay: a page end would
            // otherwise keep scrolling quiet for the rest of the session.
            lock.lock(); state = .unknown; lock.unlock()
        }
        return trusted
    }

    /// The fingers (or the glide after them) scrolled by (dx, dy) points with the pointer at `point`
    /// (global, top-left origin).
    func scrolled(dx: Double, dy: Double, at point: CGPoint, now: Double = CACurrentMediaTime()) {
        guard checkTrust(now) else { return }
        lock.lock()
        notes.events += 1
        if let h = heading, case let back = max(0, against - (dx * h.dx + dy * h.dy)), back >= Self.turnAround {
            // Scrolling back the other way, say up from the end of a page: the end is behind.
            pending = CGVector(dx: -h.dx * back, dy: -h.dy * back)
            heading = nil
            against = 0
            rebase = true
            if state == .stuck { state = .unknown }
        } else {
            if let h = heading { against = max(0, against - (dx * h.dx + dy * h.dy)) }
            pending.dx += dx
            pending.dy += dy
        }
        if heading == nil, max(abs(pending.dx), abs(pending.dy)) >= Self.turnAround {
            heading = abs(pending.dy) >= abs(pending.dx)
                ? CGVector(dx: 0, dy: pending.dy > 0 ? 1 : -1) : CGVector(dx: pending.dx > 0 ? 1 : -1, dy: 0)
        }
        let knock = applyEnds()
        if busy || now - lastProbe < Self.interval { lock.unlock(); if knock { onStuck?() }; return }
        busy = true
        lastProbe = now
        let scrolled = pending
        let fresh = rebase
        rebase = false
        notes.looks += 1
        let saidEnd = endsSay == true
        lock.unlock()
        if knock { onStuck?() }
        queue.async { [self] in
            lookInfo = ""
            var outcome = fresh ? restart(at: point, now: now, keep: false) : look(scrolled: scrolled, at: point, now: now)
            let fresher = pane.flatMap { contentEnds(in: $0) }
            if logLooks { Log.write("probe: \(fresh ? "turned, " : "")\(lookInfo) ends \(fresher.map { "\($0)" } ?? "?") -> \(outcome)") }
            lock.lock()
            busy = false
            if case .verdict(.moving) = outcome, saidEnd {
                // The structure said "end" and the page moved anyway: believe the page, for the rest
                // of this gesture.
                overruled = true
            }
            if let fresher { ends = fresher }
            if endsSay == true {
                // Just reached the end: the late batch that shows it also shows the last stretch of
                // movement before it, which isn't a reason to tick.
                if case .verdict(.moving) = outcome { outcome = .wait }
                if case .verdict(.unknown) = outcome { outcome = .wait }
            }
            switch outcome {
            case .wait, .kept:
                break
            case .anchored:
                pending = .zero
            case .verdict(let verdict):
                pending = .zero
                state = verdict
                switch verdict {
                case .moving: notes.moving += 1
                case .stuck: notes.stuck += 1
                case .unknown: notes.unknown += 1
                }
            case .lost:
                anchors = []
                if endsSay != true { state = .unknown }
                notes.lost += 1
            }
            let knock = applyEnds()
            lock.unlock()
            if case .verdict(.stuck) = outcome { onStuck?() } else if knock { onStuck?() }
        }
    }

    /// Does the structure say the push has nowhere to go? nil: it can't tell (lock).
    private var endsSay: Bool? {
        guard !overruled, let ends, let h = heading, h.dx == 0 else { return nil }
        return h.dy < 0 ? ends.bottom : ends.top     // fingers up (dy < 0) bring up what's below
    }

    /// Goes quiet at once when the structure says the page is at its end this way; true if that
    /// is news worth a knock (lock).
    private func applyEnds() -> Bool {
        guard endsSay == true, state != .stuck else { return false }
        state = .stuck
        notes.stuck += 1
        return true
    }

    /// Should a tick wait? Right after a gesture starts, the page's structure is being read; a few
    /// hundredths of a second without ticks beat ticking at a page that turns out to be at its end.
    func holdTicks(now: Double = CACurrentMediaTime()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let asked = endsAsked else { return false }
        return now - asked < Self.structureWait
    }
    static let structureWait = 0.06

    /// Reads the page's ends under the pointer a moment after scrolling stops, so the next gesture
    /// knows them before its first tick.
    func prefetchEnds(at point: CGPoint, after delay: Double = 0.4) {
        guard checkTrust(CACurrentMediaTime()) else { return }
        lock.lock()
        let generation = gestureCount
        lock.unlock()
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            lock.lock()
            let stale = generation != gestureCount
            lock.unlock()
            guard !stale, let found = findEnds(at: point) else { return }
            lock.lock()
            if generation == gestureCount { cached = (point, found.ends, CACurrentMediaTime()) }
            lock.unlock()
        }
    }

    /// A new scroll gesture: the pointer may be over another page by now, so new anchors are taken
    /// at once. If they are the same elements and nothing has moved since the last look, it is the
    /// same push going on (short flicks at the end of a page): the verdict stays, so pushing again
    /// at the end doesn't let a tick slip through, and the wait carries on instead of starting over.
    /// Anything else starts from "don't know", so the end of one page never mutes another.
    func began(at point: CGPoint, now: Double = CACurrentMediaTime()) {
        guard checkTrust(now) else { return }
        lock.lock()
        let before = pending
        let keep = !rebase
        rebase = false
        busy = true
        lastProbe = now
        gestureCount += 1
        overruled = false
        // What was read where the pointer rests, after the last gesture settled, holds until the
        // structure is read again.
        if let c = cached, hypot(c.point.x - point.x, c.point.y - point.y) < 40, now - c.at < 120 {
            ends = c.ends
            endsAsked = nil
        } else {
            ends = nil
            endsAsked = now
        }
        cached = nil
        lock.unlock()
        queue.async { [self] in
            let outcome = restart(at: point, now: now, keep: keep)
            let found = findEnds(at: point)
            pane = found?.pane
            let place = describe()
            if logLooks { Log.write("probe: gesture \(outcome) ends \(found.map { "\($0.ends)" } ?? "?") \(place)") }
            lock.lock()
            busy = false
            if case .kept = outcome {} else {
                if case .lost = outcome { notes.lost += 1 }
                state = .unknown
                heading = nil
                against = 0
                // What was scrolled before this gesture began doesn't count.
                pending.dx -= before.dx
                pending.dy -= before.dy
            }
            ends = found?.ends
            endsAsked = nil
            let knock = applyEnds()
            notes.place = place
            lock.unlock()
            if knock { onStuck?() }
        }
    }

    /// The pane under the pointer and whether its content stops at its bottom or top (probe queue).
    /// An AppKit or WebKit scroll area says it with its scroll bar. Elsewhere (Chromium) the pane is
    /// the first tall element that fills its parent, the way a scrolled list's box fills its
    /// scroller; see `contentEnds`.
    func findEnds(at point: CGPoint) -> (ends: Ends, pane: AnyObject)? {
        guard let hit = reader.element(point) else { return nil }
        let windowHeight = reader.window(hit).flatMap { reader.frame($0) }.map { Double($0.height) } ?? 800
        var node: AnyObject = hit
        for _ in 0..<30 {
            if reader.role(node) == "AXScrollArea" {
                guard let value = reader.verticalScroll(node) else { return nil }
                return (Ends(bottom: value >= 0.995, top: value <= 0.005), node)
            }
            guard let parent = reader.parent(node) else { return nil }
            if let f = reader.frame(node), f.height >= windowHeight * 0.4,
               let pf = reader.frame(parent), Self.same(f, pf), let ends = contentEnds(in: node) {
                return (ends, node)
            }
            node = parent
        }
        return nil
    }

    /// Does the content of a pane stop short of its bottom (or top)? A last (first) child that fills
    /// the pane is a wrapper: look inside it. Content running past the edge, clipped at it, or not
    /// placed at all says "not at the end" or "can't tell", never "at the end". Padding counts:
    /// a chat leaves room under its last message for the message box, so the gap at the very bottom
    /// is the largest one seen in this pane, and only a gap that big means the bottom.
    func contentEnds(in pane: AnyObject) -> Ends? {
        guard let f = reader.frame(pane), f.height > 0 else { return nil }
        // The last (first) real piece of content: hairlines (scroll sentinels) and things that stick
        // out of the pane sideways (overlays hung at the end of the list) don't count. Something
        // with no size at all hasn't been placed: can't tell.
        func gap(last: Bool) -> Double? {
            var box = pane
            descend: for _ in 0..<6 {
                for child in reader.children(box, last, 8) {
                    guard let c = reader.frame(child) else { return nil }
                    if c.width == 0 && c.height == 0 { return nil }
                    if c.width <= 2 || c.height <= 2 || c.minX < f.minX - 2 || c.maxX > f.maxX + 2 { continue }
                    if Self.same(c, f) { box = child; continue descend }
                    return last ? Double(f.maxY - c.maxY) : Double(c.minY - f.minY)
                }
                return nil
            }
            return nil
        }
        let key = "\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))"
        var padding = paddings[key] ?? (bottom: 0, top: 0)
        let below = gap(last: true), above = gap(last: false)
        if let below { padding.bottom = max(padding.bottom, below) }
        if let above { padding.top = max(padding.top, above) }
        paddings[key] = padding
        if paddings.count > 32 { paddings.removeAll() }
        func atEnd(_ g: Double?, _ most: Double) -> Bool? {
            guard let g else { return nil }
            return g >= 8 && g >= most - 4
        }
        let ends = Ends(bottom: atEnd(below, padding.bottom), top: atEnd(above, padding.top))
        return ends.bottom == nil && ends.top == nil ? nil : ends
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.maxX - b.maxX) <= 2 && abs(a.maxY - b.maxY) <= 2
    }

    /// Waits for the looks already sent to the probe queue (--selftest).
    func settle() { queue.sync {} }

    /// One line about the gesture that just ended (app, what was under the pointer, verdicts),
    /// and a fresh start for the next one.
    func takeGestureNotes() -> String {
        lock.lock(); defer { lock.unlock() }
        let n = notes
        notes = GestureNotes()
        return "\(n.place.isEmpty ? "?" : n.place) | events \(n.events), looks \(n.looks), verdicts moving \(n.moving), stuck \(n.stuck), unknown \(n.unknown), lost \(n.lost)"
    }

    /// The app under the pointer and the anchors (probe queue).
    private func describe() -> String {
        var app = "?"
        if let first = anchors.first?.element ?? pane, CFGetTypeID(first) == AXUIElementGetTypeID() {
            var pid: pid_t = 0
            if AXUIElementGetPid(first as! AXUIElement, &pid) == .success {
                app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
            }
        }
        return "\(app): \(anchorSummary)\(areaIndex != nil ? " seen moving" : "")"
    }

    enum Outcome { case wait, anchored, kept, verdict(State), lost }

    /// Anchors under the pointer for a new gesture (probe queue; called directly by --selftest).
    /// `.kept` when the ones already held are still by the pointer, in the same window, and none
    /// has moved (or a rubber band let go), unless `keep` is false: the clock runs on.
    func restart(at point: CGPoint, now: Double = CACurrentMediaTime(), keep: Bool = true) -> Outcome {
        func close(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1 }
        if keep, let first = anchors.first, let firstFrame = reader.frame(first.element),
           firstFrame.insetBy(dx: -60, dy: -60).contains(point),
           let hit = reader.element(point), let w1 = reader.window(hit), let w2 = reader.window(first.element), reader.same(w1, w2) {
            let frames = anchors.map { reader.frame($0.element) }
            let unmoved = zip(anchors, frames).allSatisfy { anchor, frame in
                guard let o = frame?.origin else { return false }
                return close(o, anchor.origin) || anchor.rest.map { close(o, $0) } == true
            }
            if unmoved {
                for i in anchors.indices { anchors[i].origin = frames[i]!.origin }
                // Only time spent pushing counts: between gestures Chromium doesn't refresh
                // positions, so the pause says nothing about whether the page moves.
                let pause = max(0, now - lastLookAt)
                anchoredAt += pause
                stillSince = stillSince.map { $0 + pause }
                lastLookAt = now
                return .kept
            }
        }
        anchors = pickAnchors(near: point)
        lastLookAt = now
        anchoredAt = now
        freshAnchors = true
        stillSince = nil
        currentArea = anchors.first.flatMap { reader.area($0.element) }
        return anchors.isEmpty ? .lost : .anchored
    }

    private var areaIndex: Int? {
        guard let area = currentArea else { return nil }
        return areas.firstIndex { reader.same($0.object, area) }
    }

    /// The page moved at `now`: learn how long this area's positions can lag behind.
    private func noteMove(at now: Double) {
        defer { freshAnchors = false; stillSince = nil }
        guard let area = currentArea else { return }
        let i = areaIndex ?? {
            areas.append(Area(object: area))
            if areas.count > 8 { areas.removeFirst() }
            return areas.count - 1
        }()
        guard !freshAnchors else { return }
        areas[i].maxStale = max(areas[i].maxStale, stillSince.map { now - $0 } ?? 0)
        areas[i].moves += 1
    }

    /// How long nothing may move before it counts. An area that has followed the fingers at once
    /// three times gets 0.15 s; anything else (new, or lagging like Chromium) twice its worst lag, at least 0.8 s.
    var stuckWindow: Double {
        guard let i = areaIndex else { return 0.8 }
        let area = areas[i]
        if area.moves >= 3 && area.maxStale < 0.15 { return 0.15 }
        return min(1.5, max(0.8, 2 * (area.maxStale + 0.06)))
    }

    /// What the anchors are, for `--scroll-probe` (probe queue).
    var anchorSummary: String {
        anchors.map { anchor -> String in
            let element = anchor.element
            let role = reader.role(element) ?? "?"
            let f = reader.frame(element) ?? .zero
            return "\(role) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))"
        }.joined(separator: " | ") + (currentArea.map { area -> String in
            return "  [area \(reader.role(area) ?? "?")]"
        } ?? "  [no area]")
    }

    /// One look at the page (probe queue; called directly by --selftest).
    /// `scrolled` is everything scrolled since the anchors were taken or last judged.
    func look(scrolled: CGVector, at point: CGPoint, now: Double = CACurrentMediaTime()) -> Outcome {
        let vertical = abs(scrolled.dy) >= abs(scrolled.dx)
        let expected = vertical ? scrolled.dy : scrolled.dx
        if anchors.isEmpty { return restart(at: point, now: now) }
        lastLookAt = now
        guard abs(expected) >= 12 else { return .wait }    // too little scrolling to judge
        var frames: [CGRect?] = []
        var anyFollowed = false
        for anchor in anchors {
            let frame = reader.frame(anchor.element)
            frames.append(frame)
            guard let frame else { continue }
            let moved = vertical ? frame.minY - anchor.origin.y : frame.minX - anchor.origin.x
            if abs(moved) >= abs(expected) * Self.followShare { anyFollowed = true }
        }
        if debug || logLooks {
            let moves = zip(anchors, frames).map { a, f in f.map { String(format: "%.0f", vertical ? $0.minY - a.origin.y : $0.minX - a.origin.x) } ?? "gone" }
            lookInfo = String(format: "scrolled %.0f, moved %@, pushed %.2f of %.2f s", expected, moves.joined(separator: " "), now - anchoredAt, stuckWindow)
            if debug { print("  " + lookInfo) }
        }
        guard frames.contains(where: { $0 != nil }) else { return .lost }
        if !anyFollowed {
            // Positions can lag behind the page (Chromium refreshes them in batches): judge only
            // after a stretch of time longer than that, and only where this area has moved before.
            if stillSince == nil { stillSince = now }
            guard now - anchoredAt >= stuckWindow, abs(expected) >= 24 else { return .wait }
        }
        for i in anchors.indices {
            guard let f = frames[i] else { continue }
            anchors[i].rest = anyFollowed ? nil : (anchors[i].rest ?? anchors[i].origin)
            anchors[i].origin = f.origin
        }
        anchoredAt = now
        if anyFollowed {
            noteMove(at: now)
            // Elements that scrolled far away say little about what is under the pointer now.
            if let f = frames[0], !f.insetBy(dx: -60, dy: -60).contains(point) { anchors = [] }
            return .verdict(.moving)
        }
        // The still stretch ended in a verdict, not in a late move: it says nothing about lag.
        freshAnchors = true
        stillSince = nil
        return .verdict(areaIndex != nil || anchorsAreContent ? .stuck : .unknown)
    }

    /// Roles of ordinary page content: if these stand still while the fingers push, the page has
    /// nowhere to go.
    static let contentRoles: Set<String> = [
        "AXStaticText", "AXImage", "AXLink", "AXHeading", "AXButton", "AXCell", "AXRow",
        "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXTextField",
        "AXDisclosureTriangle", "AXListMarker",
    ]

    /// Is something under the pointer plain content (or a small block of it) rather than a canvas
    /// or a pane that could scroll its insides without moving?
    private var anchorsAreContent: Bool {
        anchors.contains { anchor in
            guard let role = reader.role(anchor.element) else { return false }
            if Self.contentRoles.contains(role) { return true }
            guard role == "AXGroup", let height = windowHeight, let frame = reader.frame(anchor.element) else { return false }
            return frame.height <= height * 0.4
        }
    }

    /// The element under the pointer and one a third of the window further in.
    private func pickAnchors(near point: CGPoint) -> [Anchor] {
        guard let first = reader.element(point) else { return [] }
        var result: [Anchor] = []
        let windowFrame = reader.window(first).flatMap { reader.frame($0) }
        windowHeight = windowFrame.map { Double($0.height) }
        for p in [point, secondPoint(from: point, in: windowFrame)] {
            guard let element = reader.element(p), let frame = reader.frame(element) else { continue }
            // A container as large as the window doesn't move with the page: it tells nothing.
            if let w = windowFrame, frame.height >= w.height * 0.75, frame.width >= w.width * 0.75 { continue }
            // Nor does a pane as tall as the window: it is the scroller, not what it scrolls.
            if let w = windowFrame, frame.height >= w.height * 0.9 { continue }
            if result.contains(where: { reader.same($0.element, element) }) { continue }
            result.append(Anchor(element: element, origin: frame.origin))
        }
        return result
    }

    private func secondPoint(from point: CGPoint, in window: CGRect?) -> CGPoint {
        guard let window else { return CGPoint(x: point.x, y: point.y + 160) }
        let offset = max(80, window.height / 3)
        let down = point.y + offset < window.maxY - 20
        return CGPoint(x: point.x, y: down ? point.y + offset : point.y - offset)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let p = attribute(element, kAXPositionAttribute), let s = attribute(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }
}
