import Foundation
import QuartzCore

/// Beat haptics: system audio -> BeatDetector -> pulses timed to when the sound reaches your ears.
final class MusicEffect: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case bass    // kick drum / bass only
        case rhythm  // kick + snare/claps
        var id: String { rawValue }
        var title: String { self == .bass ? tr("Bass only", "Только бас") : tr("Bass + drums", "Бас и ударные") }
    }

    // Settings (main thread).
    var strength = 1.0
    var sensitivity = 0.5
    var mode = Mode.rhythm
    var offsetMS = 0.0

    // UI state.
    @Published private(set) var running = false
    @Published private(set) var level = -90.0
    @Published private(set) var beatFlash = false
    @Published private(set) var bpm: Int?
    @Published private(set) var status = ""

    private let tap = SystemAudioTap()
    private let pulseQueue = DispatchQueue(label: "thrum.beat-pulses", qos: .userInteractive)
    private var detector: BeatDetector?      // audio thread only
    private var resetDetector = false
    private var processed = 0                // samples processed so far
    private var latency = 0.02
    private var kickTimes: [Double] = []
    private var lastUIUpdate = 0.0
    private var heardAnything = false
    /// After a failed start, `start()` tries again only after this pause, or at once after `stop()` (the switch going
    /// off and on): every settings change calls it, and dragging a slider rebuilt the capture dozens of times a second.
    static let retryAfter = 10.0
    private var failedAt: Double?
    /// Starts the system audio capture; the self-test stands in one that fails.
    lazy var startCapture: () throws -> Void = { [unowned self] in try self.tap.start() }

    init() {
        tap.onSamples = { [weak self] samples, count, rate in
            self?.consume(samples, count: count, rate: rate)
        }
        tap.onOutputChange = { [weak self] in
            guard let self, self.running else { return }
            self.stop()
            self.start()
        }
    }

    func start() {
        guard !running else { return }
        if let failedAt, CACurrentMediaTime() - failedAt < Self.retryAfter { return }
        let out = SystemAudioTap.outputLatency()
        latency = out.seconds
        processed = 0
        kickTimes = []
        heardAnything = false
        do {
            try startCapture()
            failedAt = nil
            running = true
            status = tr("Listening to “\(out.name)”, \(Int(latency * 1000)) ms delay", "Слушаю «\(out.name)», задержка \(Int(latency * 1000)) мс")
            Log.write("music: started, output \(out.name), latency \(Int(latency * 1000)) ms")
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, self.running, !self.heardAnything else { return }
                self.status = tr("Silence. Play some music. If it plays and the bar doesn't move, allow System Audio Recording.", "Тишина: включи музыку. Если играет, а полоска стоит, разреши запись системного звука.")
            }
        } catch {
            running = false
            failedAt = CACurrentMediaTime()
            status = tr("Couldn't start: ", "Не запустилось: ") + error.localizedDescription
            Log.write("music: start failed: \(error.localizedDescription)")
        }
    }

    /// Lively values for screenshots.
    func showcase() {
        level = -9
        bpm = 128
        beatFlash = true
    }

    func stop() {
        if failedAt != nil { failedAt = nil; status = "" }   // switched off after a failure: the next start tries at once
        guard running else { return }
        tap.stop()
        running = false
        level = -90
        bpm = nil
        status = ""
        resetDetector = true
    }

    // Audio thread.
    private func consume(_ samples: UnsafePointer<Float>, count: Int, rate: Double) {
        if resetDetector || detector == nil || detector!.sampleRate != rate {
            resetDetector = false
            let d = BeatDetector(sampleRate: rate)
            d.sensitivity = sensitivity
            detector = d
            processed = 0
        }
        guard let detector else { return }
        detector.sensitivity = sensitivity
        var hits: [BeatDetector.Hit] = []
        detector.process(samples, count: count) { hits.append($0) }
        processed += count
        let bufferEnd = Double(processed) / rate
        for hit in hits { schedule(hit, age: bufferEnd - hit.time) }

        let now = CACurrentMediaTime()
        if now - lastUIUpdate > 0.07 {
            lastUIUpdate = now
            let lvl = detector.level
            if lvl > -60 { heardAnything = true }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.level = lvl
                if self.heardAnything, self.status.hasPrefix(tr("Silence", "Тишина")) { self.status = "" }
            }
        }
    }

    private func schedule(_ hit: BeatDetector.Hit, age: Double) {
        if hit.kind == .snare && mode == .bass { return }
        if hit.kind == .kick { trackTempo(hit.time) }
        let delay = max(0, latency + offsetMS / 1000 - age)
        let wave: Waveform = hit.kind == .kick ? .bass : .snap
        let power = hit.kind == .kick ? strength * (0.55 + 0.45 * hit.strength)
                                      : strength * 0.75 * (0.5 + 0.5 * hit.strength)
        pulseQueue.asyncAfter(deadline: .now() + delay) {
            HapticEngine.shared.play(wave, strength: power)
        }
        if hit.kind == .kick {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.beatFlash.toggle()
            }
        }
    }

    private func trackTempo(_ time: Double) {
        kickTimes.append(time)
        if kickTimes.count > 12 { kickTimes.removeFirst(kickTimes.count - 12) }
        guard kickTimes.count >= 6 else { return }
        let gaps = zip(kickTimes.dropFirst(), kickTimes).map { $0 - $1 }.filter { $0 > 0.2 && $0 < 1.5 }.sorted()
        guard gaps.count >= 4 else { return }
        var tempo = 60 / gaps[gaps.count / 2]
        while tempo < 75 { tempo *= 2 }
        while tempo > 185 { tempo /= 2 }
        let value = Int(tempo.rounded())
        DispatchQueue.main.async { [weak self] in self?.bpm = value }
    }
}
