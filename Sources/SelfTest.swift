import AppKit
import Carbon.HIToolbox

/// `--selftest`: checks the logic that does not need a finger: gesture math, screen edges,
/// the beat detector on a synthetic drum loop, waveform building, menu bar icons.
enum SelfTest {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  — \(detail)")")
        if !ok { failures += 1 }
    }

    static func run() -> Int32 {
        // A line at a time, so a check that stops the app leaves every line before it in the log.
        setvbuf(stdout, nil, _IOLBF, 0)
        Log.echo = false
        Log.toFile = false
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
        sand()
        press()
        zones()
        zonesPreviewDebt()
        zonesZeroStart()
        zonesSwitchOffRace()
        zonesHotkey()
        zonesEditorPreview()
        zonesLockKnockAfterPause()
        zonesStartRange()
        zonesGameToGame()
        zonesNewSetWhileOn()
        zonesEditorModifiers()
        zonesFrom111()
        zoneAppsClashes()
        audioRetries()
        trackpadsComeAndGo()
        junkFrames()
        updates()
        motorBudget()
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

        // Accessibility taken away while the last verdict was "the end": nothing can update the verdict without
        // access, so it must not stay, or scrolling would be quiet for the rest of the session.
        do {
            let p = probe(window: window, page())
            p.assumeTrusted = true
            var now = 800.0
            p.began(at: pointer, now: now); p.settle()
            for _ in 0..<160 { now += 0.01; p.scrolled(dx: 0, dy: -4, at: pointer, now: now); p.settle() }
            let before = p.current
            p.assumeTrusted = false
            p.trustCheck = { false }
            now += 0.01
            p.scrolled(dx: 0, dy: -4, at: pointer, now: now)
            check("scroll: taking Accessibility away at a page end lets the ticks back",
                  before == .stuck && p.current != .stuck, "\(before) → \(p.current)")
        }

        // Without Accessibility the system is asked at most every 2 s, not on every scroll event.
        do {
            let p = probe(window: window, page())
            var asks = 0
            p.trustCheck = { asks += 1; return false }
            var now = 900.0
            for _ in 0..<120 { now += 1.0 / 120; p.scrolled(dx: 0, dy: -4, at: pointer, now: now) }
            let inASecond = asks
            now += 2.5
            p.scrolled(dx: 0, dy: -4, at: pointer, now: now)
            check("scroll: without Accessibility the permission is asked at most every 2 s", inASecond == 1 && asks == 2,
                  "\(inASecond) asks in a second of scrolling, \(asks) after 2.5 s more")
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
        noMotor()
    }

    /// A Mac without a Force Touch motor (a Mac mini with a mouse, a Magic Trackpad still off at login or after
    /// sleep): starting the engine, waking it and asking for a pulse must come back, not crash. Never touches the
    /// real motor: the engine gets an empty device list.
    private static func noMotor() {
        var looks = 0
        let engine = HapticEngine(devices: { looks += 1; return [] })
        engine.start()
        engine.drain()
        check("haptics: no motor, start comes back after one look", looks == 1, "\(looks) looks")
        engine.reset()
        engine.drain()
        check("haptics: no motor, waking comes back after one more look", looks == 2, "\(looks) looks")
        engine.playNow(.tick, strength: 1)
        engine.drain()
        let s = engine.stats
        check("haptics: no motor, a pulse fails quietly", s.sent == 0 && s.failed == 1, "sent \(s.sent), failed \(s.failed)")
        check("haptics: no motor, a pulse looks for one again", looks == 3, "\(looks) looks")
    }

    private static func icons() {
        for name in ["hand.point.up.braille", "hand.point.up.braille.fill"] {
            check("menu bar icon \(name)", NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil)
        }
    }

    // MARK: sand

    private static func sand() {
        // Pulses always win the stream's slot, and grains wait 24 ms behind them.
        var sched = StreamScheduler()
        check("sand: a knock goes out ahead of due grains", sched.next(now: 1.0, pending: .knock, grains: 3) == .pulse("knock"))
        check("sand: no grains right after a pulse", sched.next(now: 1.008, pending: nil, grains: 2) == .nothing)
        check("sand: grains resume after the duck", sched.next(now: 1.030, pending: nil, grains: 2) == .grains(2))
        check("sand: a tick never replaces a waiting knock", !StreamScheduler.replaces(.tick, .knock))
        check("sand: a thump replaces a waiting knock", StreamScheduler.replaces(.thump, .knock))
        check("sand: without a running stream pulses take the usual path", !TextureStream.shared.submit(.knock, intensity: 1))

        // One finger at 50 mm/s with the pointer following: about density × speed grains a second.
        func moving(_ t: SandTexture, from t0: Double, seconds: Double, mmPerS: Double, fingers: Int = 1,
                    pointerMoves: Bool = true, start: Double = 30) -> Double {
            var now = t0
            var x = start
            while now < t0 + seconds {
                x += mmPerS / 120
                var f = [finger(1, x, 30)]
                if fingers == 2 { f.append(finger(2, x, 50)) }
                t.fingerFrame(f, at: now, surface: surface)
                let p = NSPoint(x: pointerMoves ? x * 10 : 500, y: 300)
                t.pointerMoved(dx: mmPerS / 12, dy: 0, location: p, at: now)
                now += 1.0 / 120
            }
            return now
        }
        var t = SandTexture(); t.enabled = true; t.density = 1.5; t.strength = 1
        var now = moving(t, from: 0, seconds: 0.2, mmPerS: 50)
        let r = t.rate(at: now, scrolling: false)
        check("sand: 50 mm/s gives ~75 grains/s", r.map { (65...80).contains($0.lambda) } ?? false,
              r.map { String(format: "%.0f/s, intensity %.2f, speed %.0f mm/s", $0.lambda, $0.intensity, t.currentSpeed) } ?? "nil")
        check("sand: two-finger scroll is silent", t.rate(at: now, scrolling: true) == nil)
        t.buttonChanged(at: now)
        check("sand: silent around a click", t.rate(at: now + 0.01, scrolling: false) == nil)

        t = SandTexture(); t.enabled = true
        now = moving(t, from: 0, seconds: 0.2, mmPerS: 50, fingers: 2)
        check("sand: two fingers are silent", t.rate(at: now, scrolling: false) == nil)

        t = SandTexture(); t.enabled = true
        now = moving(t, from: 0, seconds: 0.2, mmPerS: 50, pointerMoves: false)
        check("sand: pinned at a screen edge is silent", t.rate(at: now, scrolling: false) == nil)

        // Pinned at a screen edge for a second while the finger keeps moving, the stream sleeps; the pointer coming
        // off the edge (the finger curving away without stopping) wakes it again.
        t = SandTexture(); t.enabled = true
        var wakes = 0
        t.onStart = { wakes += 1 }
        now = moving(t, from: 0, seconds: 0.3, mmPerS: 50)
        now = moving(t, from: now, seconds: 1.0, mmPerS: 50, pointerMoves: false, start: 45)
        now = moving(t, from: now, seconds: 0.3, mmPerS: 50, start: 95)
        check("sand: the pointer coming off a screen edge wakes the sand again", wakes == 2, "\(wakes) wakes")

        t = SandTexture(); t.enabled = true
        now = moving(t, from: 0, seconds: 0.2, mmPerS: 0.5)
        check("sand: a resting finger is silent", t.rate(at: now, scrolling: false) == nil)

        t = SandTexture(); t.enabled = true
        now = moving(t, from: 0, seconds: 0.2, mmPerS: 50)
        now = moving(t, from: now, seconds: 0.2, mmPerS: 0.5, start: 30 + 50 * 0.2)
        check("sand: stops when the finger stops", t.rate(at: now, scrolling: false) == nil)

        t = SandTexture(); t.enabled = true
        now = moving(t, from: 0, seconds: 0.3, mmPerS: 400)
        let fast = t.rate(at: now, scrolling: false)
        check("sand: capped at 300 grains/s", fast.map { $0.lambda <= SandTexture.maxRate && $0.intensity <= 1 } ?? false,
              fast.map { String(format: "%.0f/s, intensity %.2f", $0.lambda, $0.intensity) } ?? "nil")

        // Frames: at most 0.10 total amplitude, every grain inside the 8 ms frame.
        var worstSum = 0.0, worstEnd = 0.0
        for k in 0..<200 {
            let g = TextureStream.makeGrains(1 + k % 4, startIndex: k)
            worstSum = max(worstSum, g.reduce(0) { $0 + $1.amplitude })
            for grain in g { worstEnd = max(worstEnd, grain.delayMS + Double(grain.periods) * 1000 / grain.hz) }
        }
        check("sand: frame amplitude stays ≤ 0.10", worstSum <= TextureStream.maxFrameAmplitude + 1e-9, String(format: "%.3f", worstSum))
        check("sand: grains end inside the 8 ms frame", worstEnd <= 8.05, String(format: "%.2f ms", worstEnd))
        let draws = (0..<20000).map { _ in TextureStream.poisson(0.6) }
        let mean = Double(draws.reduce(0, +)) / Double(draws.count)
        check("sand: grain counts average out right", abs(mean - 0.6) < 0.03, String(format: "mean %.3f", mean))
    }


    // MARK: press travel

    private static func press() {
        func run(_ e: PressureEffect, _ trace: [(force: Float, x: Double)], from t0: Double = 0, fingers: Int = 1) -> Double {
            var t = t0
            for s in trace {
                var f = [Finger(id: 1, state: 4, x: Float(s.x / surface.width), y: 0.4, size: 1, pressure: s.force)]
                if fingers == 2 { f.append(Finger(id: 2, state: 4, x: 0.7, y: 0.4, size: 1, pressure: s.force)) }
                e.process(f, at: t, surface: surface)
                t += 1.0 / 120
            }
            return t
        }
        func ramp(_ a: Float, _ b: Float, ms: Double, x: Double = 60, dx: Double = 0) -> [(force: Float, x: Double)] {
            let n = max(2, Int(ms / 1000 * 120))
            return (0..<n).map { i in (a + (b - a) * Float(i) / Float(n - 1), x + dx * Double(i)) }
        }
        var count = 0
        var e = PressureEffect(); e.enabled = true; e.steps = 2; e.player = { _, _ in count += 1 }
        // An ordinary click: a light touch to the click in ~50 ms. No steps may smear into it.
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 160, ms: 50) + ramp(160, 0, ms: 60))
        check("press: an ordinary fast click plays no steps", count == 0, "\(count)")

        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 2; e.player = { _, _ in count += 1 }
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 125, ms: 500) + ramp(125, 0, ms: 200))
        check("press: a slow press plays both steps before the click", count == 2, "\(count)")

        // Three steps at ~400 units a second: the second is crossed while the first still waits to be confirmed.
        // Both play, one after the other (the third sits too close to the click to play at this speed).
        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 3; e.player = { _, _ in count += 1 }
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 120, ms: 275) + ramp(120, 120, ms: 200) + ramp(120, 0, ms: 200))
        check("press: a step crossed while another waits to be confirmed still plays", count == 2, "\(count) steps")

        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 2; e.player = { _, _ in count += 1 }
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 125, ms: 500, dx: 0.3) + ramp(125, 0, ms: 200))
        check("press: no steps while the finger slides", count == 0, "\(count)")

        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 2; e.player = { _, _ in count += 1 }
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 125, ms: 500) + ramp(125, 0, ms: 200), fingers: 2)
        check("press: two fingers play nothing", count == 0, "\(count)")

        // After the click: nothing until the deep click is calibrated, then two steps and a thud.
        var keys: [String] = []
        e = PressureEffect(); e.enabled = true; e.steps = 2; e.player = { w, _ in keys.append(w.key) }
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 130, ms: 60) + ramp(130, 400, ms: 500) + ramp(400, 0, ms: 200))
        check("press: no deep steps before calibration", keys.isEmpty, keys.joined(separator: " "))
        keys = []
        e = PressureEffect(); e.enabled = true; e.steps = 2; e.player = { w, _ in keys.append(w.key) }
        e.restoreDeep(340)
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 130, ms: 60) + ramp(130, 400, ms: 500) + ramp(400, 0, ms: 200))
        check("press: calibrated deep press gives two deep steps and a thud", keys == ["deepstep", "deepstep", "bass"], keys.joined(separator: " "))
        // The deep click close above the click (170 against 130): a quick deep press, ~1 100 units a second, crosses
        // the deep step and comes to the deep click before the step is confirmed. The thud is the last thing played;
        // the step after it would come out of order.
        keys = []
        e = PressureEffect(); e.enabled = true; e.steps = 1; e.player = { w, _ in keys.append(w.key) }
        e.restoreDeep(170)
        _ = run(e, ramp(10, 10, ms: 60) + ramp(10, 130, ms: 60) + ramp(130, 250, ms: 120) + ramp(250, 250, ms: 200) + ramp(250, 0, ms: 200))
        check("press: no deep step after the deep click's thud", keys.last == "bass", keys.joined(separator: " "))

        // Press travel switched off while steps wait to be confirmed: they don't play.
        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 3; e.player = { _, _ in count += 1 }
        let switchedOff = run(e, ramp(10, 10, ms: 60) + ramp(10, 97, ms: 218))
        let beforeOff = count
        e.enabled = false
        _ = run(e, ramp(97, 97, ms: 200) + ramp(97, 0, ms: 200), from: switchedOff)
        check("press: steps waiting when press travel is switched off don't play", count == beforeOff,
              "\(beforeOff) before switching off, \(count - beforeOff) after")
        // Switched off while only junk frames come, then on again at the same force: what waited is gone.
        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 3; e.player = { _, _ in count += 1 }
        var throughJunk = run(e, ramp(10, 10, ms: 60) + ramp(10, 97, ms: 218))
        let beforeJunk = count
        e.enabled = false
        throughJunk = run(e, ramp(.nan, .nan, ms: 100), from: throughJunk)
        e.enabled = true
        _ = run(e, ramp(97, 97, ms: 200) + ramp(97, 0, ms: 200), from: throughJunk)
        check("press: steps waiting when switched off don't play after junk frames either", count == beforeJunk,
              "\(beforeJunk) before switching off, \(count - beforeJunk) after")

        // Pressing again after easing off re-arms; holding still above a step doesn't repeat it.
        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 1; e.player = { _, _ in count += 1 }
        var t = run(e, ramp(10, 10, ms: 60) + ramp(10, 100, ms: 400) + ramp(100, 100, ms: 300))
        t = run(e, ramp(100, 30, ms: 200) + ramp(30, 100, ms: 400), from: t)
        check("press: one step per press, again after easing off", count == 2, "\(count)")

        // A junk frame in the middle of a press, then easing off a little and pressing past the step again: the
        // step it played stays played (only easing off below its rearm point plays it again).
        count = 0
        e = PressureEffect(); e.enabled = true; e.steps = 1; e.player = { _, _ in count += 1 }
        t = run(e, ramp(10, 10, ms: 60) + ramp(10, 100, ms: 400) + ramp(100, 100, ms: 100))
        let beforeJunkFrame = count
        t = run(e, ramp(.nan, .nan, ms: 10) + ramp(85, 85, ms: 50) + ramp(85, 100, ms: 300) + ramp(100, 0, ms: 200), from: t)
        check("press: a junk frame in a press doesn't play its step again", beforeJunkFrame == 1 && count == 1,
              "\(beforeJunkFrame) before the junk frame, \(count - beforeJunkFrame) after")

        // The click threshold comes from real clicks, low percentile, taps ignored.
        e = PressureEffect()
        for force: Float in [4, 124, 133, 150, 190, 300, 128, 140] {
            let at = run(e, [(force, 60)], from: t)
            e.noteClick(at: at - 1.0 / 120)
            t = at + 1
        }
        check("press: click threshold learned from clicks, taps ignored", (124...140).contains(e.clickThreshold) && e.clickSamples == 7,
              "\(e.clickThreshold) from \(e.clickSamples)")
        // While the game zones are on, clicks teach nothing: most are the zones' own, sent below the real click,
        // and each would pull the threshold lower.
        e = PressureEffect()
        e.setLearnsClicks(false, at: t)
        for force: Float in [100, 104, 108] {
            let at = run(e, [(force, 60)], from: t)
            e.noteClick(at: at - 1.0 / 120)
            t = at + 1
        }
        check("press: clicks while the game zones are on teach nothing", e.clickSamples == 0, "\(e.clickSamples) samples")
        // Right after the zones go off one of their own clicks may still be on its way: half a second more of nothing.
        e.setLearnsClicks(true, at: t)
        var at = run(e, [(150, 60)], from: t + 0.05)
        e.noteClick(at: at - 1.0 / 120)
        let tooSoon = e.clickSamples
        at = run(e, [(150, 60)], from: t + 1)
        e.noteClick(at: at - 1.0 / 120)
        check("press: half a second after the game zones go off clicks teach again, not sooner", tooSoon == 0 && e.clickSamples == 1,
              "\(tooSoon) samples at 50 ms, \(e.clickSamples) at 1 s")

        // Sand: at the usual pointing force nothing changes; pressing harder makes it stronger.
        let s = SandTexture(); s.enabled = true; s.density = 1.5; s.strength = 1; s.pressureCoupling = 0.5
        var now = 0.0, x = 30.0
        func slide(_ force: Float, _ seconds: Double) -> (lambda: Double, intensity: Double)? {
            var r: (lambda: Double, intensity: Double)?
            let end = now + seconds
            while now < end {
                x += 50.0 / 120
                s.fingerFrame([Finger(id: 1, state: 4, x: Float(x / surface.width), y: 0.4, size: 1, pressure: force)], at: now, surface: surface)
                s.pointerMoved(dx: 50.0 / 12, dy: 0, location: NSPoint(x: x * 10, y: 300), at: now)
                r = s.rate(at: now, scrolling: false) ?? r
                now += 1.0 / 120
            }
            return r
        }
        let usual = slide(30, 3)
        let hard = slide(120, 0.1)
        check("sand: pressing 4× harder than usual makes it ~2× stronger",
              (usual?.intensity ?? 0) > 0 && (1.6...2.4).contains((hard?.intensity ?? 0) / (usual?.intensity ?? 1)),
              String(format: "usual %.2f, hard %.2f", usual?.intensity ?? 0, hard?.intensity ?? 0))
        _ = slide(30, 3)
        let light = slide(8, 0.1)
        check("sand: a light touch keeps the usual grain (it faded out of feel before)",
              abs((light?.intensity ?? 0) - (usual?.intensity ?? -1)) < 0.01,
              String(format: "usual %.2f, light %.2f", usual?.intensity ?? 0, light?.intensity ?? 0))
    }


    private final class ZoneRecorder: ZoneOutput {
        var log: [(t: Double, code: UInt16, down: Bool)] = []
        var buttons: [(CGMouseButton, Bool)] = []
        var now = 0.0
        func key(_ code: UInt16, down: Bool) { log.append((now, code, down)) }
        func mouse(_ button: CGMouseButton, down: Bool) { buttons.append((button, down)) }
        var moved = (x: 0.0, y: 0.0)
        func mouseMove(dx: Double, dy: Double) { moved.x += dx; moved.y += dy }
        func held(_ code: UInt16, from: Double, to: Double) -> Double {
            var down = false, since = from, total = 0.0
            for e in log where e.code == code {
                if e.t < from { down = e.down; continue }
                if e.t > to { break }
                if down { total += e.t - since }
                down = e.down; since = e.t
            }
            if down { total += to - since }
            return total / (to - from)
        }
    }

    private static func zones() {
        // Every preset is a full cover of the pad with no overlaps.
        for p in ZoneSet.presets {
            let set = p.make()
            var hits = 0, overlaps = 0
            for gx in 0..<20 { for gy in 0..<12 {
                let x = (Double(gx) + 0.5) / 20, y = (Double(gy) + 0.5) / 12
                let n = set.zones.filter { $0.contains(x: x, yFromTop: y) }.count
                if n >= 1 { hits += 1 }; if n > 1 { overlaps += 1 }
            } }
            check("zones: preset \(p.id) covers the pad once", hits == 240 && overlaps == 0, "\(hits) covered, \(overlaps) twice")
        }
        for l in ZoneLayout.allCases {
            let area = l.rects.reduce(0) { $0 + $1.2 * $1.3 }
            check("zones: layout \(l.rawValue) fills the pad", abs(area - 1) < 1e-9, String(format: "area %.3f", area))
        }
        // The key modulator: 40 % gas holds W ~40 % of the time, never in taps shorter than a frame.
        var m = KeyModulator()
        var t = 0.0, on = 0.0, shortest = 1.0, lastSwitch = 0.0, prev = false
        while t < 2 {
            let d = m.step(level: 0.4, at: t)
            if d { on += 0.004 }
            if d != prev { if t > 0.1 { shortest = min(shortest, t - lastSwitch) }; lastSwitch = t; prev = d }
            t += 0.004
        }
        check("zones: 40 % pedal holds the key ~40 % of the time", (0.36...0.44).contains(on / 2), String(format: "%.0f%%", on / 2 * 100))
        check("zones: no key tap shorter than a game frame", shortest >= KeyModulator.minDwell - 0.001, String(format: "%.0f ms", shortest * 1000))

        // The engine end to end with recorded output: gas in the bottom right, steer on top.
        let z = GameZones()
        let rec = ZoneRecorder()
        z.output = rec
        z.usesTimer = false
        z.player = { _, _ in }
        // This Mac's numbers (08.12.2026): click ~120, a resting finger up to ~88, deep learned at 549
        // after an overshoot (the real deep click is ~330).
        z.calibrate(click: 120, deep: 549)
        check("zones: rest and deep come from the click, deep capped", z.restForce == 72 && z.deepForce == 336,
              "rest \(z.restForce), deep \(z.deepForce)")
        z.set = ZoneSet.presets[0].make()
        let surface = CGSize(width: 124.8, height: 76.8)
        func run(_ seconds: Double, _ fingers: () -> [Finger]) {
            let end = rec.now + seconds
            while rec.now < end {
                z.process(fingers(), at: rec.now, surface: surface)
                z.tick(at: rec.now)
                rec.now += 0.004
            }
        }
        // Not active: nothing goes out.
        run(0.3) { [Finger(id: 1, state: 4, x: 0.8, y: 0.2, size: 1, pressure: 150)] }
        check("zones: off means no keys", rec.log.isEmpty, "\(rec.log.count) events")
        rec.now = 0; z.setActive(true)
        let w = UInt16(kVK_ANSI_W), s = UInt16(kVK_ANSI_S), a = UInt16(kVK_ANSI_A), dKey = UInt16(kVK_ANSI_D)
        // A thumb just lying on the gas (force up to 88) gives no gas at all.
        run(0.5) { [Finger(id: 9, state: 4, x: 0.8, y: 0.2, size: 1, pressure: 88)] }
        check("zones: a resting thumb gives no gas", rec.held(w, from: 0, to: 0.5) == 0)
        run(0.2) { [] }
        rec.log.removeAll(); rec.now = 0
        // Gas half way: travel 0.3 on a 10...50 % pedal -> 50 %.
        let half: Float = 72 + 0.3 * 264
        run(2) { [Finger(id: 1, state: 4, x: 0.8, y: 0.2, size: 1, pressure: half)] }
        let gas = rec.held(w, from: 0.3, to: 2)
        check("zones: half gas holds W about half the time", (0.4...0.6).contains(gas), String(format: "%.0f%%", gas * 100))
        check("zones: the brake stays off while only the gas is pressed", rec.held(s, from: 0, to: 2) == 0)
        // Full brake on the left while the gas lifts.
        run(0.5) { [Finger(id: 2, state: 4, x: 0.2, y: 0.2, size: 1, pressure: 330)] }
        check("zones: full brake holds S", rec.held(s, from: rec.now - 0.4, to: rec.now) > 0.97)
        check("zones: lifting the gas lets W go", rec.held(w, from: rec.now - 0.4, to: rec.now) == 0)
        // Steering: land on top, slide 10 mm right.
        let x0: Float = 0.5
        var slide: Float = 0
        run(0.6) {
            slide = min(slide + 0.002, Float(10 / surface.width))
            return [Finger(id: 3, state: 4, x: x0 + slide, y: 0.8, size: 1, pressure: 40)]
        }
        let right = rec.held(dKey, from: rec.now - 0.3, to: rec.now), left = rec.held(a, from: rec.now - 0.3, to: rec.now)
        check("zones: sliding right steers right", right > 0.5 && left == 0, String(format: "D %.0f%%, A %.0f%%", right * 100, left * 100))
        // A finger keeps the zone it landed in even when it slides into another one.
        run(0.4) { [Finger(id: 3, state: 4, x: 0.8, y: 0.2, size: 1, pressure: 330)] }
        check("zones: a finger keeps the zone it landed in", rec.held(w, from: rec.now - 0.3, to: rec.now) == 0)
        // Holding the brake and switching the zones off lets every key go.
        run(0.3) { [Finger(id: 4, state: 4, x: 0.2, y: 0.2, size: 1, pressure: 330)] }
        z.setActive(false)
        let stillDown = Set(rec.log.reduce(into: [UInt16: Bool]()) { $0[$1.code] = $1.down }.filter { $0.value }.keys)
        check("zones: switching off releases every key", stillDown.isEmpty && !z.holdsSomething, "\(stillDown)")
        // No fresh frames (the finger left without a lift frame): keys let go within a moment.
        z.setActive(true)
        run(0.3) { [Finger(id: 5, state: 4, x: 0.2, y: 0.2, size: 1, pressure: 330)] }
        let stale = rec.now
        while rec.now < stale + 0.3 { z.tick(at: rec.now); rec.now += 0.004 }
        check("zones: no frames means no held keys", !z.holdsSomething)
        z.setActive(false)
        // Shooter: the deep click adds the right button, letting off releases it.
        let shooter = GameZones()
        let rec2 = ZoneRecorder()
        shooter.output = rec2; shooter.player = { _, _ in }
        shooter.usesTimer = false
        shooter.calibrate(click: 120, deep: 549)
        shooter.set = ZoneSet.presets[2].make()
        shooter.setActive(true)
        for (force, secs) in [(Float(120), 0.2), (340, 0.2), (200, 0.2)] {
            let end = rec2.now + secs
            while rec2.now < end {
                shooter.process([Finger(id: 1, state: 4, x: 0.5, y: 0.5, size: 1, pressure: force)], at: rec2.now, surface: surface)
                shooter.tick(at: rec2.now); rec2.now += 0.004
            }
        }
        shooter.setActive(false)
        let rights = rec2.buttons.filter { $0.0 == .right }.map(\.1)
        check("zones: deep click presses and releases the right button", rights == [true, false], "\(rights)")
        let shooterLefts = rec2.buttons.filter { $0.0 == .left }.map(\.1)
        check("zones: with the pointer free, the light click stays the trackpad's own", shooterLefts.isEmpty, "\(shooterLefts)")
        // With the pointer held (Racing holds it), macOS never gets the trackpad's own click: a two-click zone
        // presses the left button itself at the click, and the deep click adds the right one.
        var heldSet = ZoneSet.presets[0].make()
        heldSet.zones[2].action = .twoStage
        let held = GameZones()
        let rec5 = ZoneRecorder()
        held.output = rec5; held.player = { _, _ in }; held.usesTimer = false
        held.calibrate(click: 120, deep: 549)
        held.set = heldSet
        held.setActive(true)
        var heldPhases: [String] = []
        for force: Float in [60, 130, 340, 200, 60] {
            let end = rec5.now + 0.2
            while rec5.now < end {
                held.process([Finger(id: 1, state: 4, x: 0.75, y: 0.25, size: 1, pressure: force)], at: rec5.now, surface: surface)
                held.tick(at: rec5.now); rec5.now += 0.004
            }
            let leftNow = rec5.buttons.last { $0.0 == .left }?.1 ?? false
            let rightNow = rec5.buttons.last { $0.0 == .right }?.1 ?? false
            heldPhases.append((leftNow ? "L" : "-") + (rightNow ? "R" : "-"))
        }
        held.setActive(false)
        let heldLefts = rec5.buttons.filter { $0.0 == .left }.map(\.1)
        let heldRights = rec5.buttons.filter { $0.0 == .right }.map(\.1)
        check("zones: with the pointer held, a two-click zone still gives the light click",
              heldLefts == [true, false] && heldRights == [true, false] && heldPhases == ["--", "L-", "LR", "L-", "--"],
              "left \(heldLefts), right \(heldRights), by force \(heldPhases)")
        // Platformer: a key goes down at the click-ish force, not before, and up when let off.
        let plat = GameZones()
        let rec3 = ZoneRecorder()
        plat.output = rec3; plat.player = { _, _ in }; plat.usesTimer = false
        plat.calibrate(click: 120, deep: 549)
        plat.set = ZoneSet.presets[3].make()
        plat.setActive(true)
        var marks: [Bool] = []
        for force: Float in [88, 100, 125, 95, 70] {
            let end = rec3.now + 0.15
            while rec3.now < end {
                plat.process([Finger(id: 1, state: 4, x: 0.15, y: 0.5, size: 1, pressure: force)], at: rec3.now, surface: surface)
                plat.tick(at: rec3.now); rec3.now += 0.004
            }
            marks.append(plat.holdsSomething)
        }
        plat.setActive(false)
        check("zones: a key zone presses near the click and lets go below it", marks == [false, false, true, true, false], "\(marks)")

        // Shared driver for the rest: one finger path through a set, recorded.
        func drive(_ set: ZoneSet, _ path: [(x: Float, y: Float, force: Float)], step: Double = 0.008)
            -> (rec: ZoneRecorder, feel: [String], engine: GameZones) {
            let g = GameZones()
            let r = ZoneRecorder()
            var felt: [String] = []
            g.output = r; g.player = { w, _ in felt.append(w.key) }; g.usesTimer = false
            g.calibrate(click: 120, deep: 549)
            g.set = set
            g.setActive(true)
            for p in path {
                g.process([Finger(id: 1, state: 4, x: p.x, y: p.y, size: 1, pressure: p.force)], at: r.now, surface: surface)
                g.tick(at: r.now); r.now += step
            }
            return (r, felt, g)
        }
        // Camera like a mouse: 10 mm to the right in the top zone moves the mouse right, ~14 pt per mm.
        var action = ZoneSet.presets.first { $0.id == "action" }!.make()
        let tenMM = Float(10 / surface.width)
        var path = (0...40).map { i in (x: 0.4 + tenMM * Float(i) / 40, y: Float(0.8), force: Float(60)) }
        var r = drive(action, path)
        check("zones: camera follows the finger like a mouse", (120...160).contains(r.rec.moved.x) && abs(r.rec.moved.y) < 2,
              String(format: "dx %.0f, dy %.0f", r.rec.moved.x, r.rec.moved.y))
        check("zones: moving the camera clicks nothing", r.rec.buttons.isEmpty)
        // Camera stick: held 10 mm right of where it landed keeps turning (more after longer).
        action.zones[0].isStick = true
        path = [(0.4, 0.8, 60)] + Array(repeating: (x: 0.4 + tenMM, y: Float(0.8), force: Float(60)), count: 60)
        let short = drive(action, path).rec.moved.x
        path += Array(repeating: (x: 0.4 + tenMM, y: Float(0.8), force: Float(60)), count: 60)
        let long = drive(action, path).rec.moved.x
        check("zones: a stick camera keeps turning while held", short > 50 && long > short * 1.7, String(format: "%.0f then %.0f", short, long))
        // A camera click at the trackpad's click force is the left button.
        path = (0..<40).map { i in (x: 0.4, y: 0.8, force: Float(i < 20 ? 130 : 60)) }
        r = drive(action, path)
        let lefts = r.rec.buttons.filter { $0.0 == .left }.map(\.1)
        check("zones: a click in the camera zone is a left click", lefts == [true, false], "\(lefts)")
        // Mouse steering: the mouse follows the slide and comes back to straight when the finger lifts.
        var race = ZoneSet.presets[0].make()
        race.zones[0].steersByMouse = true
        path = (0...40).map { i in (x: 0.5 + tenMM * Float(i) / 40, y: Float(0.8), force: Float(40)) }
        r = drive(race, path)
        let atSlide = r.rec.moved.x
        for _ in 0..<5 { r.engine.process([], at: r.rec.now, surface: surface); r.engine.tick(at: r.rec.now); r.rec.now += 0.008 }
        check("zones: mouse steering follows the slide, then returns to straight", atSlide > 150 && abs(r.rec.moved.x) < 1,
              String(format: "at slide %.0f, after lift %.0f", atSlide, r.rec.moved.x))
        check("zones: mouse steering presses no keys", r.rec.log.isEmpty)
        // Steering feel: one knock at full lock, one tick coming back to straight.
        race.zones[0].steersByMouse = false
        let lock = Float(16 / surface.width)
        path = (0...30).map { i in (x: 0.5 + lock * Float(i) / 30, y: Float(0.8), force: Float(40)) }
        path += (0...30).map { i in (x: 0.5 + lock - lock * Float(i) / 30, y: Float(0.8), force: Float(40)) }
        r = drive(race, path)
        check("zones: steering knocks at full lock and ticks at straight", r.feel == ["knock", "tick"], "\(r.feel)")
        // A palm landing on the very edge is not a finger.
        path = Array(repeating: (x: Float(0.99), y: Float(0.2), force: Float(330)), count: 30)
        r = drive(ZoneSet.presets[0].make(), path)
        check("zones: a palm on the edge does nothing", r.rec.log.isEmpty)

        // Which program ⌃⌥G remembers. Wine says org.winehq.wine for everything, so that alone must never be the key.
        let wine = "org.winehq.wine", runtime = "/Applications/Uncork.app/Contents/Runtime/wine/bin/"
        let own = ZoneApp.identify(bundleID: "win.uncork.game.730", executable: runtime + "wine64-preloader",
                                   name: "Counter-Strike 2", arguments: [])
        check("zones: a game with its own bundle is remembered by it", own?.id == "win.uncork.game.730" && own?.name == "Counter-Strike 2",
              "\(String(describing: own))")
        let copy = ZoneApp.identify(bundleID: wine, executable: "/old/runtime/Assetto Corsa", name: "Assetto Corsa", arguments: [])
        let copyAfterUpdate = ZoneApp.identify(bundleID: wine, executable: "/new/runtime/Assetto Corsa", name: "Assetto Corsa", arguments: [])
        check("zones: with no .exe to go by, a loader copied under the game's name is the key, not the folder",
              copy?.id == "wine:Assetto Corsa" && copy?.id == copyAfterUpdate?.id, "\(String(describing: copy))")
        // Uncork: Steam runs from the copy bin/Steam; a game Uncork has no name for yet inherits that same copy.
        let steamCopy = ZoneApp.identify(bundleID: wine, executable: "/rt/bin/Steam", name: "Steam",
                                         arguments: ["C:\\Program Files (x86)\\Steam\\steam.exe", "-applaunch", "730"])
        let helper = ZoneApp.identify(bundleID: wine, executable: "/rt/bin/Steam", name: "Steam",
                                      arguments: ["C:\\Program Files (x86)\\Steam\\bin\\cef\\steamwebhelper.exe"])
        let inherited = ZoneApp.identify(bundleID: wine, executable: "/rt/bin/Steam", name: "Steam",
                                         arguments: ["C:\\Games\\Rally\\rally.exe"])
        let ownCopy = ZoneApp.identify(bundleID: wine, executable: "/rt/bin/Counter-Strike 2", name: "Counter-Strike 2",
                                       arguments: ["C:\\Steam\\steamapps\\common\\cs2\\cs2.exe"])
        check("zones: a game on Steam's loader copy is not Steam",
              inherited?.id == "wine:rally.exe" && steamCopy?.id == "wine:steam.exe" && helper?.id == "wine:steamwebhelper.exe",
              "\(String(describing: inherited)) \(String(describing: steamCopy))")
        check("zones: the inherited Steam name is not shown for a game, its own copy's name is",
              inherited?.name == "rally.exe" && steamCopy?.name == "Steam" && ownCopy?.name == "Counter-Strike 2" && ownCopy?.id == "wine:cs2.exe",
              "\(String(describing: inherited)) \(String(describing: ownCopy))")
        let game = ZoneApp.identify(bundleID: wine, executable: runtime + "wine64-preloader", name: "wine64-preloader",
                                    arguments: [runtime + "wine64-preloader", "C:\\Games\\Dirt Rally\\drt.exe", "-windowed"])
        let steam = ZoneApp.identify(bundleID: wine, executable: runtime + "wine64-preloader", name: "wine64-preloader",
                                     arguments: [runtime + "wine64-preloader", "C:\\Program Files (x86)\\Steam\\steam.exe"])
        check("zones: plain Wine tells a game from Steam by the .exe",
              game?.id == "wine:drt.exe" && game?.name == "drt.exe" && steam?.id == "wine:steam.exe", "\(String(describing: game)) \(String(describing: steam))")
        let unknown = ZoneApp.identify(bundleID: wine, executable: runtime + "wine", name: "wine", arguments: [runtime + "wine"])
        check("zones: plain Wine with nothing to go by is not remembered", unknown == nil, "\(String(describing: unknown))")
        let mac = ZoneApp.identify(bundleID: "com.apple.Notes", executable: "/System/Applications/Notes.app/Contents/MacOS/Notes",
                                   name: "Notes", arguments: [])
        check("zones: a Mac app is remembered by its bundle", mac?.id == "com.apple.Notes" && mac?.name == "Notes")
        let myself = ZoneApp.processArguments(getpid())
        check("zones: a process's own command line can be read", myself.first.map { $0.hasSuffix("Thrum") } ?? false, "\(myself.prefix(2))")
        check("zones: a remembered 1.1.0 'all of Wine' entry is dropped", ZoneApp.isWine("org.winehq.wine") && !ZoneApp.isWine("wine:drt.exe")
              && !ZoneApp.isWine("win.uncork.game.730"))
    }


    /// Moving a finger over the camera while the zones are off (the editor open) sends nothing when they come on.
    private static func zonesPreviewDebt() {
        let g = GameZones()
        let r = ZoneRecorder()
        g.output = r; g.player = { _, _ in }; g.usesTimer = false
        g.calibrate(click: 120, deep: 549)
        g.set = ZoneSet.presets.first { $0.id == "action" }!.make()
        g.previewing = true
        let thirtyMM = Float(30 / surface.width)
        for i in 0...40 {
            g.process([Finger(id: 1, state: 4, x: 0.3 + thirtyMM * Float(i) / 40, y: 0.8, size: 1, pressure: 60)], at: r.now, surface: surface)
            r.now += 0.008
        }
        g.previewing = false
        g.setActive(true)
        g.process([Finger(id: 1, state: 4, x: 0.3 + thirtyMM, y: 0.8, size: 1, pressure: 60)], at: r.now, surface: surface)
        g.tick(at: r.now)
        g.setActive(false)
        check("zones: moving over the camera with the zones off doesn't jerk it when they come on", abs(r.moved.x) < 1,
              String(format: "dx %.0f", r.moved.x))
    }

    /// A key or button zone with its start at 0 % presses nothing while no finger is on the pad.
    private static func zonesZeroStart() {
        var set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        set.zones[0].action = .leftClick
        for i in set.zones.indices { set.zones[i].start = 0 }
        let g = GameZones()
        let r = ZoneRecorder()
        var felt = 0
        g.output = r; g.player = { _, _ in felt += 1 }; g.usesTimer = false
        g.calibrate(click: 120, deep: 549)
        g.set = set
        g.setActive(true)
        for _ in 0..<50 { g.tick(at: r.now); r.now += 0.004 }
        check("zones: a key or button zone at 0 % presses nothing without a finger", r.log.isEmpty && r.buttons.isEmpty && felt == 0,
              "\(r.log.count) key events, \(r.buttons.count) clicks, \(felt) ticks felt")
        for _ in 0..<10 {
            g.process([Finger(id: 1, state: 4, x: 0.5, y: 0.5, size: 1, pressure: 100)], at: r.now, surface: surface)
            g.tick(at: r.now); r.now += 0.004
        }
        check("zones: a light press on a 0 % key zone still presses it", r.log.contains { $0.code == UInt16(kVK_Space) && $0.down })
        g.setActive(false)
    }

    /// Switching the zones off while a tick is half way through must still leave nothing pressed.
    private static func zonesSwitchOffRace() {
        let g = GameZones()
        let r = ZoneRecorder()
        g.output = r; g.player = { _, _ in }
        g.calibrate(click: 120, deep: 549)
        g.set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        let inTick = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        var paused = false
        // Holds the first tick that finds a key already down, so the switch-off lands in the middle of it.
        g.midTick = { [unowned g] in
            guard !paused, g.holdsSomething else { return }
            paused = true
            inTick.signal()
            _ = goOn.wait(timeout: .now() + 1)
        }
        g.setActive(true)   // the real 4 ms clock on the zones queue; the output is only recorded
        g.process([Finger(id: 1, state: 4, x: 0.15, y: 0.5, size: 1, pressure: 125)], at: CACurrentMediaTime(), surface: surface)
        let name = "zones: switching off during a tick leaves no key down"
        guard inTick.wait(timeout: .now() + 1) == .success else {
            g.setActive(false)
            check(name, false, "the key never went down")
            return
        }
        let off = DispatchGroup()
        DispatchQueue.global().async(group: off) { g.setActive(false) }
        usleep(50_000)
        goOn.signal()
        _ = off.wait(timeout: .now() + 2)
        usleep(50_000)      // the tick that was let go finishes (nothing waits for it before the fix)
        let a = UInt16(kVK_ANSI_A)
        let events = r.log.filter { $0.code == a }.map { $0.down ? "down" : "up" }
        check(name, events.last == "up" && !g.holdsSomething, "\(events)")
    }

    /// Straight from one remembered game into another, what the first game held is let go at the switch.
    private static func zonesGameToGame() {
        let g = GameZones()
        let r = ZoneRecorder()
        g.output = r; g.player = { _, _ in }; g.usesTimer = false
        g.calibrate(click: 120, deep: 549)
        g.set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        let a = UInt16(kVK_ANSI_A)
        g.setActive(true)
        for _ in 0..<10 {
            g.process([Finger(id: 1, state: 4, x: 0.15, y: 0.5, size: 1, pressure: 125)], at: r.now, surface: surface)
            g.tick(at: r.now); r.now += 0.004
        }
        let pressed = r.log.last(where: { $0.code == a })?.down == true
        if AppModel.switchesGame(from: "wine:one.exe", to: "wine:two.exe") { g.setActive(false) }
        g.setActive(true)
        let released = r.log.last(where: { $0.code == a })?.down == false
        let same = AppModel.switchesGame(from: "wine:one.exe", to: "wine:one.exe") || AppModel.switchesGame(from: nil, to: "wine:one.exe")
        check("zones: straight from one remembered game into another lets go of what the first held", pressed && released && !same,
              "A down in the first game \(pressed), let go at the switch \(released), restarts for the same game or from none \(same)")
        g.setActive(false)
    }

    /// A new zone set while the zones are on lets go of what the old set held: its zones aren't looked at any more.
    private static func zonesNewSetWhileOn() {
        let g = GameZones()
        let r = ZoneRecorder()
        g.output = r; g.player = { _, _ in }; g.usesTimer = false
        g.calibrate(click: 120, deep: 549)
        g.set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        let a = UInt16(kVK_ANSI_A)
        g.setActive(true)
        for _ in 0..<10 {
            g.process([Finger(id: 1, state: 4, x: 0.15, y: 0.5, size: 1, pressure: 125)], at: r.now, surface: surface)
            g.tick(at: r.now); r.now += 0.004
        }
        let pressed = r.log.last(where: { $0.code == a })?.down == true
        g.set = ZoneSet.presets.first { $0.id == "race" }!.make()
        let released = r.log.last(where: { $0.code == a })?.down == false
        g.setActive(false)
        check("zones: a new set while the zones are on lets go of what the old one held", pressed && released,
              "A down \(pressed), let go with the new set \(released)")
    }

    /// The editor's key field takes Shift and the other modifiers (they come only as flag changes), but not their
    /// release, Caps Lock or Fn. Only made-up events, as the field's monitor would get them.
    private static func zonesEditorModifiers() {
        func event(_ type: NSEvent.EventType, _ code: Int, _ flags: NSEvent.ModifierFlags, _ chars: String = "") -> NSEvent? {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: UInt16(code))
        }
        func taken(_ e: NSEvent?) -> String {
            guard let e, ZoneKey.editorEvents.contains(NSEvent.EventTypeMask(type: e.type)), let k = ZoneKey.from(e) else { return "-" }
            return k.label
        }
        let got = [taken(event(.flagsChanged, kVK_Shift, .shift)), taken(event(.flagsChanged, kVK_Shift, [])),
                   taken(event(.flagsChanged, kVK_RightOption, .option)), taken(event(.flagsChanged, kVK_CapsLock, .capsLock)),
                   taken(event(.flagsChanged, kVK_Function, .function)), taken(event(.keyDown, kVK_ANSI_J, [], "j"))]
        check("zones: the editor takes Shift and the other modifiers, not their release, Caps Lock or Fn",
              got == ["Shift", "-", "Right Option", "-", "-", "J"], got.joined(separator: ", "))
    }

    /// A Wine game remembered by 1.1.1 under its loader copy's name still switches the zones on, for every program
    /// started from that copy as in 1.1.1, and ⌃⌥G there forgets it by both keys. Steam's copy and a program without
    /// an .exe have no 1.1.1 key.
    private static func zonesFrom111() {
        let wine = "org.winehq.wine"
        let copy = "/Users/me/Library/Application Support/Uncork/Counter-Strike 2"
        func legacy(_ exe: String) -> String? { ZoneApp.legacyKey(bundleID: wine, executable: copy, arguments: ["C:\\Games\\" + exe]) }
        let old = ZoneApp(id: "wine:Counter-Strike 2", name: "Counter-Strike 2")
        let other = ZoneApp(id: "com.example.game", name: "Other")
        let remembered = [other, old]
        let game = ZoneApp.entry(in: remembered, key: "wine:cs2.exe", legacy: legacy("cs2.exe"))
        let launcher = ZoneApp.entry(in: remembered, key: "wine:launcher.exe", legacy: legacy("launcher.exe"))
        let forgotten = ZoneApp.forgetting(remembered + [ZoneApp(id: "wine:cs2.exe", name: "Counter-Strike 2")],
                                           key: "wine:cs2.exe", legacy: legacy("cs2.exe"))
        let steam = ZoneApp.legacyKey(bundleID: wine, executable: "/Users/me/Uncork/Steam", arguments: ["C:\\Games\\cs2.exe"])
        let noExe = ZoneApp.legacyKey(bundleID: wine, executable: copy, arguments: [])
        check("zones: a Wine game remembered by 1.1.1 still switches the zones on, and ⌃⌥G forgets it by both keys",
              game == old && launcher == old && forgotten == [other] && steam == nil && noExe == nil,
              "game \(game?.id ?? "-"), launcher \(launcher?.id ?? "-"), after ⌃⌥G \(forgotten.map(\.id)), "
                + "Steam's copy \(steam ?? "-"), no .exe \(noExe ?? "-")")
    }

    /// ⌃⌥G works with Caps Lock on, but not on key repeat or with ⌘ or ⇧ held as well.
    private static func zonesHotkey() {
        func hotkey(_ flags: NSEvent.ModifierFlags, repeating: Bool = false) -> Bool {
            guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                           context: nil, characters: "g", charactersIgnoringModifiers: "g",
                                           isARepeat: repeating, keyCode: UInt16(kVK_ANSI_G)) else { return false }
            return AppModel.isZonesHotkey(e)
        }
        let plain = hotkey([.control, .option]), caps = hotkey([.control, .option, .capsLock])
        let repeated = hotkey([.control, .option], repeating: true)
        let more = hotkey([.control, .option, .command]) || hotkey([.control, .option, .shift])
        check("zones: ⌃⌥G works, with Caps Lock on too", plain && caps, "plain \(plain), Caps Lock \(caps)")
        check("zones: ⌃⌥G ignores key repeat and extra modifiers", !repeated && !more, "repeat \(repeated), with ⌘ or ⇧ \(more)")
    }

    /// The zones editor previews only while its window is in front: from becoming key, not after another app
    /// comes in front, not after closing. No window is made: the notifications go to a stand-in object on a
    /// center of the test's own.
    private static func zonesEditorPreview() {
        let zones = GameZones()
        let window = NSObject()
        let center = NotificationCenter()
        ZonesWindow.previewWhileKey(window, zones: zones, center: center, queue: nil)
        var seen = [zones.previewing]
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            center.post(name: name, object: window)
            seen.append(zones.previewing)
        }
        check("zones: the editor previews only while it is in front", seen == [false, true, false, true, false], "\(seen)")
    }

    /// Steering set to the zone's middle, a finger landing straight at full lock: the knock is felt each time,
    /// also after the preview (or the zones) paused while a finger was at full lock.
    private static func zonesLockKnockAfterPause() {
        var knocks = 0
        let g = GameZones()
        g.player = { w, _ in if w.key == Waveform.knock.key { knocks += 1 } }
        g.usesTimer = false
        var set = ZoneSet.presets[0].make()                     // Racing: steering across the top
        set.zones[0].centredInZone = true
        g.set = set
        let atLock = Float(0.5 + 20 / surface.width)            // 20 mm right of the middle, past the 14 mm lock
        func frame(_ id: Int32, at t: Double) {
            g.process([Finger(id: id, state: 4, x: atLock, y: 0.8, size: 1, pressure: 40)], at: t, surface: surface)
        }
        var t = 0.0
        g.previewing = true
        for _ in 0..<5 { frame(1, at: t); t += 0.008 }
        g.previewing = false                                    // the editor goes behind another app
        frame(1, at: t); t += 0.008
        g.process([], at: t, surface: surface); t += 0.008      // the finger lifts meanwhile
        g.previewing = true                                     // the editor is back in front
        for _ in 0..<5 { frame(2, at: t); t += 0.008 }
        check("zones: the knock at full lock comes back after a pause", knocks == 2, "\(knocks) knocks")
    }

    /// The Start slider: pedals may start at 0 %, keys and buttons from 2 % (at 0 no finger would count as pressed).
    private static func zonesStartRange() {
        let pedals = [ZoneAction.gas, .brake].map { $0.startRange.lowerBound }
        let buttons = [ZoneAction.key, .leftClick, .rightClick].map { $0.startRange.lowerBound }
        check("zones: pedals may start at 0 %, keys and buttons from 2 %", pedals == [0, 0] && buttons == [0.02, 0.02, 0.02],
              "pedals \(pedals), keys and buttons \(buttons)")
    }

    /// `--zone-apps` counts a clash the way the zones remember games: two games that both run a Game.exe share a key,
    /// one game started from two loader copies, or with its .exe spelled two ways, doesn't clash.
    private static func zoneAppsClashes() {
        func row(_ key: String, exe: String?, loader: String) -> (key: String, program: String) {
            (key, ZoneApp.program(key: key, wine: true, loader: loader, exeArgument: exe))
        }
        let twoGames = ZoneApp.clashes([row("wine:game.exe", exe: "C:\\Games\\One\\Game.exe", loader: "/Apps/Steam"),
                                        row("wine:game.exe", exe: "C:\\Games\\Two\\Game.exe", loader: "/Apps/Steam")])
        let oneGame = ZoneApp.clashes([row("wine:foo.exe", exe: "C:\\Games\\Foo\\Foo.exe", loader: "/Apps/Foo"),
                                       row("wine:foo.exe", exe: "/Users/me/Bottle/drive_c/Games/Foo/foo.EXE", loader: "/Apps/Foo 2")])
        check("zones: --zone-apps sees two games behind one .exe name, and one game from two loaders as one",
              twoGames.count == 1 && oneGame.isEmpty, "two games: \(twoGames.count) clash, one game: \(oneGame.count) clash")
    }

    /// Beat haptics whose capture fails to start aren't tried again on every settings change (a dragged slider), only
    /// after a pause or after the switch goes off and on. A trackpad speaker that fails to start turns its switch off.
    /// Nothing real starts: the capture and the motor are stand-ins that fail.
    private static func audioRetries() {
        let music = MusicEffect()
        var tries = 0
        music.startCapture = { tries += 1; throw NSError(domain: "selftest", code: 1) }
        for _ in 0..<30 { music.start() }
        let whileDragging = tries
        music.stop(); music.start()
        check("music: a failed start isn't tried again on every settings change", whileDragging == 1 && tries == 2,
              "\(whileDragging) tries over 30 changes, \(tries) after switching off and on")

        let speaker = SpeakerMode()
        var opens = 0, switchedOff = 0
        speaker.makeSpeaker = { opens += 1; return nil }
        speaker.onStoppedBySelf = { switchedOff += 1 }
        for _ in 0..<5 { speaker.start() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        check("speaker: a failed start turns the switch off instead of reopening the motor", opens == 1 && switchedOff == 1,
              "motor opened \(opens)×, switch turned off \(switchedOff)×")
    }

    /// Updates: a found update survives a failed check and a restart (while it is newer than the version running),
    /// and checks come a day after a good answer and an hour after a failed one. Kept in a dictionary, not in the
    /// app's settings; no request goes out.
    private static func updates() {
        var memory: [String: Any] = [:]
        let store = Updater.Store(get: { memory[$0] }, set: { key, value in memory[key] = value })
        let found = Updater.Release(version: "9.9", page: Updater.releasesPage)
        let u = Updater(store: store, current: "1.1.3")
        u.finish(.newer(found))
        u.finish(.failed)
        let kept = u.available == found
        let restored = Updater(store: store, current: "1.1.3").available == found
        let notNewer = Updater(store: store, current: "9.9").available == nil
        u.finish(.upToDate)
        let cleared = u.available == nil && Updater(store: store, current: "1.1.3").available == nil
        check("updates: a found update survives a failed check and a restart", kept && restored && notNewer && cleared,
              "after a failed check \(kept), after a restart \(restored), gone on that version \(notNewer), gone after an up-to-date answer \(cleared)")

        let day = 24 * 3600.0, now = 10 * day
        let fresh = Updater.isDue(now: now, lastSuccess: now - day / 2, lastAttempt: now - day / 2)
        let old = Updater.isDue(now: now, lastSuccess: now - 2 * day, lastAttempt: -.infinity)
        let justFailed = Updater.isDue(now: now, lastSuccess: now - 2 * day, lastAttempt: now - 1800)
        let failedEarlier = Updater.isDue(now: now, lastSuccess: now - 2 * day, lastAttempt: now - 4000)
        check("updates: due a day after a good answer, an hour after a failed one", !fresh && old && !justFailed && failedEarlier,
              "half a day old \(fresh), two days old \(old), failed half an hour ago \(justFailed), failed over an hour ago \(failedEarlier)")
        // The hourly tick after a failed check comes a little less than an hour after it.
        let nextTick = Updater.isDue(now: now, lastSuccess: now - 2 * day, lastAttempt: now - 59 * 60)
        check("updates: the hourly tick after a failed check tries again", nextTick, "failed 59 min ago: due \(nextTick)")

        // The same answer to "Check now" twice: the second one gets its own time on screen.
        func spin(until end: Date) { while Date() < end { RunLoop.main.run(until: end) } }
        let shown = Updater(store: store, current: "1.1.3")
        shown.noteStays = 0.2
        let t0 = Date()
        shown.show("You have the latest version")
        spin(until: t0.addingTimeInterval(0.1))
        shown.show("You have the latest version")
        spin(until: t0.addingTimeInterval(0.25))
        let stillThere = shown.lastResult
        spin(until: t0.addingTimeInterval(0.4))
        check("updates: the same answer twice stays its own time", !stillThere.isEmpty && shown.lastResult.isEmpty,
              "after the first one's time \"\(stillThere)\", after the second's \"\(shown.lastResult)\"")
    }

    /// A trackpad coming or going after the start is picked up once a burst of IOKit notices settles; notices with
    /// nothing changed do nothing. A Force Touch motor that turns up later counts as there. Sets stand in for the
    /// IORegistry and the motors, and nothing is opened: with the made-up motor only its presence is asked, since
    /// starting, resetting or a pulse would hand its id to the real motor API.
    private static func trackpadsComeAndGo() {
        func spin(_ seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { RunLoop.main.run(until: end) }
        }
        var registry: Set<UInt64> = [1], startedWith: Set<UInt64> = [1]
        var reopened = 0
        let watch = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { registry.count }, settle: 0.02)
        watch.onChange = { reopened += 1; startedWith = registry }
        for _ in 0..<5 { watch.noticed() }
        spin(0.1)
        let nothing = reopened
        registry = [1, 7]
        for _ in 0..<5 { watch.noticed() }
        let rightAway = reopened
        spin(0.1)
        let connected = reopened - nothing
        registry = [1, 9]   // dropped off Bluetooth and back: a new registry entry for the same trackpad
        watch.check()
        check("trackpads: one coming or going after the start is picked up, once per burst of notices",
              nothing == 0 && rightAway == 0 && connected == 1 && reopened == 2,
              "nothing changed \(nothing), before settling \(rightAway), connected \(connected), back again \(reopened - nothing - connected)")

        // MultitouchSupport not ready for the new trackpad when the change is noticed: opened again twice, then
        // left alone. One that starts on the second try isn't opened a third time.
        registry = [1]; startedWith = [1]
        var running = 1, opens = 0
        let slow = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { running },
                                 settle: 0.01, retries: [0.03, 0.03])
        slow.onChange = { opens += 1; startedWith = registry }
        registry = [1, 7]
        slow.check()
        spin(0.2)
        let never = opens
        opens = 0
        slow.onChange = { opens += 1; startedWith = registry; if opens == 2 { running = 2 } }
        registry = [1, 8]
        slow.check()
        spin(0.2)
        check("trackpads: one that doesn't start right away is opened again twice, then left alone", never == 3 && opens == 2,
              "never starting: opened \(never)×, starting on the second try: \(opens)×")

        // A trackpad that turns up while the last tries are under way: the last try takes it in without starting
        // it, and the check after its notice sees the devices it already knows. The notice gets tries of its own.
        registry = [1, 2]; startedWith = [1]
        running = 1; opens = 0
        let overlap = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { running },
                                    settle: 0.08, retries: [0.05, 0.05])
        overlap.onChange = { opens += 1; startedWith = registry }
        overlap.check()
        spin(0.07)
        registry = [1, 2, 3]
        overlap.noticed()
        spin(0.4)
        check("trackpads: one that turns up during the last tries gets tries of its own", opens == 6,
              "opened \(opens)× (6: the change and its two tries, then the notice and its two)")

        // The minute's check while a notice is settling leaves it to the notice: the same devices as at the last
        // open, one of them not started.
        registry = [1, 2]; startedWith = [1, 2]
        running = 1; opens = 0
        let early = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { running },
                                  settle: 0.3, retries: [0.05, 0.05])
        early.onChange = { opens += 1; startedWith = registry }
        early.noticed()
        early.check()   // the minute's check, right after the notice
        let beforeSettling = opens
        spin(0.6)
        check("trackpads: the minute's check doesn't take the place of a notice still settling",
              beforeSettling == 0 && opens == 3, "opened \(beforeSettling)× before settling, \(opens)× in all")

        // The same while a trackpad really changed: the minute's check doesn't open it before the notice settles.
        registry = [1, 2]; startedWith = [1]
        running = 1; opens = 0
        let changing = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { running },
                                     settle: 0.3, retries: [0.05, 0.05])
        changing.onChange = { opens += 1; startedWith = registry }
        changing.noticed()
        changing.check()   // the minute's check, right after the notice
        let beforeSettled = opens
        spin(0.6)
        check("trackpads: the minute's check leaves a change to the notice still settling",
              beforeSettled == 0 && opens == 3, "opened \(beforeSettled)× before settling, \(opens)× in all")

        // The IORegistry can't be read for a moment while a try waits: the tries go on.
        registry = [1, 2]; startedWith = [1]
        running = 1; opens = 0
        var failedReads = 0
        let flaky = TrackpadWatch(current: { if failedReads > 0 { failedReads -= 1; return nil }; return registry },
                                  startedWith: { startedWith }, started: { running }, settle: 0.01, retries: [0.05, 0.05])
        flaky.onChange = { opens += 1; startedWith = registry }
        flaky.check()
        failedReads = 1
        spin(0.3)
        check("trackpads: a moment the registry can't be read doesn't end the tries", opens == 3,
              "opened \(opens)× (1 is the change itself)")

        // The registry can't be read at a notice's own check: the notice isn't lost.
        registry = [1, 2]; startedWith = [1, 2]
        running = 1; opens = 0; failedReads = 0
        let unread = TrackpadWatch(current: { if failedReads > 0 { failedReads -= 1; return nil }; return registry },
                                   startedWith: { startedWith }, started: { running }, settle: 0.02, retries: [0.05, 0.05])
        unread.onChange = { opens += 1; startedWith = registry }
        unread.noticed()
        failedReads = 1
        spin(0.3)
        check("trackpads: a notice whose check can't read the registry still opens them again", opens == 3,
              "opened \(opens)× (3: the notice and its two tries)")

        // The only trackpad switched off: no devices at all, and no tries for them.
        registry = [1]; startedWith = [1]
        running = 1; opens = 0
        let gone = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { running },
                                 settle: 0.01, retries: [0.05, 0.05])
        gone.onChange = { opens += 1; startedWith = registry; running = registry.count }
        registry = []
        gone.check()
        spin(0.2)
        check("trackpads: the only trackpad switched off gets no tries", opens == 1, "opened \(opens)×")

        // Waking opens them all while a try is still waiting: that try is skipped.
        registry = [1, 2]; startedWith = [1]
        running = 1; opens = 0
        let woke = TrackpadWatch(current: { registry }, startedWith: { startedWith }, started: { running },
                                 settle: 0.01, retries: [0.05, 0.05])
        woke.onChange = { opens += 1; startedWith = registry }
        woke.check()
        running = 2   // the wake's own reopen started both
        spin(0.2)
        check("trackpads: a try still waiting after a wake that opened them all is skipped", opens == 1,
              "opened \(opens)× (1 is the change itself)")

        var motors: [MT.ActuatorDevice] = []
        let engine = HapticEngine(devices: { motors })
        let before = engine.isAvailable
        motors = [MT.ActuatorDevice(id: 0x5EED, product: "Magic Trackpad", builtIn: false)]
        engine.refreshAvailability()
        check("trackpads: a Force Touch trackpad connected after the start counts as there", !before && engine.isAvailable,
              "before \(before), after \(engine.isAvailable)")
    }

    /// A frame with junk in it (a position that isn't a number, as a new macOS might hand over) neither sticks in
    /// the camera nor reaches a pinch's step count: both carry on with the next good frame.
    private static func junkFrames() {
        let g = GameZones()
        let r = ZoneRecorder()
        g.output = r; g.player = { _, _ in }; g.usesTimer = false
        g.calibrate(click: 120, deep: 549)
        g.set = ZoneSet.presets.first { $0.id == "action" }!.make()
        g.setActive(true)
        let mm = Float(1 / surface.width)
        func frame(_ x: Float) {
            g.process([Finger(id: 1, state: 4, x: x, y: 0.8, size: 1, pressure: 60)], at: r.now, surface: surface)
            g.tick(at: r.now); r.now += 0.008
        }
        for i in 0..<10 { frame(0.3 + mm * Float(i)) }
        let before = r.moved.x
        frame(1e30)   // first, while the finger owns the camera
        frame(.nan)
        for i in 10..<20 { frame(0.3 + mm * Float(i)) }
        g.setActive(false)
        check("zones: a junk frame doesn't stick in the camera", r.moved.x.isFinite && r.moved.x > before && r.moved.x < 1000,
              String(format: "dx %.0f before the junk frames, %.0f after", before, r.moved.x))

        // A finger holds A (the left column) and slides into the middle one (Space), then one junk frame comes.
        // The finger keeps A: it hasn't lifted.
        let held = GameZones()
        let hr = ZoneRecorder()
        held.output = hr; held.player = { _, _ in }; held.usesTimer = false
        held.calibrate(click: 120, deep: 549)
        held.set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        held.setActive(true)
        func press(_ x: Float, _ force: Float = 125) {
            held.process([Finger(id: 1, state: 4, x: x, y: 0.5, size: 1, pressure: force)], at: hr.now, surface: surface)
            held.tick(at: hr.now); hr.now += 0.004
        }
        for _ in 0..<10 { press(0.15) }
        for i in 1...10 { press(0.15 + 0.035 * Float(i)) }
        press(0.5, 1e30)
        for _ in 0..<10 { press(0.5) }
        let keyA = UInt16(kVK_ANSI_A), space = UInt16(kVK_Space)
        let stillA = hr.log.last(where: { $0.code == keyA })?.down == true
        let spaceDown = hr.log.contains { $0.code == space && $0.down }
        held.setActive(false)
        check("zones: a junk frame doesn't take a finger off its zone", stillA && !spaceDown,
              "A still held \(stillA), Space pressed \(spaceDown)")

        // Junk that keeps coming: after 0.1 s everything is let go and the finger is forgotten. The next clean
        // frame starts over: the same finger id over Space presses Space, not the A it held before.
        let lost = GameZones()
        let lr = ZoneRecorder()
        lost.output = lr; lost.player = { _, _ in }; lost.usesTimer = false
        lost.calibrate(click: 120, deep: 549)
        lost.set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        lost.setActive(true)
        func touch(_ x: Float, _ force: Float = 125) {
            lost.process([Finger(id: 1, state: 4, x: x, y: 0.5, size: 1, pressure: force)], at: lr.now, surface: surface)
            lost.tick(at: lr.now); lr.now += 0.004
        }
        for _ in 0..<10 { touch(0.15) }
        for _ in 0..<38 { touch(0.15, .nan) }   // 152 ms of junk
        let letGo = lr.log.last(where: { $0.code == keyA })?.down == false
        for _ in 0..<10 { touch(0.5) }
        let aAgain = lr.log.last(where: { $0.code == keyA })?.down == true
        let spaceHeld = lr.log.last(where: { $0.code == space })?.down == true
        lost.setActive(false)
        check("zones: junk that keeps coming lets go after 0.1 s, and the next clean frame starts over",
              letGo && !aAgain && spaceHeld, "A let go \(letGo), A pressed again \(aAgain), Space held \(spaceHeld)")

        // Switched off while A is held, a junk frame while off, switched on again: nothing is pressed until a
        // finger comes back.
        let off = GameZones()
        let wr = ZoneRecorder()
        off.output = wr; off.player = { _, _ in }; off.usesTimer = false
        off.calibrate(click: 120, deep: 549)
        off.set = ZoneSet.presets.first { $0.id == "platformer" }!.make()
        off.setActive(true)
        for _ in 0..<10 {
            off.process([Finger(id: 1, state: 4, x: 0.15, y: 0.5, size: 1, pressure: 125)], at: wr.now, surface: surface)
            off.tick(at: wr.now); wr.now += 0.004
        }
        off.setActive(false)
        off.process([Finger(id: 1, state: 4, x: 0.15, y: 0.5, size: 1, pressure: .nan)], at: wr.now, surface: surface)
        wr.now += 0.004
        off.setActive(true)
        let aDowns = wr.log.filter { $0.code == keyA && $0.down }.count
        off.tick(at: wr.now)
        let pressedOnReturn = wr.log.filter { $0.code == keyA && $0.down }.count > aDowns
        off.setActive(false)
        check("zones: a junk frame while switched off doesn't keep a finger for when they come back on",
              aDowns == 1 && !pressedOnReturn, "A pressed \(aDowns)× while held, again on coming back \(pressedOnReturn)")

        let cx = 62.4, cy = 38.4
        let pinch = GestureEffect()
        var ticksBefore = 0, ticksFromJunk = 0
        for i in 0...60 {
            let d = 20 + 40 * Double(i) / 60
            var second = finger(2, cx + d / 2, cy)
            if i == 30 { ticksBefore = pinch.zoomTicks; second.x = 1e30 }   // first, while the pair is a gesture
            if i == 31 { second.x = .nan }
            pinch.process([finger(1, cx - d / 2, cy), second], now: Double(i) * 0.008, surface: surface, play: false)
            if i == 31 { ticksFromJunk = pinch.zoomTicks - ticksBefore }
        }
        check("gestures: a junk frame in a pinch ends it quietly, and the pinch carries on",
              ticksFromJunk == 0 && pinch.zoomTicks > ticksBefore,
              "\(ticksBefore) zoom ticks before the junk frames, \(ticksFromJunk) from them, \(pinch.zoomTicks) in all")

        // A three-finger swipe with a junk frame in it: the frame is left out and the swipe still thumps.
        let swipe = GestureEffect()
        swipe.meaning = { _, _ in .pages }
        swipe.desktopPosition = { nil }
        for i in 0...40 {
            let dx = -40 * Double(i) / 40
            var third = finger(3, 74 + dx, 30)
            if i == 5 { third.x = 1e30 }
            swipe.process([finger(1, 50 + dx, 30), finger(2, 62 + dx, 34), third], now: Double(i) * 0.008, surface: surface, play: false)
        }
        check("gestures: a junk frame in a three-finger swipe is left out, and the swipe still thumps", swipe.swipeTicks == 1,
              "\(swipe.swipeTicks) thumps, \(swipe.vetoed) vetoed")

        // Three fingers with junk in them for a while, then one frame with only two: the fingers never lifted, so
        // the swipe goes on, and carrying on with it doesn't thump a second time.
        let long = GestureEffect()
        long.meaning = { _, _ in .pages }
        long.desktopPosition = { nil }
        var t = 0.0
        func three(_ dx: Double, junk: Bool = false) {
            var third = finger(3, 74 + dx, 30)
            if junk { third.pressure = .nan }
            long.process([finger(1, 50 + dx, 30), finger(2, 62 + dx, 34), third], now: t, surface: surface, play: false)
            t += 0.008
        }
        for i in 0...30 { three(-30 * Double(i) / 30) }   // 30 mm: one thump
        for _ in 0..<20 { three(-30, junk: true) }        // 160 ms of junk
        long.process([finger(1, 20, 30), finger(2, 32, 34)], now: t, surface: surface, play: false)
        t += 0.008
        for i in 0...30 { three(-30 - 30 * Double(i) / 30) }   // 30 mm more, the third finger back
        check("gestures: junk frames in a three-finger swipe don't end it, so it thumps once", long.swipeTicks == 1,
              "\(long.swipeTicks) thumps")

        // A junk force is not learned as the click.
        let press = PressureEffect()
        press.process([Finger(id: 1, state: 4, x: 0.5, y: 0.4, size: 1, pressure: 1e30)], at: 1, surface: surface)
        press.noteClick(at: 1.001)
        check("press: a junk force is not learned as the click", press.clickSamples == 0 && press.clickThreshold < 1000,
              "\(press.clickSamples) samples, threshold \(press.clickThreshold)")
        // A light press, then junk frames, then a click: the force from before the junk isn't learned as the click.
        let stale = PressureEffect()
        for i in 0..<15 {
            let force: Float = i < 5 ? 60 : .nan
            stale.process([Finger(id: 1, state: 4, x: 0.5, y: 0.4, size: 1, pressure: force)], at: 2 + Double(i) * 0.008, surface: surface)
        }
        stale.noteClick(at: 2 + 14 * 0.008 + 0.001)
        check("press: a click right after junk frames doesn't learn the force from before them", stale.clickSamples == 0,
              "\(stale.clickSamples) samples, threshold \(stale.clickThreshold)")
    }

    private static func motorBudget() {
        var b = TextureStream.MotorBudget()
        var t = 1000.0
        // 9 minutes of sand: full density.
        while t < 1000 + 540 { b.add(0.008, at: t); t += 0.008 }
        check("motor limit: under 10 min of sand in 30, full density", b.factor(at: t) == 1, String(format: "%.0f s used", b.used(at: t)))
        // 2 more minutes: thinned.
        while t < 1000 + 660 { b.add(0.008, at: t); t += 0.008 }
        check("motor limit: past 10 min of sand in 30, half density", b.factor(at: t) == 0.5, String(format: "%.0f s used", b.used(at: t)))
        // Half an hour of rest clears it.
        t += 1800
        check("motor limit: clears after a quiet half hour", b.factor(at: t) == 1, String(format: "%.0f s used", b.used(at: t)))

        // Under the limit the motor gets half the frames, not just half the grains (300 grains/s, 8 ms hops).
        var full = TextureStream.Thinning(), half = TextureStream.Thinning()
        var framesFull = 0, framesHalf = 0, grainsFull = 0, grainsHalf = 0
        for _ in 0..<20000 {
            let a = full.grains(lambda: 300, hopMS: 8, factor: 1), h = half.grains(lambda: 300, hopMS: 8, factor: 0.5)
            if a > 0 { framesFull += 1 }
            if h > 0 { framesHalf += 1 }
            grainsFull += a; grainsHalf += h
        }
        let frameShare = Double(framesHalf) / Double(max(1, framesFull)), grainShare = Double(grainsHalf) / Double(max(1, grainsFull))
        check("motor limit: half the motor frames as well as half the grains",
              (0.45...0.55).contains(frameShare) && (0.45...0.55).contains(grainShare),
              String(format: "frames %.2f, grains %.2f of the full stream", frameShare, grainShare))
    }

}
