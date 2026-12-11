import Foundation
import QuartzCore

/// One tone layered on top of the base pulse (same fields as the factory table).
struct Tone: Hashable {
    var shape: String          // "Sine" or "Square"
    var amplitude: Double      // 0...1 (x255 on the wire, scaled by intensity)
    var delayMS: Double        // <= 10 ms
    var durationMS: Double     // <= 10 ms
    var kHz: Double            // >= 0.094 kHz (lower values clamp to ~94 Hz)
}

/// A haptic waveform: either one of the 8 factory actuations or a custom one.
/// Base amplitude is in factory units: the factory clicks use 16...48, the driver clamps to 14...70.
struct Waveform: Hashable, Identifiable {
    let key: String
    let title: String
    var systemID: Int32? = nil
    var amplitude: Double = 0
    var durationMS: Double = 6   // base pulse, clamped by the driver to 4...8
    var tones: [Tone] = []

    var id: String { key }

    var dictionary: NSDictionary {
        let flat: NSDictionary = ["Light": 1.0, "Medium": 1.0, "Firm": 1.0]
        return [
            "BaseWaveform": ["Amplitude": amplitude, "DurationMS": durationMS, "Type": "Gaussian"] as NSDictionary,
            "BaseMultipliers": flat,
            "Tones": tones.map {
                ["Amplitude": $0.amplitude, "DelayMS": $0.delayMS, "DurationMS": $0.durationMS,
                 "FrequencykHz": $0.kHz, "Type": $0.shape] as NSDictionary
            } as NSArray,
            "ToneMultipliers": flat,
        ]
    }
}

extension Waveform {
    /// Short silent tick: scroll steps, texture.
    static let tick = Waveform(key: "tick", title: tr("Tick", "Щелчок"), amplitude: 18, durationMS: 4)
    /// Light tap: zoom steps, buttons under the cursor.
    static let tap = Waveform(key: "tap", title: tr("Tap", "Тап"), amplitude: 26, durationMS: 5)
    /// Knock with a low undertone: screen edges.
    static let knock = Waveform(key: "knock", title: tr("Knock", "Стук"), amplitude: 34, durationMS: 6,
                                tones: [Tone(shape: "Sine", amplitude: 0.08, delayMS: 0, durationMS: 6, kHz: 0.16)])
    /// Firm thump: corners, gesture detents.
    static let thump = Waveform(key: "thump", title: tr("Thump", "Толчок"), amplitude: 44, durationMS: 7,
                                tones: [Tone(shape: "Sine", amplitude: 0.18, delayMS: 0, durationMS: 9, kHz: 0.11)])
    /// Deep bass hit without the click: kick drum.
    static let bass = Waveform(key: "bass", title: tr("Bass", "Бас"), amplitude: 0, durationMS: 6,
                               tones: [Tone(shape: "Sine", amplitude: 0.34, delayMS: 0, durationMS: 10, kHz: 0.1)])
    /// Bright short hit: snare and hats.
    static let snap = Waveform(key: "snap", title: tr("Snap", "Хлопок"), amplitude: 20, durationMS: 4,
                               tones: [Tone(shape: "Sine", amplitude: 0.05, delayMS: 0.5, durationMS: 3, kHz: 0.6)])

    static let presets: [Waveform] = [.tick, .tap, .knock, .thump, .bass, .snap]

    static func system(_ id: Int32) -> Waveform {
        Waveform(key: "sys\(id)", title: tr("System \(id)", "Системный \(id)"), systemID: id)
    }
    static let systemIDs: [Int32] = [1, 2, 3, 4, 5, 6, 15, 16]

    static func named(_ key: String) -> Waveform? {
        if let w = presets.first(where: { $0.key == key }) { return w }
        if key.hasPrefix("sys"), let id = Int32(key.dropFirst(3)), systemIDs.contains(id) { return .system(id) }
        return nil
    }
}

/// Drives the trackpad actuator. Every call is cheap for the caller: the work runs on a private queue.
final class HapticEngine {
    static let shared = HapticEngine()

    /// How the actuator handle is used between pulses (see README, "Проверка мотора").
    enum OpenMode: String, CaseIterable, Identifiable {
        case recycle     // pulse, then close + reopen in the background (default)
        case persistent  // keep one handle open
        case fresh       // new handle for every pulse
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recycle: return tr("Reopen after each pulse", "Переоткрывать")
            case .persistent: return tr("Keep one handle", "Одна ручка")
            case .fresh: return tr("New handle every time", "Каждый раз новая")
            }
        }
    }

    struct Stats {
        var sent = 0
        var failed = 0
        var droppedBusy = 0
        var droppedNoTouch = 0
        var lastError = ""
    }

    // Settings. Written on main, read on the haptic queue; plain values, races are harmless.
    var enabled = true
    var requireTouch = true
    var masterStrength = 1.0
    var openMode: OpenMode = .recycle
    var minInterval = 0.018

    private let queue = DispatchQueue(label: "thrum.haptics", qos: .userInteractive)
    private let lock = NSLock()
    private var inFlight = false
    private var lastPulse = 0.0
    private var _stats = Stats()

    // Queue-confined state.
    private var device: MT.ActuatorDevice?
    private var actuator: UnsafeMutableRawPointer?
    private var opened = false
    private var actuations: [String: UnsafeMutableRawPointer] = [:]

    var stats: Stats { lock.lock(); defer { lock.unlock() }; return _stats }
    /// When the last pulse went out the usual way (the force reading shakes for a moment after one).
    var lastPulseAt: Double { lock.lock(); defer { lock.unlock() }; return lastPulse }
    private(set) var deviceDescription = ""
    /// Lists the Force Touch motors; the self-test passes its own list.
    private let listDevices: () -> [MT.ActuatorDevice]

    init(devices: @escaping () -> [MT.ActuatorDevice] = MT.actuatorDevices) {
        listDevices = devices
    }

    /// Checked on first use and again when trackpads come or go (`refreshAvailability`): the UI asks on every redraw.
    private(set) lazy var isAvailable: Bool = MT.hapticsAvailable && !listDevices().isEmpty

    /// Main thread.
    func refreshAvailability() {
        isAvailable = MT.hapticsAvailable && !listDevices().isEmpty
    }

    func start() {
        queue.async { self.prepare() }
    }

    /// After sleep or a device change: drop the handle and find the device again.
    func reset() {
        queue.async {
            self.close(release: true)
            self.device = nil
            self.prepare()
        }
    }

    /// Request a pulse. Dropped when no finger is on the trackpad (if required) or when
    /// the previous pulse is still being sent / was less than `minInterval` ago.
    /// Game zones are on: the game owns the trackpad, Thrum's own effects stay quiet
    /// (the zones play their own feel through `playNow`).
    var gameMode = false

    func play(_ wave: Waveform, strength: Double) {
        guard enabled, !gameMode else { return }
        if requireTouch && !TouchMonitor.shared.isTouching(within: 0.12) {
            count { $0.droppedNoTouch += 1 }
            return
        }
        // While the sand streams, its thread owns the motor: the pulse goes out on its next hop.
        if TextureStream.shared.submit(wave, intensity: Self.intensity(for: wave, strength: strength * masterStrength)) {
            count { $0.sent += 1 }
            return
        }
        let now = CACurrentMediaTime()
        lock.lock()
        if inFlight || now - lastPulse < minInterval {
            _stats.droppedBusy += 1
            lock.unlock()
            return
        }
        inFlight = true
        lastPulse = now
        lock.unlock()
        let intensity = Self.intensity(for: wave, strength: strength * masterStrength)
        queue.async {
            self.send(wave, intensity: intensity)
            self.lock.lock(); self.inFlight = false; self.lock.unlock()
        }
    }

    /// Tests and demos: never dropped, ignores the finger gate and the master switch.
    func playNow(_ wave: Waveform, strength: Double, mode: OpenMode? = nil) {
        let intensity = Self.intensity(for: wave, strength: strength * masterStrength)
        queue.async { self.send(wave, intensity: intensity, mode: mode) }
    }

    /// Blocks until queued pulses are sent (CLI only).
    func drain() { queue.sync {} }

    /// Maps a strength (slider × master, 0.2...2, 1 = the preset as designed) to the driver's intensity.
    /// The driver clamps the base pulse to 14...70 and the intensity to 0...2, so the slider is spread
    /// over the range that is actually reachable for this waveform: 0.2 → 14, 1 → its amplitude, 2 → max.
    static func intensity(for wave: Waveform, strength: Double) -> Float {
        let level = max(0.2, min(2.0, strength))
        guard wave.systemID == nil, wave.amplitude > 14 else {
            // Tone-only and factory waveforms: plain scale. 0 would mean "factory", keep a floor.
            return Float(max(0.05, min(2.0, level)))
        }
        let a = wave.amplitude, low = 14.0, high = min(70.0, 2 * a)
        let amplitude = level <= 1 ? low + (a - low) * (level - 0.2) / 0.8 : a + (high - a) * (level - 1)
        return Float(max(0.05, min(2.0, amplitude / a)))
    }

    private func count(_ change: (inout Stats) -> Void) {
        lock.lock(); change(&_stats); lock.unlock()
    }

    // MARK: queue-confined

    private func prepare() {
        guard MT.hapticsAvailable else {
            Log.write("haptics: MultitouchSupport functions are missing, haptics disabled")
            return
        }
        if device == nil { lookForDevice(logAlways: true) }
        if device != nil { _ = openIfNeeded() }
    }

    /// No motor (no Force Touch trackpad, or a Magic Trackpad not connected yet) is a normal answer: the
    /// next pulse looks again. Logs at start and wake, otherwise only when the answer changes.
    private func lookForDevice(logAlways: Bool) {
        device = listDevices().first
        let found = device?.description ?? ""
        if logAlways || found != deviceDescription { Log.write("haptics: device \(found.isEmpty ? "none" : found)") }
        deviceDescription = found
    }

    private func openIfNeeded() -> Bool {
        if opened, actuator != nil { return true }
        if device == nil {
            guard MT.hapticsAvailable else { return false }
            lookForDevice(logAlways: false)
            if device == nil { return false }
        }
        if actuator == nil {
            actuator = MT.actuatorCreate!(device!.id)
            if actuator == nil {
                Log.write("haptics: MTActuatorCreateFromDeviceID returned nil")
                return false
            }
        }
        let result = MT.actuatorOpen!(actuator!, 0)
        opened = result == 0
        if !opened {
            Log.write("haptics: open failed: \(MT.describe(result))")
            count { $0.lastError = "open: \(MT.describe(result))" }
        }
        return opened
    }

    private func close(release: Bool) {
        if let a = actuator {
            if opened { _ = MT.actuatorClose!(a) }
            if release { Unmanaged<AnyObject>.fromOpaque(a).release(); actuator = nil }
        }
        opened = false
    }

    private func actuation(for wave: Waveform) -> UnsafeMutableRawPointer? {
        if let a = actuations[wave.key] { return a }
        guard let a = MT.makeActuation(wave.dictionary) else {
            Log.write("haptics: could not build waveform \(wave.key)")
            return nil
        }
        actuations[wave.key] = a
        return a
    }

    private func send(_ wave: Waveform, intensity: Float, mode: OpenMode? = nil) {
        guard openIfNeeded(), let handle = actuator else {
            count { $0.failed += 1 }
            return
        }
        let result: Int32
        if let id = wave.systemID {
            result = MT.actuatorActuate!(handle, id, 0, intensity, 1.0)
        } else if let act = actuation(for: wave) {
            result = MT.actuationActuate!(act, handle, intensity, 1.0, 0)
        } else {
            count { $0.failed += 1 }
            return
        }
        if result == 0 {
            count { $0.sent += 1 }
        } else {
            count { $0.failed += 1; $0.lastError = MT.describe(result) }
            Log.write("haptics: actuate \(wave.key) failed: \(MT.describe(result)), reopening")
            close(release: true)
            return
        }
        switch mode ?? openMode {
        case .persistent:
            break
        case .recycle:
            // Let the pulse finish, then get a new open handle ready for the next one.
            usleep(6_000)
            close(release: false)
            _ = openIfNeeded()
        case .fresh:
            usleep(6_000)
            close(release: true)
        }
    }
}
