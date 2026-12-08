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

    /// How the page is read. The default asks the Accessibility API; tests put fake elements here.
    struct Reader {
        var element: (CGPoint) -> AnyObject?
        var frame: (AnyObject) -> CGRect?
        var window: (AnyObject) -> AnyObject?
        var same: (AnyObject, AnyObject) -> Bool
        /// The scroll area an element belongs to (its nearest AXScrollArea), else its window.
        var area: (AnyObject) -> AnyObject?
        var role: (AnyObject) -> String?
    }
    var reader: Reader!

    // Probe queue only.
    private struct Anchor { let element: AnyObject; var origin: CGPoint }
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
    private struct GestureNotes { var place = ""; var moving = 0, stuck = 0, unknown = 0, lost = 0 }
    private var notes = GestureNotes()

    /// Moving content must cover at least this share of the scroll; a rubber band covers far less.
    static let followShare = 0.4
    /// Seconds between two looks at the page while scrolling.
    static let interval = 0.06
    /// Prints what each look measured (`--scroll-probe`).
    var debug = false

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
            role: { Self.attribute($0 as! AXUIElement, kAXRoleAttribute) as? String })
    }

    var current: State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    /// The fingers scrolled by (dx, dy) points with the pointer at `point` (global, top-left origin).
    func scrolled(dx: Double, dy: Double, at point: CGPoint) {
        let now = CACurrentMediaTime()
        if now - trustCheckedAt > 2 { trusted = AXIsProcessTrusted(); trustCheckedAt = now }
        guard trusted else { return }
        lock.lock()
        pending.dx += dx
        pending.dy += dy
        if busy || now - lastProbe < Self.interval { lock.unlock(); return }
        busy = true
        lastProbe = now
        let scrolled = pending
        lock.unlock()
        queue.async { [self] in
            let outcome = look(scrolled: scrolled, at: point)
            lock.lock()
            busy = false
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
                state = .unknown
                notes.lost += 1
            }
            lock.unlock()
            if case .verdict(.stuck) = outcome { onStuck?() }
        }
    }

    /// A new scroll gesture: the pointer may be over another page by now, so new anchors are taken
    /// at once. If they are the same elements and nothing has moved since the last look, it is the
    /// same push going on (short flicks at the end of a page), and the wait for a verdict carries on
    /// instead of starting over. The last verdict stays until the new one, so pushing again at the
    /// end of a page doesn't let a tick slip through.
    func began(at point: CGPoint) {
        let now = CACurrentMediaTime()
        if !trusted || now - trustCheckedAt > 2 { trusted = AXIsProcessTrusted(); trustCheckedAt = now }
        guard trusted else { return }
        lock.lock()
        let before = pending
        busy = true
        lastProbe = now
        lock.unlock()
        queue.async { [self] in
            let outcome = restart(at: point)
            let place = describe()
            lock.lock()
            busy = false
            switch outcome {
            case .kept:
                break
            case .lost:
                state = .unknown
                notes.lost += 1
                fallthrough
            default:
                // A fresh start: what was scrolled before this gesture began doesn't count.
                pending.dx -= before.dx
                pending.dy -= before.dy
            }
            notes.place = place
            lock.unlock()
        }
    }

    /// One line about the gesture that just ended (app, what was under the pointer, verdicts),
    /// and a fresh start for the next one.
    func takeGestureNotes() -> String {
        lock.lock(); defer { lock.unlock() }
        let n = notes
        notes = GestureNotes()
        return "\(n.place.isEmpty ? "?" : n.place) | verdicts moving \(n.moving), stuck \(n.stuck), unknown \(n.unknown), lost \(n.lost)"
    }

    /// The app under the pointer and the anchors (probe queue).
    private func describe() -> String {
        var app = "?"
        if let first = anchors.first?.element, CFGetTypeID(first) == AXUIElementGetTypeID() {
            var pid: pid_t = 0
            if AXUIElementGetPid(first as! AXUIElement, &pid) == .success {
                app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "pid \(pid)"
            }
        }
        return "\(app): \(anchorSummary)\(areaIndex != nil ? " seen moving" : "")"
    }

    enum Outcome { case wait, anchored, kept, verdict(State), lost }

    /// Anchors under the pointer for a new gesture (probe queue; called directly by --selftest).
    /// `.kept` when they are the ones already held and none has moved: the clock runs on.
    func restart(at point: CGPoint, now: Double = CACurrentMediaTime()) -> Outcome {
        let picked = pickAnchors(near: point)
        if !anchors.isEmpty, picked.count == anchors.count,
           zip(picked, anchors).allSatisfy({ new, old in
               reader.same(new.element, old.element)
                   && abs(new.origin.x - old.origin.x) < 1 && abs(new.origin.y - old.origin.y) < 1
           }) {
            // Only time spent pushing counts: between gestures Chromium doesn't refresh positions,
            // so the pause says nothing about whether the page moves.
            let pause = max(0, now - lastLookAt)
            anchoredAt += pause
            stillSince = stillSince.map { $0 + pause }
            lastLookAt = now
            return .kept
        }
        anchors = picked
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
        if debug {
            let moves = zip(anchors, frames).compactMap { a, f in f.map { vertical ? $0.minY - a.origin.y : $0.minX - a.origin.x } }
            print(String(format: "  scrolled %.0f, anchors moved %@", expected, moves.map { String(format: "%.0f", $0) }.joined(separator: ", ")))
        }
        guard frames.contains(where: { $0 != nil }) else { return .lost }
        if !anyFollowed {
            // Positions can lag behind the page (Chromium refreshes them in batches): judge only
            // after a stretch of time longer than that, and only where this area has moved before.
            if stillSince == nil { stillSince = now }
            guard now - anchoredAt >= stuckWindow, abs(expected) >= 24 else { return .wait }
        }
        for i in anchors.indices { if let f = frames[i] { anchors[i].origin = f.origin } }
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
