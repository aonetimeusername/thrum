import Foundation
import QuartzCore

/// Experimental "trackpad speaker": whatever the Mac plays is resynthesised as up to 5 tones per
/// 8 ms frame and played by the haptic motor. Optionally mutes the Mac's own output.
///
/// The motor works without a break in this mode, and nobody knows how that affects it over time,
/// so the mode is quiet by default and turns itself off after `autoOffMinutes`.
final class SpeakerMode: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var level = -90.0
    @Published private(set) var status = ""
    /// Called on main when the mode stopped by itself (auto-off), so the switch can follow.
    var onStoppedBySelf: (() -> Void)?

    enum Sound: String, CaseIterable, Identifiable {
        case melody   // the lead line as one tone, like a ringtone, with a pulse on every kick
        case mix      // the five loudest frequencies of everything
        var id: String { rawValue }
        var title: String { self == .melody ? tr("Melody", "Мелодия") : tr("Whole mix", "Весь звук") }
    }

    var volume = 0.5
    var sound = Sound.melody
    var muteSpeakers = true
    var autoOffMinutes = 5.0

    static let style = SpeakerStyle(hopMS: 8, baseMS: 8, toneMS: nil)
    /// Lowest partial: one period has to fit into the 8 ms frame (24000 / 192 units = 125 Hz).
    static let minHz = 125.0

    private let tap = SystemAudioTap()
    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: 16384)
    private var written = 0
    private var sampleRate = 48000.0
    private var stopRequested = false
    private var loopDone = DispatchSemaphore(value: 0)
    private var session = 0
    private var lastLevelUpdate = 0.0
    private var heard = false
    private var beats: BeatDetector?
    private var pendingKick = 0.0   // strength of a kick heard since the last frame (lock)
    /// Frames sent in this run (stats line).
    private(set) var framesSent = 0
    /// A start failed: no new tries until the switch has gone off (it is turned off right after the failure).
    private var failed = false
    /// Opens the motor for the speaker; the self-test stands in one that fails.
    var makeSpeaker: () -> TrackpadSpeaker? = { TrackpadSpeaker() }

    init() {
        tap.onSamples = { [weak self] samples, count, rate in self?.push(samples, count: count, rate: rate) }
        tap.onOutputChange = { [weak self] in
            guard let self, self.running else { return }
            self.stop()
            self.start()
        }
    }

    private var playingStatus: String {
        muteSpeakers ? tr("Playing through the trackpad, speakers muted", "Играет из трекпада, динамики мака молчат")
                     : tr("Playing through the trackpad and the speakers", "Играет из трекпада и из динамиков")
    }

    func start() {
        guard !running, !failed else { return }
        guard let speaker = makeSpeaker() else {
            status = tr("Couldn't open the haptic motor", "Не открылся вибромотор")
            giveUp()
            return
        }
        lock.lock(); written = 0; ring = [Float](repeating: 0, count: ring.count); pendingKick = 0; beats = nil; lock.unlock()
        heard = false
        do {
            try tap.start(mute: muteSpeakers)
        } catch {
            status = tr("Couldn't capture the Mac's sound: ", "Не получилось взять звук мака: ") + error.localizedDescription
            Log.write("speaker mode: tap failed: \(error.localizedDescription)")
            giveUp()
            return
        }
        sampleRate = tap.sampleRate
        stopRequested = false
        loopDone = DispatchSemaphore(value: 0)
        running = true
        session += 1
        let mySession = session
        status = playingStatus
        Log.write("speaker mode: on, \(Int(sampleRate)) Hz, mute \(muteSpeakers), volume \(volume)")

        let thread = Thread { [weak self] in self?.loop(speaker) }
        thread.qualityOfService = .userInteractive
        thread.name = "thrum.speaker"
        thread.start()

        DispatchQueue.main.asyncAfter(deadline: .now() + autoOffMinutes * 60) { [weak self] in
            guard let self, self.running, self.session == mySession else { return }
            self.stop()
            self.status = tr("Turned itself off after \(Int(self.autoOffMinutes)) minutes to give the motor a rest.",
                             "Выключился сам через \(Int(self.autoOffMinutes)) минут, чтобы мотор отдохнул.")
            Log.write("speaker mode: auto-off")
            self.onStoppedBySelf?()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.running, self.session == mySession, !self.heard else { return }
            self.status = tr("Silence. Play some music. If it plays and the bar doesn't move, allow System Audio Recording.",
                             "Тишина: включи музыку. Если играет, а полоска стоит, разреши запись системного звука.")
        }
    }

    /// A failed start turns the switch off, so the sand and the beat haptics come back and the motor isn't reopened
    /// on every settings change. On the next turn of the main loop: this runs inside the switch's own change.
    private func giveUp() {
        failed = true
        DispatchQueue.main.async { [weak self] in self?.onStoppedBySelf?() }
    }

    func stop() {
        failed = false   // the switch went off: the next start tries again (the error stays on screen until then)
        guard running else { return }
        stopRequested = true
        tap.stop()
        _ = loopDone.wait(timeout: .now() + 0.5)
        running = false
        level = -90
        status = ""
        Log.write("speaker mode: off")
    }

    /// Restart with settings that need a new tap (mute on/off).
    func restartIfRunning() {
        guard running else { return }
        stop()
        start()
    }

    // Audio thread: keep the latest samples.
    private func push(_ samples: UnsafePointer<Float>, count: Int, rate: Double) {
        var peak: Float = 0
        if beats == nil || beats!.sampleRate != rate { beats = BeatDetector(sampleRate: rate) }
        var kick = 0.0
        beats?.process(samples, count: count) { hit in
            if hit.kind == .kick { kick = max(kick, hit.strength) }
        }
        lock.lock()
        if kick > 0 { pendingKick = max(pendingKick, kick) }
        let n = ring.count
        for i in 0..<count {
            let x = samples[i]
            ring[(written + i) % n] = x
            peak = max(peak, abs(x))
        }
        written += count
        lock.unlock()
        let now = CACurrentMediaTime()
        guard now - lastLevelUpdate > 0.07 else { return }
        lastLevelUpdate = now
        let db = 20 * log10(Double(peak) + 1e-9)
        if db > -50 { heard = true }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.level = db
            if self.heard, self.status.hasPrefix(tr("Silence", "Тишина")) { self.status = self.playingStatus }
        }
    }

    // Speaker thread: every 8 ms, analyse the newest window and send one frame.
    private func loop(_ speaker: TrackpadSpeaker) {
        defer { loopDone.signal() }
        let analyzer = PartialAnalyzer(sampleRate: sampleRate)
        analyzer.clarity = true
        let melody = MelodyTracker(sampleRate: sampleRate)
        var window = [Float](repeating: 0, count: analyzer.size)
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let hopTicks = UInt64(Self.style.hopMS * 1_000_000) * UInt64(timebase.denom) / UInt64(timebase.numer)
        var deadline = mach_absolute_time()
        var lastWasSilent = true
        var smoothLevel = 0.0
        while !stopRequested {
            var hopTicksNow = hopTicks
            lock.lock()
            let n = ring.count, end = written
            for i in 0..<window.count {
                let index = end - window.count + i
                window[i] = index >= 0 ? ring[index % n] : 0
            }
            let kick = pendingKick
            pendingKick = 0
            lock.unlock()
            let tones: [SpeakerTone]
            var pulse = 0.0
            var frameStyle = Self.style
            switch sound {
            case .melody:
                let note = window.withUnsafeBufferPointer { melody.track($0.baseAddress!) }
                if let note {
                    // Fast attack, ~50 ms release, so the line breathes with the singer.
                    smoothLevel = max(note.level, smoothLevel * 0.85)
                    let a = 0.07 + 0.15 * smoothLevel
                    // A soft voice: the fundamental with a little second and third harmonic, no square-wave buzz.
                    tones = [SpeakerTone(hz: note.hz, amp: a),
                             SpeakerTone(hz: note.hz * 2, amp: a * 0.35),
                             SpeakerTone(hz: note.hz * 3, amp: a * 0.15)]
                    // Frames last a whole number of the note's periods, so the tone runs on without a click
                    // at every frame boundary (the harmonics fit the same frame).
                    let units = TrackpadSpeaker.periodUnits(note.hz)
                    var periods = max(1, Int((Self.style.hopMS * TrackpadSpeaker.unitsPerMS / Double(units)).rounded()))
                    while periods * units > 255 && periods > 1 { periods -= 1 }
                    let hopMS = Double(periods * units) / TrackpadSpeaker.unitsPerMS
                    frameStyle = SpeakerStyle(hopMS: hopMS, baseMS: 8, toneMS: nil)
                    hopTicksNow = UInt64(hopMS * 1_000_000) * UInt64(timebase.denom) / UInt64(timebase.numer)
                } else {
                    smoothLevel *= 0.85
                    tones = []
                }
                if kick > 0 { pulse = 18 + 22 * kick }
            case .mix:
                tones = window.withUnsafeBufferPointer {
                    analyzer.partials($0.baseAddress!, maxCount: TrackpadSpeaker.maxTones, minHz: Self.minHz, maxHz: 4000)
                }
            }
            if !tones.isEmpty || pulse > 0 || !lastWasSilent {
                speaker.send(tones, style: frameStyle, volume: volume, pulse: pulse)
                framesSent = speaker.framesSent
            }
            lastWasSilent = tones.isEmpty && pulse == 0
            deadline += hopTicksNow
            let now = mach_absolute_time()
            if now > deadline + 4 * hopTicksNow { deadline = now }   // fell behind (sleep, load): resync
            mach_wait_until(deadline)
        }
        speaker.send([], style: Self.style)
        Log.write("speaker mode: frames sent \(speaker.framesSent), failed \(speaker.framesFailed)")
    }
}
