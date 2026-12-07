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
