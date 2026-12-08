import AppKit

/// `--selftest`: checks the logic that does not need a finger: gesture math, screen edges,
/// the beat detector on a synthetic drum loop, waveform building, menu bar icons.
enum SelfTest {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
        if !ok { failures += 1 }
    }

    static func run() -> Int32 {
        Log.echo = false
        gestures()
        desktops()
        scrollEnd()
        edges()
        beats()
        strengthMapping()
        partials()
        melody()
        versions()
        waveforms()
        icons()
        print(failures == 0 ? "\nall good" : "\n\(failures) failed")
        return failures == 0 ? 0 : 1
    }

    // MARK: gestures

    private static let surface = CGSize(width: 124.8, height: 76.8)

    private static func finger(_ id: Int32, _ x: Double, _ y: Double) -> Finger {
        Finger(id: id, state: 4, x: Float(x / surface.width), y: Float(y / surface.height), size: 1)
    }

    private static func gestures() {
        let cx = 62.4, cy = 38.4

        var g = GestureEffect()
        for i in 0...60 {
            let d = 20 + 40 * Double(i) / 60
            g.process([finger(1, cx - d / 2, cy), finger(2, cx + d / 2, cy)], now: Double(i) * 0.008, surface: surface, play: false)
        }
        check("pinch 20→60 mm gives ~9 zoom ticks", (7...10).contains(g.zoomTicks) && g.rotateTicks == 0 && g.swipeTicks == 0,
              "zoom \(g.zoomTicks), rotate \(g.rotateTicks), swipe \(g.swipeTicks)")

        g = GestureEffect()
        for i in 0...60 {
            let y = 20 + 30 * Double(i) / 60
            g.process([finger(1, cx - 8, y), finger(2, cx + 8, y + 0.5 * sin(Double(i)))], now: Double(i) * 0.008, surface: surface, play: false)
        }
        check("two-finger scroll gives no zoom/rotate ticks", g.zoomTicks == 0 && g.rotateTicks == 0,
              "zoom \(g.zoomTicks), rotate \(g.rotateTicks)")

        g = GestureEffect()
        for i in 0...60 {
            let a = Double.pi / 2 * Double(i) / 60
            let r = 15.0
            g.process([finger(1, cx - r * cos(a), cy - r * sin(a)), finger(2, cx + r * cos(a), cy + r * sin(a))],
                      now: Double(i) * 0.008, surface: surface, play: false)
        }
        check("rotate 90° gives ~5 rotate ticks", (4...6).contains(g.rotateTicks) && g.zoomTicks == 0,
              "rotate \(g.rotateTicks), zoom \(g.zoomTicks)")

        g = GestureEffect()
        g.meaning = { _, _ in .pages }          // not tied to this Mac's desktops and settings
        g.desktopPosition = { nil }
        var t = 0.0
        for round in 0..<2 {
            for i in 0...40 {
                let dx = -40 * Double(i) / 40
                g.process([finger(1, 50 + dx, 30), finger(2, 62 + dx, 34), finger(3, 74 + dx, 30)], now: t, surface: surface, play: false)
                t += 0.008
            }
            for _ in 0..<30 { g.process([], now: t, surface: surface, play: false); t += 0.008 }
            _ = round
        }
        check("two 3-finger swipes give 2 thumps", g.swipeTicks == 2, "swipe \(g.swipeTicks)")

        // Pointing with a resting thumb: the system is moving the pointer, so it is not a pinch.
        g = GestureEffect()
        let pointing = InputActivity()
        g.activity = pointing
        for i in 0...60 {
            let t = Double(i) * 0.008
            pointing.pointerMoved(at: t)
            g.process([finger(1, 40, 10), finger(2, 70 + 25 * Double(i) / 60, 40 + 20 * Double(i) / 60)], now: t, surface: surface, play: false)
        }
        check("pointing with a resting thumb gives no zoom/rotate ticks", g.zoomTicks == 0 && g.rotateTicks == 0,
              "zoom \(g.zoomTicks), rotate \(g.rotateTicks), vetoed \(g.vetoed)")

        // A brief cursor move just before a pinch must not kill the pinch.
        g = GestureEffect()
        let early = InputActivity()
        g.activity = early
        for t in [0.0, 0.008, 0.016] { early.pointerMoved(at: t) }
        for i in 0...60 {
            let d = 20 + 40 * Double(i) / 60
            g.process([finger(1, cx - d / 2, cy), finger(2, cx + d / 2, cy)], now: 0.02 + Double(i) * 0.008, surface: surface, play: false)
        }
        check("pinch right after a short cursor move still ticks", g.zoomTicks >= 6, "zoom \(g.zoomTicks), vetoed \(g.vetoed)")

        // Two-finger scroll with a resting thumb: three contacts, the centroid travels, the thumb does not.
        g = GestureEffect()
        g.activity = InputActivity()
        for i in 0...60 {
            let y = 20 + 30 * Double(i) / 60
            g.process([finger(1, 35, 8), finger(2, 60, y), finger(3, 75, y)], now: Double(i) * 0.008, surface: surface, play: false)
        }
        check("two-finger scroll with a resting thumb gives no thump", g.swipeTicks == 0,
              "swipe \(g.swipeTicks), vetoed \(g.vetoed)")

        g = GestureEffect()
        for i in 0...80 {
            let j = 3 * sin(Double(i) * 0.7)
            g.process([finger(1, 50 + j, 30), finger(2, 62 - j, 34), finger(3, 74 + j, 30 + j)], now: Double(i) * 0.008, surface: surface, play: false)
        }
        check("3-finger jitter gives nothing", g.swipeTicks == 0, "swipe \(g.swipeTicks)")
    }

    // MARK: edges

    /// Swipes against the trackpad settings and the list of desktops.
    private static func desktops() {
        check("desktop list: left goes to the next, right to the previous",
              Desktops.canMove(index: 0, count: 3, fingersMovedLeft: true) && !Desktops.canMove(index: 0, count: 3, fingersMovedLeft: false)
              && !Desktops.canMove(index: 2, count: 3, fingersMovedLeft: true))
        var s = Desktops.Settings()
        let defaults = Desktops.meaning(fingers: 3, horizontal: true, settings: s) == .desktops
            && Desktops.meaning(fingers: 4, horizontal: false, settings: s) == .missionControl
        s.threeFingerDrag = true; s.fourHorizontal = 0; s.threeHorizontal = 1
        let changed = Desktops.meaning(fingers: 3, horizontal: true, settings: s) == .nothing
            && Desktops.meaning(fingers: 4, horizontal: true, settings: s) == .nothing
        check("swipe meaning follows the trackpad settings", defaults && changed)

        func swipe(_ g: GestureEffect, dx: Double) {
            var t = 0.0
            for i in 0...40 {
                let x = dx * Double(i) / 40
                g.process([finger(1, 50 + x, 30), finger(2, 62 + x, 34), finger(3, 74 + x, 30)], now: t, surface: surface, play: false)
                t += 0.008
            }
            for _ in 0..<30 { g.process([], now: t, surface: surface, play: false); t += 0.008 }
        }
        var g = GestureEffect()
        g.activity = InputActivity()
        g.meaning = { _, _ in .desktops }
        g.desktopPosition = { (index: 2, count: 3) }
        swipe(g, dx: -40)
        check("swipe towards a desktop that doesn't exist knocks like a wall", g.swipeTicks == 0 && g.wallKnocks == 1,
              "thumps \(g.swipeTicks), wall \(g.wallKnocks)")
        g = GestureEffect()
        g.activity = InputActivity()
        g.meaning = { _, _ in .desktops }
        g.desktopPosition = { (index: 0, count: 3) }
        swipe(g, dx: -40)
        check("swipe to the next desktop thumps", g.swipeTicks == 1 && g.wallKnocks == 0, "thumps \(g.swipeTicks), wall \(g.wallKnocks)")
        g = GestureEffect()
        g.activity = InputActivity()
        g.meaning = { _, _ in .nothing }
        swipe(g, dx: -40)
        check("a swipe that is off in the settings does nothing", g.swipeTicks == 0 && g.wallKnocks == 0)
    }

    /// The page-end check on fake page elements.
    private static func scrollEnd() {
        final class Fake {
            var frame: CGRect; var area: Fake?; var role: String
            var parent: Fake?          // strong: tests build small trees and drop them
            var children: [Fake] = []
            var scrollValue: Double?
            init(_ f: CGRect, area: Fake? = nil, role: String = "AXStaticText") { frame = f; self.area = area; self.role = role }
            @discardableResult func add(_ kids: [Fake]) -> Fake { for k in kids { k.parent = self; children.append(k) }; return self }
        }
        func probe(window: CGRect, _ elements: [Fake], header: Fake? = nil) -> ScrollMotionProbe {
            let p = ScrollMotionProbe()
            let windowObject = Fake(window)
            p.reader = ScrollMotionProbe.Reader(
                element: { point in
                    if let header, header.frame.contains(point) { return header }
                    return elements.first { $0.frame.contains(point) }
                },
                frame: { ($0 as? Fake)?.frame },
                window: { _ in windowObject },
                same: { $0 === $1 },
                area: { ($0 as? Fake)?.area ?? windowObject },
                role: { ($0 as? Fake)?.role },
                parent: { ($0 as? Fake)?.parent },
                children: { e, fromEnd, n in
                    let kids = (e as? Fake)?.children ?? []
                    return Array(fromEnd ? kids.reversed().prefix(n) : kids.prefix(n))
                },
                verticalScroll: { ($0 as? Fake)?.scrollValue })
            return p
        }
        func page(x: Double = 0, area: Fake? = nil, role: String = "AXStaticText") -> [Fake] {
            (0..<40).map { Fake(CGRect(x: x, y: Double($0) * 60, width: 800, height: 60), area: area, role: role) }
        }
        func shift(_ items: [Fake], by dy: Double) { for e in items { e.frame.origin.y += dy } }
        func verdict(_ o: ScrollMotionProbe.Outcome) -> ScrollMotionProbe.State? { if case .verdict(let v) = o { return v } else { return nil } }
        let window = CGRect(x: 0, y: 0, width: 800, height: 900)
        let pointer = CGPoint(x: 400, y: 300)
        var t = 100.0
        /// One look `dt` seconds after the previous one; `dy` is everything scrolled since the last verdict.
        func look(_ p: ScrollMotionProbe, _ dy: Double, at point: CGPoint = pointer, after dt: Double = 0.06) -> ScrollMotionProbe.Outcome {
            t += dt
            return p.look(scrolled: CGVector(dx: 0, dy: dy), at: point, now: t)
        }
        func isWait(_ o: ScrollMotionProbe.Outcome) -> Bool { if case .wait = o { return true } else { return false } }

        var items = page()
        var p = probe(window: window, items)
        _ = look(p, 0)                                            // anchors
        shift(items, by: -40)
        var outcome = look(p, -40)
        check("page that follows the fingers counts as moving", verdict(outcome) == .moving)
        outcome = look(p, -40)                                    // then nothing moves...
        check("a page that just stopped is not judged at once", isWait(outcome))
        outcome = look(p, -120, after: 1.0)                       // ...for a whole second of pushing
        check("end of the page counts as stuck", verdict(outcome) == .stuck)

        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        shift(items, by: -40)
        _ = look(p, -40)
        shift(items, by: -12)                                     // rubber band: a fraction of the scroll
        outcome = look(p, -120, after: 1.0)
        check("rubber-band stretch at the end counts as stuck", verdict(outcome) == .stuck)

        // Already at the end when the push starts (a chat sitting at its bottom): nothing ever moves.
        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        var waited = 0.0
        var since = 0.0
        outcome = .wait
        while isWait(outcome) && waited < 2 { since -= 24; waited += 0.06; outcome = look(p, since) }
        check("a page already at its end goes quiet within a second", verdict(outcome) == .stuck && waited <= 0.9,
              String(format: "%@ after %.2f s", "\(outcome)", waited))

        // Short flicks at the end of a page: a fifth of a second of fingers, then a pause (the glide
        // isn't looked at here). The wait carries over from one flick to the next.
        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        var flicks = 0
        since = 0
        outcome = .wait
        flicking: while flicks < 8 {
            flicks += 1
            for _ in 0..<4 {
                since -= 24
                outcome = look(p, since)
                if verdict(outcome) != nil { break flicking }
            }
            t += 0.6
            if case .anchored = p.restart(at: pointer, now: t) { since = 0 }
        }
        check("short flicks at the end of a page add up to stuck", verdict(outcome) == .stuck && flicks <= 4, "\(flicks) flicks")

        // A canvas or a big pane can scroll its insides without its element moving: keep ticking.
        let canvas = Fake(CGRect(x: 0, y: 100, width: 800, height: 500), role: "AXGroup")
        p = probe(window: window, [canvas])
        _ = look(p, 0)
        outcome = look(p, -120, after: 1.0)
        check("a canvas that never moved keeps ticking", verdict(outcome) == .unknown)
        let editor = Fake(CGRect(x: 0, y: 100, width: 800, height: 300), role: "AXTextArea")
        p = probe(window: window, [editor])
        _ = look(p, 0)
        outcome = look(p, -120, after: 1.0)
        check("a text area that never moved keeps ticking", verdict(outcome) == .unknown)
        let block = Fake(CGRect(x: 0, y: 250, width: 800, height: 120), role: "AXGroup")
        p = probe(window: window, [block])
        _ = look(p, 0)
        outcome = look(p, -120, after: 1.0)
        check("a small block of page content that never moved goes quiet", verdict(outcome) == .stuck)

        items = page()
        let header = Fake(CGRect(x: 0, y: 250, width: 800, height: 100))   // pinned under the pointer
        p = probe(window: window, items, header: header)
        _ = look(p, 0)
        shift(items, by: -40)
        outcome = look(p, -40)
        check("page scrolling under a pinned header still counts as moving", verdict(outcome) == .moving)

        // Chromium refreshes positions about every 0.36 s while the page scrolls on.
        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        var verdicts: [ScrollMotionProbe.State] = []
        since = 0
        for step in 1...24 {
            since -= 24
            if step % 6 == 0 { shift(items, by: since) }          // the batch arrives
            let o = look(p, since)
            if let v = verdict(o) { verdicts.append(v); since = 0 }
        }
        check("batched position updates (Chromium) never read as stuck", !verdicts.contains(.stuck) && verdicts.contains(.moving),
              "\(verdicts)")

        // The same, flicked: the page moves only while the fingers are on it, and its batches land
        // anywhere, often in the pause between two flicks. Big and small flicks, short and long pauses.
        for (step, pause) in [(24.0, 0.6), (8.0, 1.0), (8.0, 0.45)] {
            items = page()
            p = probe(window: window, items)
            var real = 0.0, shown = 0.0, nextBatch = t + 0.36
            func sync() { while t >= nextBatch { shift(items, by: real - shown); shown = real; nextBatch += 0.36 } }
            _ = look(p, 0)
            verdicts = []
            since = 0
            for _ in 0..<12 {
                for _ in 0..<4 {
                    real -= step; since -= step
                    t += 0.06; sync()
                    let o = p.look(scrolled: CGVector(dx: 0, dy: since), at: pointer, now: t)
                    if let v = verdict(o) { verdicts.append(v); since = 0 }
                    if case .anchored = o { since = 0 }
                }
                t += pause; sync()
                if case .anchored = p.restart(at: pointer, now: t) { since = 0 }
            }
            check("flicking a Chromium page mid-way never reads as stuck (\(Int(step)) pt, \(pause) s apart)",
                  !verdicts.contains(.stuck) && verdicts.contains(.moving), "\(verdicts.map { "\($0)" })")
        }

        // A pause after a move doesn't count as standing still: the next flick waits for the late batch.
        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        shift(items, by: -40)
        _ = look(p, -40)                                          // moving
        t += 2.0
        let carried = p.restart(at: pointer, now: t)
        var early: [String] = []
        since = 0
        for _ in 0..<5 { since -= 24; let o = look(p, since); if !isWait(o) { early.append("\(o)") } }
        shift(items, by: since)                                   // the batch arrives 0.3 s in
        outcome = look(p, since - 24)
        check("a pause between flicks isn't counted as the page standing still",
              { if case .kept = carried { return true } else { return false } }() && early.isEmpty && verdict(outcome) == .moving,
              "restart \(carried), early \(early), then \(outcome)")

        // AppKit and Safari refresh at once: Thrum learns that and answers within a fifth of a second.
        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        for _ in 0..<12 { shift(items, by: -24); _ = look(p, -24) }
        waited = 0
        since = 0
        outcome = .wait
        while isWait(outcome) && waited < 2 { since -= 24; waited += 0.06; outcome = look(p, since) }
        check("a page that refreshes at once is judged stuck within 0.2 s", verdict(outcome) == .stuck && waited <= 0.21,
              String(format: "%.2f s", waited))
        for _ in 0..<10 { since -= 24; outcome = look(p, since); if verdict(outcome) != nil { since = 0 } }   // keeps pushing
        shift(items, by: 24)                                      // then scrolls back up
        outcome = look(p, 24)
        check("scrolling back from the end moves again", verdict(outcome) == .moving)
        for _ in 0..<3 { shift(items, by: 24); _ = look(p, 24) }
        waited = 0; since = 0; outcome = .wait
        while isWait(outcome) && waited < 2 { since += 24; waited += 0.06; outcome = look(p, since) }
        check("hitting the end again is still quick", verdict(outcome) == .stuck && waited <= 0.21, String(format: "%.2f s", waited))

        // Stuck at the end of one page, then a new gesture over another one.
        let areaA = Fake(window), areaB = Fake(window)
        let pageA = page(area: areaA)
        let pageB = page(x: 900, area: areaB)
        p = probe(window: window, pageA + pageB)
        _ = look(p, 0)
        for _ in 0..<4 { shift(pageA, by: -24); _ = look(p, -24) }   // A follows at once...
        since = 0
        outcome = .wait
        while isWait(outcome) { since -= 24; outcome = look(p, since) }
        check("first page is stuck at its end", verdict(outcome) == .stuck)
        let other = CGPoint(x: 1300, y: 300)
        t += 0.5
        _ = p.restart(at: other, now: t)
        outcome = look(p, -60, at: other, after: 0.3)
        check("another page isn't judged as fast as the first one", isWait(outcome))
        shift(pageB, by: -40)
        outcome = look(p, -40, at: other)
        check("a new gesture over another page starts afresh", verdict(outcome) == .moving)

        // A rubber band that lets go between two pushes at the end is still the same push.
        items = page()
        p = probe(window: window, items)
        _ = look(p, 0)
        for _ in 0..<4 { shift(items, by: -24); _ = look(p, -24) }   // follows at once
        var stretch = 0.0
        since = 0
        outcome = .wait
        while isWait(outcome) { since -= 24; shift(items, by: -3); stretch += 3; outcome = look(p, since) }
        shift(items, by: stretch)                                 // fingers off: it snaps back
        t += 0.4
        let afterBand = p.restart(at: pointer, now: t)
        check("a rubber band letting go between pushes keeps the end",
              verdict(outcome) == .stuck && { if case .kept = afterBand { return true } else { return false } }(), "\(afterBand)")

        // The way ScrollEffect drives it (began, scrolled, current), on a page whose positions arrive
        // 0.36 s late, as in Chrome and Electron apps.
        do {
            let chat = page()
            let other = page(x: 900, area: Fake(window))
            let p = probe(window: window, chat + other)
            p.assumeTrusted = true
            let stops = NSLock()
            var stopCount = 0
            p.onStuck = { stops.lock(); stopCount += 1; stops.unlock() }
            func stopsSoFar() -> Int { stops.lock(); defer { stops.unlock() }; return stopCount }
            var now = 500.0
            var real = 0.0, shown = 0.0, nextBatch = now + 0.36
            func sync() { while now >= nextBatch { shift(chat, by: real - shown); shown = real; nextBatch += 0.36 } }
            /// The fingers move `dy` every 10 ms for `seconds`; the page follows only if `follow`.
            func push(_ dy: Double, seconds: Double, follow: Bool, at point: CGPoint = pointer) {
                for _ in 0..<Int((seconds * 100).rounded()) {
                    now += 0.01
                    if follow { real += dy }
                    sync()
                    p.scrolled(dx: 0, dy: dy, at: point, now: now)
                    p.settle()
                }
            }
            p.began(at: pointer, now: now); p.settle()
            push(-4, seconds: 1.6, follow: false)                 // a chat already at its bottom
            check("through the app: pushing at the bottom goes quiet", p.current == .stuck, "\(p.current)")
            now += 0.5; sync()
            p.began(at: pointer, now: now); p.settle()
            check("through the app: pushing again stays quiet", p.current == .stuck, "\(p.current)")
            let stopsBefore = stopsSoFar()
            nextBatch = now + 0.36                                // first batch 0.36 s after the turn
            push(4, seconds: 0.05, follow: true)                  // back up: 20 pt
            let afterTurn = p.current
            push(4, seconds: 0.25, follow: true)                  // the batch is still on its way
            let stopsBeforeBatch = stopsSoFar() - stopsBefore
            push(4, seconds: 0.3, follow: true)
            check("through the app: scrolling back up from the bottom ticks at once", afterTurn != .stuck, "\(afterTurn)")
            check("through the app: no false stop while the positions are late", stopsBeforeBatch == 0, "\(stopsBeforeBatch) stops")
            check("through the app: and it reads as moving once they arrive", p.current == .moving, "\(p.current)")

            push(-4, seconds: 0.4, follow: true)                  // down to the bottom again...
            push(-4, seconds: 1.2, follow: false)                 // ...and on against it
            let stuckAgain = p.current
            now += 0.5
            let elsewhere = CGPoint(x: 1300, y: 300)
            p.began(at: elsewhere, now: now); p.settle()
            check("through the app: the end of one page doesn't mute a scroll on another",
                  stuckAgain == .stuck && p.current != .stuck, "\(stuckAgain) → \(p.current)")
        }

        // Ends read from the page's structure, before any motion: a chat whose list box fills its
        // scroller, with room under the last message for the message box.
        do {
            func chat(lastBottom: Double, bubble: Bool = false) -> (probe: ScrollMotionProbe, hit: Fake, list: Fake, last: Fake) {
                let scroller = Fake(window, role: "AXGroup")
                let list = Fake(window, role: "AXGroup")
                let older = Fake(CGRect(x: 0, y: 0, width: 800, height: 400), role: "AXGroup")      // clipped at the top
                let last = Fake(CGRect(x: 0, y: lastBottom - 300, width: 800, height: 300), role: "AXGroup")
                let text = Fake(CGRect(x: 40, y: lastBottom - 250, width: 700, height: 40))
                if bubble {
                    // A tall message with padding inside, not filling anything: not the pane.
                    let inner = Fake(CGRect(x: 40, y: lastBottom - 290, width: 700, height: 100))
                    last.add([inner])
                } else {
                    last.add([text])
                }
                // A sentinel right after the last message and an overlay hung at the end of the list,
                // wider than it, as some Electron chat apps have.
                let sentinel = Fake(CGRect(x: 0, y: lastBottom, width: 800, height: 1), role: "AXGroup")
                let overlay = Fake(CGRect(x: 400, y: 0, width: 1000, height: 1), role: "AXGroup")
                list.add([older, last, sentinel, overlay])
                scroller.add([list])
                let p = probe(window: window, [text, last, older, list])
                p.assumeTrusted = true
                return (p, bubble ? last.children[0] : text, list, last)
            }
            func pushed(_ p: ScrollMotionProbe, _ dy: Double, at point: CGPoint, events: Int = 3) -> ScrollMotionProbe.State {
                var now = 900.0
                p.began(at: point, now: now); p.settle()
                for _ in 0..<events { now += 0.01; p.scrolled(dx: 0, dy: dy, at: point, now: now) }
                p.settle()
                return p.current
            }
            var c = chat(lastBottom: 700)
            let inMessage = CGPoint(x: 400, y: 470)
            check("structure: a chat at its bottom goes quiet before the first tick (12 pt)",
                  pushed(c.probe, -4, at: inMessage) == .stuck, "\(c.probe.current)")
            c = chat(lastBottom: 700)
            check("structure: pushing up from the bottom still ticks", pushed(c.probe, 4, at: inMessage) != .stuck, "\(c.probe.current)")
            c = chat(lastBottom: 900)                                       // the last message runs to the edge
            check("structure: content reaching the edge isn't taken for the bottom",
                  pushed(c.probe, -4, at: CGPoint(x: 400, y: 670)) != .stuck, "\(c.probe.current)")
            c = chat(lastBottom: 900, bubble: true)
            check("structure: padding inside a tall message isn't taken for the bottom",
                  pushed(c.probe, -4, at: CGPoint(x: 400, y: 640)) != .stuck, "\(c.probe.current)")

            c = chat(lastBottom: 700)                                       // learns the 200 pt under the last message
            _ = c.probe.findEnds(at: inMessage)
            c.last.frame.origin.y += 150                                    // scrolled up 150: 50 pt left under it
            for k in c.last.children { k.frame.origin.y += 150 }
            let up150 = c.probe.findEnds(at: CGPoint(x: 400, y: 620))
            check("structure: a little above the bottom reads as not at the bottom (padding learned)",
                  up150?.ends.bottom == false, "\(String(describing: up150?.ends))")

            c = chat(lastBottom: 700)
            c.last.frame = CGRect(x: 0, y: 0, width: 0, height: 0)          // not placed
            let unplaced = c.probe.findEnds(at: CGPoint(x: 400, y: 470))
            check("structure: content without a place can't tell", unplaced?.ends.bottom == nil, "\(String(describing: unplaced?.ends))")

            let area = Fake(window, role: "AXScrollArea")
            area.scrollValue = 1.0
            let row = Fake(CGRect(x: 0, y: 300, width: 800, height: 24))
            area.add([row])
            let ap = probe(window: window, [row])
            ap.assumeTrusted = true
            check("structure: a scroll area's bar at the end means the bottom", ap.findEnds(at: CGPoint(x: 400, y: 310))?.ends == ScrollMotionProbe.Ends(bottom: true, top: false))

            // A layout that fools the structure: it says "bottom", but the page moves with the fingers.
            c = chat(lastBottom: 700)
            var t2 = 1000.0
            c.probe.began(at: inMessage, now: t2); c.probe.settle()
            var fooledFirst: ScrollMotionProbe.State = .unknown
            for i in 0..<30 {
                t2 += 0.01
                for e in [c.last] + c.last.children { e.frame.origin.y -= 4 }     // it does move
                c.probe.scrolled(dx: 0, dy: -4, at: inMessage, now: t2)
                c.probe.settle()
                if i == 3 { fooledFirst = c.probe.current }
            }
            check("structure: a page that moves anyway overrules it and ticks again",
                  fooledFirst == .stuck && c.probe.current == .moving, "\(fooledFirst) → \(c.probe.current)")

            // Read while the page rests after one gesture, known at the very first event of the next.
            c = chat(lastBottom: 700)
            c.probe.prefetchEnds(at: inMessage, after: 0)
            usleep(80_000); c.probe.settle()
            c.probe.began(at: inMessage, now: 950)
            c.probe.scrolled(dx: 0, dy: -12, at: inMessage, now: 950.01)
            let first = c.probe.current
            c.probe.settle()
            check("structure: a push at the bottom right after a rest is quiet from its first event", first == .stuck, "\(first)")
        }

        let wall = Fake(window)
        p = probe(window: window, [wall])
        outcome = look(p, 0)
        check("a window-sized container is never used to judge", { if case .lost = outcome { return true } else { return false } }())
    }

    private static func edges() {
        let screens = [NSRect(x: 0, y: 0, width: 1512, height: 982), NSRect(x: 1512, y: 0, width: 1920, height: 1080)]
        let e = EdgeEffect()
        func move(_ x: Double, _ y: Double) { e.cursorMoved(NSPoint(x: x, y: y), screens: screens, play: false) }
        move(700, 500); move(300, 500); move(0.2, 500)
        check("hitting the left wall knocks once", e.hits == 1, "hits \(e.hits)")
        move(0, 520); move(0, 480)
        check("pushing along the wall does not repeat", e.hits == 1, "hits \(e.hits)")
        move(100, 500); move(0.5, 400)
        check("leaving and coming back knocks again", e.hits == 2, "hits \(e.hits)")
        move(1511.9, 500); move(1513, 500)
        check("edge shared with another display is not a wall", e.hits == 2, "hits \(e.hits)")
        move(2000, 900); move(2000, 1079.5)
        check("top of the second display is a wall", e.hits == 3, "hits \(e.hits)")
        move(300, 500); move(0.1, 981.8)
        check("corner knocks once", e.hits == 4, "hits \(e.hits)")
    }

    // MARK: beats

    private static func beats() {
        let rate = 48000.0
        let seconds = 8.0
        var x = [Float](repeating: 0, count: Int(rate * seconds))
        var rng = SystemRandomNumberGenerator()
        func noise() -> Float { Float.random(in: -1...1, using: &rng) }
        var kickTimes: [Double] = []
        for n in 0..<16 {
            let t0 = 0.25 + 0.5 * Double(n)
            kickTimes.append(t0)
            var phase = 0.0
            for k in 0..<Int(0.3 * rate) {
                let tau = Double(k) / rate
                let f = 50 + 90 * exp(-tau / 0.025)
                phase += 2 * Double.pi * f / rate
                let i = Int(t0 * rate) + k
                if i < x.count { x[i] += Float(0.8 * sin(phase) * exp(-tau / 0.09)) }
            }
        }
        for n in 0..<16 { // off-beat hats
            let t0 = 0.5 + 0.5 * Double(n)
            for k in 0..<Int(0.06 * rate) {
                let i = Int(t0 * rate) + k
                if i < x.count { x[i] += 0.25 * noise() * Float(exp(-Double(k) / rate / 0.015)) }
            }
        }
        for n in 0..<8 { // snares on 2 and 4
            let t0 = 0.75 + 1.0 * Double(n)
            for k in 0..<Int(0.2 * rate) {
                let tau = Double(k) / rate
                let i = Int(t0 * rate) + k
                if i < x.count { x[i] += Float(0.45 * Double(noise()) * exp(-tau / 0.05) + 0.25 * sin(2 * .pi * 190 * tau) * exp(-tau / 0.04)) }
            }
        }
        for i in 0..<x.count { x[i] += Float(0.05 * sin(2 * .pi * 220 * Double(i) / rate)) + 0.01 * noise() }

        let detector = BeatDetector(sampleRate: rate)
        var hits: [BeatDetector.Hit] = []
        x.withUnsafeBufferPointer { buf in
            var offset = 0
            while offset < buf.count {   // feed in 512-sample blocks like the live tap
                let n = min(512, buf.count - offset)
                detector.process(buf.baseAddress! + offset, count: n) { hits.append($0) }
                offset += n
            }
        }
        let kicks = hits.filter { $0.kind == .kick }
        let matched = kickTimes.filter { t in kicks.contains { abs($0.time - t) < 0.02 } }.count
        let false_ = kicks.filter { k in !kickTimes.contains { abs(k.time - $0) < 0.02 } }.count
        let errors = kickTimes.compactMap { t in kicks.map { abs($0.time - t) }.min() }.filter { $0 < 0.05 }
        let meanError = errors.isEmpty ? 0 : errors.reduce(0, +) / Double(errors.count) * 1000
        check("drum loop: kicks found", matched >= 14, "\(matched)/16 within 20 ms, mean error \(String(format: "%.1f", meanError)) ms")
        check("drum loop: few false kicks", false_ <= 3, "\(false_) false (snares/hats taken for kicks)")
        let snares = hits.filter { $0.kind == .snare }.count
        check("drum loop: snare band hears hats/snares", snares >= 12, "\(snares) hits")

        let quiet = BeatDetector(sampleRate: rate)
        var silent = [Float](repeating: 0, count: Int(rate * 3))
        for i in 0..<silent.count { silent[i] = 0.0002 * noise() }
        var quietHits = 0
        silent.withUnsafeBufferPointer { quiet.process($0.baseAddress!, count: $0.count) { _ in quietHits += 1 } }
        check("near-silence gives no hits", quietHits == 0, "\(quietHits) hits")
    }

    // MARK: hardware-free checks of the framework and icons

    private static func partials() {
        let rate = 48000.0
        let analyzer = PartialAnalyzer(sampleRate: rate)
        let freqs = [261.6, 329.6, 392.0], amps = [0.4, 0.2, 0.1]
        var x = [Float](repeating: 0, count: analyzer.size)
        for i in 0..<x.count {
            let t = Double(i) / rate
            var sum = 0.0
            for j in 0..<freqs.count { sum += amps[j] * sin(2 * Double.pi * freqs[j] * t) }
            x[i] = Float(sum)
        }
        let found: [SpeakerTone] = x.withUnsafeBufferPointer { analyzer.partials($0.baseAddress!) }
        var ok = found.count >= 3
        if ok {
            for j in 0..<3 {
                let level: Double = found[j].amp / analyzer.gain
                if abs(found[j].hz - freqs[j]) >= 3 || abs(level - amps[j]) >= amps[j] * 0.15 { ok = false }
            }
        }
        check("speaker analyzer finds a C chord (pitch ±3 Hz, level ±15%)", ok,
              found.prefix(3).map { String(format: "%.1f Hz %.2f", $0.hz, $0.amp / analyzer.gain) }.joined(separator: ", "))
        let units = TrackpadSpeaker.periodUnits(440)
        check("440 Hz maps to the actuator grid", units == 55, "\(units) units → \(String(format: "%.1f", 24000.0 / Double(units))) Hz")
    }

    /// "Ode to Joy" with harmonics, over a quiet chord and noise: the tracker should name the notes.
    private static func melody() {
        let rate = 48000.0
        let beat = 0.3
        var x = [Float]()
        var truth: [(start: Int, end: Int, midi: Int)] = []
        var rng = SystemRandomNumberGenerator()
        let tune: [(midi: Int, beats: Double)] = [(76, 1), (76, 1), (77, 1), (79, 1), (79, 1), (77, 1), (76, 1), (74, 1),
                                                  (72, 1), (72, 1), (74, 1), (76, 1), (76, 1.5), (74, 0.5), (74, 2)]
        for note in tune {
            let n = Int(note.beats * beat * rate)
            let f = 440 * pow(2, Double(note.midi - 69) / 12)
            truth.append((x.count, x.count + n, note.midi))
            for i in 0..<n {
                let t = Double(i) / rate
                let envelope = min(1, t / 0.01) * exp(-t / 0.8)
                var v = 0.0
                for (h, a) in [(1.0, 0.25), (2.0, 0.12), (3.0, 0.07), (4.0, 0.04)] { v += a * sin(2 * .pi * f * h * t) }
                x.append(Float(v * envelope))
            }
        }
        for i in 0..<x.count {   // a C major chord a little quieter than the tune, plus noise
            let t = Double(i) / rate
            var chord = 0.0
            for f in [130.81, 164.81, 196.0] { chord += 0.05 * sin(2 * .pi * f * t) + 0.025 * sin(4 * .pi * f * t) }
            x[i] += Float(chord) + 0.004 * Float.random(in: -1...1, using: &rng)
        }
        let tracker = MelodyTracker(sampleRate: rate)
        let notes = tracker.notes(for: x, hopMS: 8)
        var counted = 0, right = 0
        for (i, note) in notes.enumerated() {
            let sample = Int(Double(i) * 0.008 * rate)
            guard let span = truth.first(where: { sample >= $0.start + Int(0.06 * rate) && sample < $0.end }) else { continue }
            counted += 1
            if note?.midi == span.midi { right += 1 }
        }
        let share = Double(right) / Double(max(counted, 1))
        check("melody tracker follows a tune over a chord", share > 0.85, String(format: "%.0f%% of frames on the right note", share * 100))
    }

    private static func versions() {
        let ok = Updater.isNewer("1.10", than: "1.9") && !Updater.isNewer("1.0", than: "1.0.0")
            && Updater.isNewer("2", than: "1.9.9") && !Updater.isNewer("1.2", than: "1.10")
        check("update check compares versions as numbers", ok)
    }

    private static func strengthMapping() {
        for wave in [Waveform.tick, .tap, .thump] {
            let levels = stride(from: 0.2, through: 2.0, by: 0.1).map { HapticEngine.intensity(for: wave, strength: $0) }
            let amplitudes = levels.map { min(70, max(14, Double($0) * wave.amplitude)) }
            let monotonic = zip(amplitudes, amplitudes.dropFirst()).allSatisfy { $0 < $1 + 1e-9 }
            let distinct = Set(amplitudes.map { Int($0 * 10) }).count
            check("strength slider moves \(wave.key) over 14...\(Int(min(70, 2 * wave.amplitude)))", monotonic && distinct >= 15 && abs(amplitudes.first! - 14) < 0.5,
                  String(format: "%.0f → %.0f, %d steps", amplitudes.first!, amplitudes.last!, distinct))
        }
    }

    private static func waveforms() {
        guard MT.hapticsAvailable else {
            check("MultitouchSupport haptic functions present", false)
            return
        }
        for wave in Waveform.presets {
            let built = MT.makeActuation(wave.dictionary) != nil
            check("waveform \(wave.key) builds", built)
        }
        let devices = MT.actuatorDevices()
        if devices.isEmpty {
            print("SKIP  actuator device present  — no Force Touch trackpad on this Mac")
        } else {
            check("actuator device present", true, devices.map(\.description).joined(separator: "; "))
        }
    }

    private static func icons() {
        for name in ["hand.point.up.braille", "hand.point.up.braille.fill"] {
            check("menu bar icon \(name)", NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
        }
    }
}
