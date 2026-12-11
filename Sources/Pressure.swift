import AppKit
import IOKit
import QuartzCore

// Force Touch: the glass sits on force sensors and both clicks are played by the motor.
// The raw finger frames carry the force (+52), in the driver's own units. On a MacBook Pro M3 Pro
// with the click set to Medium, the first click fired at ~130 and let go at ~70 (08.12.2026).
// A background app gets no click stages from macOS (a global monitor sees 0 pressure events),
// so the first-click threshold is learned from this Mac's own clicks; the deep click only from
// presses on Thrum's own panel, where macOS does send the stages.

extension Waveform {
    /// Bump on the way down to the click: a short base pulse just above the driver floor (14) with a
    /// low undertone. Tone-only bumps (0.09-0.14) were sent but not felt on 08.12.2026.
    static let step = Waveform(key: "step", title: tr("Step", "Ступенька"), amplitude: 17, durationMS: 4,
                               tones: [Tone(shape: "Sine", amplitude: 0.06, delayMS: 0, durationMS: 5.9, kHz: 0.17)])
    /// Firmer bump between the click and the deep click.
    static let deepStep = Waveform(key: "deepstep", title: tr("Deep step", "Глубокая ступенька"), amplitude: 24, durationMS: 5,
                                   tones: [Tone(shape: "Sine", amplitude: 0.10, delayMS: 0, durationMS: 7.1, kHz: 0.14)])
}

/// "Press travel": faint steps while you press slowly toward the click, firmer ones on the way to
/// the deep click once it is calibrated, and a low thud at the bottom.
final class PressureEffect {
    var enabled = false
    var strength = 1.0
    /// Steps per stage (before the click, and between the click and the deep click), 1...3.
    var steps = 2
    /// Where pulses go; the self-test and the replay count them instead.
    var player: (Waveform, Double) -> Void = { HapticEngine.shared.play($0, strength: $1) }
    /// A new deep-click threshold was learned (to save it).
    var onDeepLearned: ((Float) -> Void)?
    /// Off while the game zones are on: most clicks then are the zones' own, sent below the real click, and
    /// learning from them would pull the threshold lower with every one. See `setLearnsClicks`.
    private(set) var learnsClicks = true
    private var learnsAgainAt = -Double.infinity
    /// After the zones go off, a click of theirs may still be on its way to the event monitor.
    static let learnAgainAfter = 0.5

    /// Click learning stops while the game zones are on and starts again `learnAgainAfter` after they go off.
    func setLearnsClicks(_ on: Bool, at now: Double) {
        lock.lock(); defer { lock.unlock() }
        if on && !learnsClicks { learnsAgainAt = now + Self.learnAgainAfter }
        learnsClicks = on
    }

    static let defaultClick: Float = 130
    /// Force at a click below this is a tap-to-click, not a press.
    static let minClick: Float = 40
    /// Ordinary clicks go from a light touch to the click in 40–100 ms (~1500–2500 units/s).
    /// Steps before the click only play on a deliberate, slower press.
    static let slowRise: Float = 700
    /// Steps after the click: a quick hard click overshoots past them for 30–60 ms; a deep press doesn't hurry.
    static let slowDeepRise: Float = 1500
    /// A step waits this long and is dropped if the press turns out to be a quick click.
    static let confirm = 0.04
    static let stillSpeed = 8.0          // mm/s
    static let quietAfterPulse = 0.025   // s: a pulse shakes the force reading

    /// Whether a trackpad with force sensors is there (IORegistry "ForceSupported"). Asked at start and again when
    /// trackpads come or go (`refreshForceSupported`, main thread).
    private(set) static var forceSupported = readForceSupported()

    static func refreshForceSupported() { forceSupported = readForceSupported() }

    private static func readForceSupported() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let v = IORegistryEntryCreateCFProperty(service, "ForceSupported" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool, v {
                return true
            }
        }
        return false
    }

    private let lock = NSLock()
    private var _force: Float = 0
    private var rate: Float = 0
    private var speed = 0.0
    private var last: (id: Int32, x: Float, y: Float, f: Float, t: Double)?
    private var history = 0
    private var lastFrameAt = -10.0
    private var clickForces: [Float] = []
    private var deepForces: [Float] = []
    private var lastStage = 0
    private var armedPre = [Bool](repeating: true, count: 3)
    private var armedPost = [Bool](repeating: true, count: 3)
    private var armedDeep = true
    private var lastOwnPulse = -10.0
    private var recent: [(t: Double, f: Float)] = []
    /// Steps crossed and waiting to be confirmed, oldest first. A step crossed while another still waits used to be
    /// dropped; now it plays after it, `confirm` later at the earliest, so the two are felt apart.
    private var pending: [(pre: Bool, index: Int, at: Double)] = []
    private var _stepsPlayed = 0, _deepPlayed = 0

    var force: Float { lock.lock(); defer { lock.unlock() }; return _force }
    var stepsPlayed: Int { lock.lock(); defer { lock.unlock() }; return _stepsPlayed }
    var deepPlayed: Int { lock.lock(); defer { lock.unlock() }; return _deepPlayed }
    var clickSamples: Int { lock.lock(); defer { lock.unlock() }; return clickForces.count }

    /// Force at which the first click fires: a low percentile of the force seen at real clicks,
    /// because the force at the mouse-down event only overshoots the threshold (slow presses
    /// clicked at 119–124, quick ones showed up to 420).
    var clickThreshold: Float { lock.lock(); defer { lock.unlock() }; return clickLocked }
    /// Force at the deep click, once calibrated on Thrum's panel.
    var deepThreshold: Float? { lock.lock(); defer { lock.unlock() }; return deepLocked }

    private var clickLocked: Float {
        guard clickForces.count >= 3 else { return Self.defaultClick }
        let s = clickForces.sorted()
        return s[s.count / 10]
    }
    private var deepLocked: Float? {
        // The stage fires at the threshold; a quick press overshoots past it before the event
        // arrives (330, 373, then 549 on the same Mac), so the lowest sample is the closest.
        deepForces.min()
    }

    /// A threshold saved from an earlier calibration.
    func restoreDeep(_ value: Float) {
        guard value > 0 else { return }
        lock.lock(); deepForces = [value]; lock.unlock()
    }

    /// A resting finger stays under ~0.55 of the click force (p99 68, max 88 against a click at ~120),
    /// so the first step sits above that; the last one leaves room to confirm before the click.
    private func preLevels(_ t1: Float) -> [Float] {
        let n = max(1, min(3, steps))
        if n == 1 { return [t1 * 0.7] }
        return (0..<n).map { t1 * (0.6 + 0.2 * Float($0) / Float(n - 1)) }
    }

    private func postLevels(_ t1: Float, _ t2: Float) -> [Float] {
        let n = max(1, min(3, steps))
        if n == 1 { return [t1 + (t2 - t1) * 0.5] }
        return (0..<n).map { t1 + (t2 - t1) * (0.3 + 0.45 * Float($0) / Float(n - 1)) }
    }

    /// Raw frames (touching fingers), ~120 per second.
    func process(_ fingers: [Finger], at now: Double, surface: CGSize) {
        var toPlay: [(Waveform, Double)] = []
        lock.lock()
        lastFrameAt = now
        guard fingers.count == 1, let f = fingers.first else {
            _force = 0; rate = 0; speed = 0; last = nil; history = 0; recent = []; pending = []
            armedPre = armedPre.map { _ in true }; armedPost = armedPost.map { _ in true }; armedDeep = true
            lock.unlock()
            return
        }
        // Junk in the frame (see Finger.isSane): its force would be learned as the click, and keeping the force from
        // before it would let a click right after learn that one instead. So it counts as no force, and what waits
        // is dropped. The steps stay as they are: what this press played stays played, and a new press starts low
        // and arms them again by itself.
        guard f.isSane else {
            _force = 0; rate = 0; speed = 0; last = nil; history = 0; recent = []; pending = []
            lock.unlock()
            return
        }
        if let l = last, l.id == f.id, now - l.t > 0, now - l.t < 0.05 {
            let dt = now - l.t
            let dx = Double(f.x - l.x) * surface.width, dy = Double(f.y - l.y) * surface.height
            let k = 1 - exp(-dt / 0.03)
            speed += k * (hypot(dx, dy) / dt - speed)
            rate += Float(k) * ((f.pressure - l.f) / Float(dt) - rate)
            history += 1
        } else {
            speed = 0; rate = 0; history = 0
        }
        last = (f.id, f.x, f.y, f.pressure, now)
        _force = f.pressure
        let force = f.pressure
        // Rise over the last ~20 ms, unsmoothed: the smoothed rate lags behind a quick click.
        recent.append((now, force))
        recent.removeAll { now - $0.t > 0.025 }
        let rise: Float = recent.count >= 2 && now - recent[0].t > 0.005
            ? (force - recent[0].f) / Float(now - recent[0].t) : rate
        let t1 = clickLocked, t2 = deepLocked
        let release = 0.15 * t1
        let pre = preLevels(t1)
        let post = t2.map { postLevels(t1, $0) } ?? []
        let settled = history >= 3 && speed < Self.stillSpeed
            && now - max(lastOwnPulse, HapticEngine.shared.lastPulseAt) >= Self.quietAfterPulse

        // A step plays only after the press has stayed slow for `confirm`: a quick click would
        // otherwise get it 20–45 ms before the system's own click and smear into it.
        // A quick click, a slide or easing off cancels what waits; the oldest step left plays once confirmed.
        // Switched off, nothing that waits plays.
        if !enabled { pending = [] }
        pending.removeAll { p in
            let level = p.pre ? pre[min(p.index, pre.count - 1)] : (post.isEmpty ? .infinity : post[min(p.index, post.count - 1)])
            let tooFast = rise > (p.pre ? Self.slowRise : Self.slowDeepRise)
            return force < level - release / 2 || tooFast || speed >= Self.stillSpeed || (p.pre && force >= t1 * 0.95)
        }
        if let p = pending.first, now - p.at >= Self.confirm {
            toPlay.append((p.pre ? .step : .deepStep, strength))
            pending.removeFirst()
            if !pending.isEmpty { pending[0].at = max(pending[0].at, now) }
        }
        for (i, level) in pre.enumerated() {
            if armedPre[i], force >= level {
                armedPre[i] = false
                let timeToClick = (t1 - force) / max(rise, 1)
                if enabled, settled, rise < Self.slowRise, timeToClick > 0.08 { pending.append((true, i, now)) }
            } else if !armedPre[i], force < level - release {
                armedPre[i] = true
            }
        }
        if let t2, t2 > t1 * 1.2 {
            for (i, level) in post.enumerated() {
                if armedPost[i], force >= level {
                    armedPost[i] = false
                    if enabled, settled, rise < Self.slowDeepRise { pending.append((false, i, now)) }
                } else if !armedPost[i], force < level - release {
                    armedPost[i] = true
                }
            }
            if armedDeep, force >= t2 {
                armedDeep = false
                // A deep step still waiting is below the deep click: played after its thud, it would come out of order.
                pending.removeAll { !$0.pre }
                if enabled, history >= 3 { toPlay.append((.bass, strength * 0.8)) }
            } else if !armedDeep, force < t2 * 0.75 {
                armedDeep = true
            }
        }
        if !toPlay.isEmpty {
            lastOwnPulse = now
            for (w, _) in toPlay { if w.key == "bass" { _deepPlayed += 1 } else { _stepsPlayed += 1 } }
        }
        lock.unlock()
        // One pulse per frame at most: the strongest.
        if let p = toPlay.max(by: { $0.0.priority < $1.0.priority }) { player(p.0, p.1) }
    }

    /// The system click went down (global monitor). Learns the click threshold from the force now.
    func noteClick(at now: Double) {
        lock.lock(); defer { lock.unlock() }
        pending.removeAll { $0.pre }
        guard learnsClicks, now >= learnsAgainAt, now - lastFrameAt < 0.03, _force >= Self.minClick else { return }
        clickForces.append(_force)
        if clickForces.count > 15 { clickForces.removeFirst() }
    }

    /// Click stages from macOS. These arrive only over Thrum's own windows (local monitor).
    func noteStage(_ stage: Int, at now: Double) {
        var learned: Float?
        lock.lock()
        if stage == 2, lastStage < 2, now - lastFrameAt < 0.03, _force > clickLocked * 1.3 {
            deepForces.append(_force)
            if deepForces.count > 5 { deepForces.removeFirst() }
            learned = deepLocked
        }
        lastStage = stage
        lock.unlock()
        if let learned { onDeepLearned?(learned) }
    }
}
