import AppKit
import QuartzCore

// "Sand" under the pointer: random, very faint grains while one finger moves the pointer.
//
// The ordinary pulse path can't do this: the weakest base pulse the driver plays is 14 units
// (the scroll tick is 18) and HapticEngine spaces pulses at least 18 ms apart. So the grains are
// tone-only waveforms (base amplitude 0), streamed on one open handle by their own thread, the way
// the trackpad speaker streams. While that thread runs it is the only one that touches the motor:
// edge knocks and button taps are handed to it and go out on its next hop, ahead of any grain.

extension Waveform {
    /// Order in which pulses win the stream's single slot: a rare knock must never lose to a tick.
    var priority: Int {
        switch key {
        case "thump": return 4
        case "knock": return 3
        case "tap", "snap", "bass": return 2
        default: return 1
        }
    }
}

/// The finger and pointer model. Pure state plus a `rate`; the stream asks it every hop.
final class SandTexture {
    var enabled = false
    /// Grains per millimetre of finger travel.
    var density = 1.5
    /// Slider value, 0.2...2.
    var strength = 1.0
    /// How much pressing harder than usual coarsens the sand: 0 = not at all.
    /// Strength × (force / your usual pointing force) ^ coupling, so at your usual force nothing changes.
    var pressureCoupling = 0.0

    static let maxRate = 300.0          // grains per second
    static let startSpeed = 4.0         // mm/s, two frames in a row
    static let stopSpeed = 2.0          // mm/s
    static let smoothing = 0.025        // s, speed EMA time constant
    static let onsetSoft = 0.04         // s at half strength after a start
    static let buttonQuiet = 0.06       // s of silence around a click
    static let followWindow = 0.05      // s, for the pointer-follow share
    /// The pointer moves again after standing this long (a screen edge) while the finger kept moving: wake the stream.
    static let resumeAfter = 0.1        // s

    private let lock = NSLock()
    private var speed = 0.0
    private var last: (id: Int32, x: Float, y: Float, t: Double)?
    private var fingers = 0
    private var lastFrameAt = -10.0
    private var movingFrames = 0
    private var onsetAt = -1.0
    private var lastPointerAt = -10.0
    private var lastFollowedAt = -10.0
    private var lastLocation: NSPoint?
    private var follow: [(t: Double, asked: Double, moved: Double)] = []
    private var quietUntil = -1.0
    private var force: Float = 0
    private var usualForce: Float = 0

    /// Called when the stream should start (the finger just began to move).
    var onStart: (() -> Void)?

    /// Raw frames (touching fingers only), ~120 per second.
    func fingerFrame(_ touching: [Finger], at now: Double, surface: CGSize) {
        guard enabled else { return }
        var started = false
        lock.lock()
        lastFrameAt = now
        fingers = touching.count
        if touching.count == 1, let f = touching.first {
            if let l = last, l.id == f.id, now - l.t > 0, now - l.t < 0.05 {
                let dt = now - l.t
                let dx = Double(f.x - l.x) * surface.width, dy = Double(f.y - l.y) * surface.height
                let instant = hypot(dx, dy) / dt
                speed += (1 - exp(-dt / Self.smoothing)) * (instant - speed)
            } else {
                speed = 0
            }
            last = (f.id, f.x, f.y, now)
            force = f.pressure
        } else {
            speed = 0
            last = nil
            force = 0
        }
        if speed > Self.startSpeed {
            movingFrames += 1
            if movingFrames == 2 { onsetAt = now; started = true }
        } else if speed < Self.stopSpeed {
            movingFrames = 0
            onsetAt = -1
        }
        lock.unlock()
        if started { onStart?() }
    }

    /// Pointer events from the system. `delta` is what the event asked for, `location` where the pointer is.
    func pointerMoved(dx: Double, dy: Double, location: NSPoint, at now: Double) {
        guard enabled else { return }
        var resumed = false
        lock.lock()
        let asked = hypot(dx, dy)
        let moved = lastLocation.map { hypot(location.x - $0.x, location.y - $0.y) } ?? asked
        lastLocation = location
        lastPointerAt = now
        follow.append((now, asked, moved))
        follow.removeAll { now - $0.t > Self.followWindow }
        if moved > 0.5 {
            // Pinned at a screen edge the sand goes quiet and its stream sleeps, while the finger keeps moving, so
            // there is no new start to wake it: the pointer coming off the edge does.
            resumed = onsetAt > 0 && fingers == 1 && now - lastFollowedAt > Self.resumeAfter
            lastFollowedAt = now
        }
        lock.unlock()
        if resumed { onStart?() }
    }

    func buttonChanged(at now: Double) {
        lock.lock(); quietUntil = now + Self.buttonQuiet; lock.unlock()
    }

    /// Grains per second and the intensity for this moment, or nil when the sand is still.
    /// `scrolling`: macOS is busy scrolling with fingers (two-finger scroll, so no sand).
    func rate(at now: Double, scrolling: Bool) -> (lambda: Double, intensity: Double)? {
        guard enabled, !scrolling else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard fingers == 1, now - lastFrameAt < 0.05, onsetAt > 0,
              now - lastPointerAt < 0.05, now >= quietUntil else { return nil }
        // Pinned at a screen edge the finger moves but the pointer doesn't: that share drops to 0.
        let asked = follow.reduce(0) { $0 + $1.asked }
        let share = asked < 0.5 ? 1 : min(1, follow.reduce(0) { $0 + $1.moved } / asked)
        let lambda = min(Self.maxRate, density * speed * share)
        guard lambda > 0.5 else { return nil }
        // The fine grain is felt only just above its own level (08.12.2026), so speed adds a little
        // and never takes the grain below that: the slowest finger still gets the faintest felt sand.
        var level = max(0.75, min(1, 0.75 + 0.25 * (speed / 120).squareRoot()))
        if now - onsetAt < Self.onsetSoft { level *= 0.5 }
        // Usual pointing force, learned slowly (~4 s) while the sand moves.
        if force > 0 { usualForce = usualForce == 0 ? force : usualForce + 0.002 * (force - usualForce) }
        if pressureCoupling > 0, force > 0, usualForce > 0 {
            let ratio = Double(force / max(usualForce, 8))
            // Only upwards: a light touch is the normal sand, not a fainter one (it faded out of feel).
            level *= max(1, min(2.5, pow(ratio, pressureCoupling)))
        }
        return (lambda, level * strength)
    }

    /// Usual pointing force while the sand moves (for the stats line).
    var usualPointingForce: Float { lock.lock(); defer { lock.unlock() }; return usualForce }

    /// Test hook: current smoothed speed, mm/s.
    var currentSpeed: Double { lock.lock(); defer { lock.unlock() }; return speed }
}

/// Decides what one hop sends. Pure, so the self-test can check that pulses win.
struct StreamScheduler {
    enum Send: Equatable { case pulse(String), grains(Int), nothing }
    static let duck = 0.024           // s of no grains after a pulse
    var duckUntil = -1.0

    mutating func next(now: Double, pending: Waveform?, grains: Int) -> Send {
        if let p = pending {
            duckUntil = now + Self.duck
            return .pulse(p.key)
        }
        if now < duckUntil || grains <= 0 { return .nothing }
        return .grains(grains)
    }

    /// Whether `new` takes the single pending slot from `current`.
    static func replaces(_ new: Waveform, _ current: Waveform?) -> Bool {
        guard let current else { return true }
        return new.priority >= current.priority
    }
}

/// Owns the motor while the sand moves. Idle (no thread work, no handle) the rest of the time.
final class TextureStream {
    static let shared = TextureStream()

    struct Stats {
        var hops = 0, grainFrames = 0, grains = 0, pulses = 0, failed = 0
        var late = 0, worstLateMS = 0.0, sendMS = 0.0, sessions = 0
        /// Hops thinned by the motor-time limit.
        var limited = 0
    }

    /// The motor-time limit: nobody knows what hours of grains do to the motor, so after 10 minutes
    /// of sand within the last 30 the grains and the motor's frames come half as often (`Thinning`) until the
    /// window clears. It counts time with sand on, not frames sent, and lives in memory: a restart starts it afresh.
    struct MotorBudget {
        static let window = 1800.0, allowance = 600.0
        private var buckets = [Double](repeating: 0, count: 30)
        private var bucketStart = -1.0
        private var index = 0

        mutating func add(_ seconds: Double, at now: Double) {
            roll(now)
            buckets[index] += seconds
        }

        mutating func used(at now: Double) -> Double {
            roll(now)
            return buckets.reduce(0, +)
        }

        mutating func factor(at now: Double) -> Double { used(at: now) > Self.allowance ? 0.5 : 1 }

        private mutating func roll(_ now: Double) {
            if bucketStart < 0 { bucketStart = now; return }
            let span = Self.window / Double(buckets.count)
            var steps = Int((now - bucketStart) / span)
            if steps <= 0 { return }
            steps = min(steps, buckets.count)
            for _ in 0..<steps {
                index = (index + 1) % buckets.count
                buckets[index] = 0
            }
            bucketStart += Double(Int((now - bucketStart) / span)) * span
        }
    }
    private var budget = MotorBudget()

    /// Under the motor limit every other hop sends nothing, so the motor gets half the frames as well as half the
    /// grains. A hop sends one frame whatever its grain count, so halving only the grain rate spared 23-43 % of
    /// the frames, least of all on fast moves. The limit counts time with sand, not frames sent: stricter.
    struct Thinning {
        private var skip = false

        /// Grains for one hop at `lambda` grains a second; `factor` is 1, or 0.5 under the limit.
        mutating func grains(lambda: Double, hopMS: Double, factor: Double,
                             draw: (Double) -> Int = TextureStream.poisson) -> Int {
            guard factor < 1 else { skip = false; return draw(lambda * hopMS / 1000) }
            skip.toggle()
            return skip ? 0 : draw(lambda * hopMS / 1000 * factor * 2)
        }
    }

    /// What the grains are made of; the stream rebuilds its frames on the next hop after a change.
    var recipe: Recipe {
        get { lock.lock(); defer { lock.unlock() }; return _recipe }
        set { lock.lock(); if _recipe != newValue { _recipe = newValue; recipeVersion += 1 }; lock.unlock() }
    }
    private var _recipe = Recipe()
    private var recipeVersion = 0
    /// The current frames carry a base pulse (stream thread only).
    private var poolPulse = false
    private var poolVersion = -1

    /// Asked every hop on the stream thread. nil = nothing moves.
    var source: ((Double) -> (lambda: Double, intensity: Double)?)?
    var hopMS = 8.0
    /// After this long with nothing to send the thread closes the handle and sleeps.
    var idleAfter = 0.5

    private let lock = NSLock()
    private var live = false
    private var woken = false
    private var pending: (wave: Waveform, intensity: Float)?
    private let wake = DispatchSemaphore(value: 0)
    private var thread: Thread?
    private var pool: [[UnsafeMutableRawPointer]] = []
    private var _stats = Stats()
    private var timebase = mach_timebase_info_data_t()

    var stats: Stats { lock.lock(); defer { lock.unlock() }; return _stats }
    var isLive: Bool { lock.lock(); defer { lock.unlock() }; return live }

    /// The finger started moving: make sure the thread runs.
    func poke() {
        lock.lock()
        let needed = !live && !woken
        if needed { woken = true }
        lock.unlock()
        guard needed else { return }
        if thread == nil {
            mach_timebase_info(&timebase)
            let t = Thread { [weak self] in self?.loop() }
            t.qualityOfService = .userInteractive
            t.name = "thrum.sand"
            thread = t
            t.start()
        }
        wake.signal()
    }

    /// A discrete pulse while the stream runs. Returns false when it doesn't run (send it the usual way).
    func submit(_ wave: Waveform, intensity: Float) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard live else { return false }
        if StreamScheduler.replaces(wave, pending?.wave) { pending = (wave, intensity) }
        return true
    }

    // MARK: stream thread

    private func loop() {
        while true {
            wake.wait()
            guard let handle = open() else {
                lock.lock(); woken = false; _stats.failed += 1; lock.unlock()
                continue
            }
            rebuildPoolIfNeeded()
            lock.lock(); live = true; woken = false; _stats.sessions += 1; lock.unlock()
            run(handle)
            lock.lock()
            live = false
            let leftover = pending
            pending = nil
            lock.unlock()
            if let p = leftover { _ = send(p.wave, intensity: p.intensity, on: handle) }
            close(handle)
        }
    }

    private func run(_ handle: UnsafeMutableRawPointer) {
        var scheduler = StreamScheduler()
        var thinning = Thinning()
        var lastActive = CACurrentMediaTime()
        let ticksPerMS = Double(timebase.denom) / Double(timebase.numer) * 1_000_000
        var deadline = mach_absolute_time()
        while true {
            let now = CACurrentMediaTime()
            lock.lock()
            let p = pending
            pending = nil
            _stats.hops += 1
            let stale = recipeVersion != poolVersion
            lock.unlock()
            if stale { rebuildPoolIfNeeded() }
            let r = p == nil ? source?(now) : nil
            var thin = 1.0
            if r != nil {
                budget.add(hopMS / 1000, at: now)
                thin = budget.factor(at: now)
                if thin < 1 { lock.lock(); _stats.limited += 1; lock.unlock() }
            }
            let n = r.map { thinning.grains(lambda: $0.lambda, hopMS: hopMS, factor: thin) } ?? 0
            switch scheduler.next(now: now, pending: p?.wave, grains: n) {
            case .pulse:
                _ = send(p!.wave, intensity: p!.intensity, on: handle)
                lastActive = now
            case .grains(let count):
                guard !pool.isEmpty, let frame = pool[min(count, pool.count) - 1].randomElement() else { break }
                // A pulse at the driver floor can't get any softer: scale it only upwards.
                var level = r!.intensity * HapticEngine.shared.masterStrength
                if poolPulse { level = max(1, level) }
                let intensity = Float(max(0.05, min(2, level)))
                let start = CACurrentMediaTime()
                let result = MT.actuationActuate!(frame, handle, intensity, 1.0, 0)
                lock.lock()
                _stats.sendMS += (CACurrentMediaTime() - start) * 1000
                if result == 0 { _stats.grainFrames += 1; _stats.grains += count } else { _stats.failed += 1 }
                lock.unlock()
                lastActive = now
            case .nothing:
                if r != nil { lastActive = now }   // moving, just no grain due this hop
            }
            if now - lastActive > idleAfter { return }
            // ±1.5 ms of jitter so the hop rate itself never becomes a pitch.
            let hop = hopMS + Double.random(in: -1.5...1.5)
            deadline += UInt64(hop * ticksPerMS)
            let after = mach_absolute_time()
            if after > deadline {
                let lateMS = Double(after - deadline) / ticksPerMS
                lock.lock(); _stats.late += 1; _stats.worstLateMS = max(_stats.worstLateMS, lateMS); lock.unlock()
                deadline = after
            } else {
                mach_wait_until(deadline)
            }
        }
    }

    private func rebuildPoolIfNeeded() {
        lock.lock()
        let r = _recipe, version = recipeVersion
        lock.unlock()
        guard version != poolVersion || pool.isEmpty else { return }
        releasePool()
        pool = Self.buildPool(r)
        poolPulse = r.pulse > 0
        poolVersion = version
    }

    private func send(_ wave: Waveform, intensity: Float, on handle: UnsafeMutableRawPointer) -> Bool {
        let result: Int32
        if let id = wave.systemID {
            result = MT.actuatorActuate!(handle, id, 0, intensity, 1.0)
        } else if let act = MT.makeActuation(wave.dictionary) {
            result = MT.actuationActuate!(act, handle, intensity, 1.0, 0)
            Unmanaged<AnyObject>.fromOpaque(act).release()
        } else {
            result = -1
        }
        lock.lock()
        if result == 0 { _stats.pulses += 1 } else { _stats.failed += 1 }
        lock.unlock()
        return result == 0
    }

    private func open() -> UnsafeMutableRawPointer? {
        guard MT.hapticsAvailable, let device = MT.actuatorDevices().first,
              let handle = MT.actuatorCreate!(device.id) else { return nil }
        guard MT.actuatorOpen!(handle, 0) == 0 else {
            Unmanaged<AnyObject>.fromOpaque(handle).release()
            return nil
        }
        return handle
    }

    private func close(_ handle: UnsafeMutableRawPointer) {
        _ = MT.actuatorClose!(handle)
        Unmanaged<AnyObject>.fromOpaque(handle).release()
    }

    // MARK: grains

    /// Small Poisson draw (mean ≤ ~2.4 per hop), at most 4 grains: the frame has five tone slots.
    static func poisson(_ mean: Double) -> Int {
        guard mean > 0 else { return 0 }
        let limit = exp(-mean)
        var k = 0, p = 1.0
        repeat { k += 1; p *= Double.random(in: 0..<1) } while p > limit && k < 6
        return min(4, k - 1)
    }

    /// One grain: a whole number of sine periods somewhere inside the 8 ms frame.
    struct Grain { var hz: Double; var periods: Int; var amplitude: Double; var delayMS: Double }

    /// What one grain frame is made of.
    struct Recipe: Equatable {
        var name = "soft tones"
        /// Base pulse per frame (driver floor 14), 0 = tones only.
        var pulse = 0.0
        var lowHz = 190.0, highHz = 330.0
        var ampLow = 0.03, ampHigh = 0.07
        /// Every n-th grain is a "crisp" one (400–700 Hz, two periods), 0 = never.
        var crispEvery = 4
        /// Cap on the sum of tone amplitudes in one frame.
        var frameCap = 0.10

        /// Six recipes to pick from by finger (the panel's 1-6 and `--sand-ladder`). Tone-only grains
        /// at 0.03-0.10 were sent but not felt on 08.12.2026; the floor of the base pulse (14) is felt.
        static let presets: [Recipe] = [
            Recipe(name: tr("Soft tones (the first build)", "Тихие тоны (как было)")),
            Recipe(name: tr("Soft tones, 3x", "Тихие тоны, втрое сильнее"), ampLow: 0.09, ampHigh: 0.21, frameCap: 0.30),
            Recipe(name: tr("Low tones 100-160 Hz", "Низкие тоны 100–160 Гц"), lowHz: 100, highHz: 160,
                   ampLow: 0.10, ampHigh: 0.16, crispEvery: 0, frameCap: 0.30),
            Recipe(name: tr("Low tones, strong", "Низкие тоны, сильные"), lowHz: 100, highHz: 160,
                   ampLow: 0.18, ampHigh: 0.28, crispEvery: 0, frameCap: 0.30),
            Recipe(name: tr("Weakest real pulses", "Самые слабые настоящие толчки"), pulse: 14, ampHigh: 0),
            Recipe(name: tr("Weakest pulses + low hum", "Слабые толчки с низким гулом"), pulse: 14, lowHz: 100, highHz: 160,
                   ampLow: 0.06, ampHigh: 0.10, crispEvery: 0),
        ]
        /// What the app plays (08.12.2026, by finger): 3-6 are felt, 3 the faintest, 5 and 6 the strongest.
        /// Fine is 3 at the slowest finger and a bit more when it moves fast; coarse is 5.
        /// Recipe 3 scaled so the slowest, lightest finger (level 0.75) lands on recipe 3 as felt.
        static let fine = Recipe(name: tr("Fine", "Мелкое"), lowHz: 100, highHz: 160,
                                 ampLow: 0.135, ampHigh: 0.215, crispEvery: 0, frameCap: 0.40)
        static var coarse: Recipe { presets[4] }
    }

    static func makeGrains(_ count: Int, startIndex: Int, recipe r: Recipe = Recipe()) -> [Grain] {
        var grains: [Grain] = []
        for i in 0..<count {
            let crisp = r.crispEvery > 0 && (startIndex + i) % r.crispEvery == r.crispEvery - 1
            let hz = crisp ? Double.random(in: 400...700) : Double.random(in: r.lowHz...r.highHz)
            let periods = crisp ? 2 : 1
            let amplitude = crisp ? Double.random(in: r.ampLow * 0.6...r.ampLow * 1.3) : Double.random(in: r.ampLow...r.ampHigh)
            let units = TrackpadSpeaker.periodUnits(hz)
            let lengthMS = Double(periods * units) / TrackpadSpeaker.unitsPerMS
            grains.append(Grain(hz: 24000 / Double(units), periods: periods, amplitude: amplitude,
                                delayMS: Double.random(in: 0...max(0, 8 - lengthMS))))
        }
        let total = grains.reduce(0) { $0 + $1.amplitude }
        if total > r.frameCap {
            for i in grains.indices { grains[i].amplitude *= r.frameCap / total }
        }
        return grains
    }

    static let maxFrameAmplitude = Recipe().frameCap

    static func dictionary(for grains: [Grain], pulse: Double = 0) -> NSDictionary {
        let flat: NSDictionary = ["Light": 1.0, "Medium": 1.0, "Firm": 1.0]
        let tones = grains.map { g -> NSDictionary in
            let units = TrackpadSpeaker.periodUnits(g.hz)
            return ["Type": "Sine", "Amplitude": g.amplitude, "DelayMS": g.delayMS,
                    "DurationMS": Double(g.periods * units) / TrackpadSpeaker.unitsPerMS,
                    "FrequencykHz": 24.0 / Double(units)]
        }
        return [
            "BaseWaveform": ["Amplitude": pulse, "DurationMS": pulse > 0 ? 4.0 : 8.0, "Type": "Gaussian"] as NSDictionary,
            "BaseMultipliers": flat,
            "Tones": tones as NSArray,
            "ToneMultipliers": flat,
        ]
    }

    /// 8 prebuilt frames for each grain count 1...4, picked at random on every hop.
    /// A pulse recipe plays one base pulse per frame whatever the count (one pulse fits a frame).
    private static func buildPool(_ r: Recipe) -> [[UnsafeMutableRawPointer]] {
        var index = 0
        return (1...4).map { count in
            (0..<8).compactMap { _ in
                defer { index += count }
                let grains: [Grain] = r.pulse > 0 && r.ampHigh <= 0 ? [] : makeGrains(r.pulse > 0 ? 1 : count, startIndex: index, recipe: r)
                return MT.makeActuation(dictionary(for: grains, pulse: r.pulse))
            }
        }
    }

    private func releasePool() {
        for set in pool { for a in set { Unmanaged<AnyObject>.fromOpaque(a).release() } }
        pool = []
    }
}
