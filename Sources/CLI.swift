import AppKit
import AVFoundation
import SwiftUI

/// Command-line modes for checks without the menu bar UI. See CONTRIBUTING.md.
enum CLI {
    static let usage = """
    Thrum — command-line checks (no menu bar icon, no windows)

      --probe                         what is available: actuator, waveforms, touch frames
      --play <name> [strength] [count] [mode]
                                      play a waveform: \(Waveform.presets.map(\.key).joined(separator: ", ")), sys1..sys6, sys15, sys16
                                      mode: recycle | persistent | fresh
      --demo                          every preset once (keep a finger on the trackpad)
      --analyze <audio> [sensitivity] beat detection on a file, the motor stays quiet (THRUM_CSV=hits.csv)
      --selftest                      gestures, screen edges, beat detector, waveforms, versions
      --watch [seconds]               run the effects headless and log counters every second
      --speaker <audio> [seconds] [offset]
                                      experimental: play a file through the trackpad (THRUM_DRY=1: stats only)
      --speaker-tune                  experimental: a known tune twice (8 ms frames, then frames locked to
                                      the note's period); starts when four fingers rest on the trackpad
      --render-panel <out.png>        the menu bar panel as a PNG (THRUM_LANG=en|ru, THRUM_DARK=1, THRUM_EXPAND=1)
      --render-welcome <out.png>      the welcome window as a PNG
      --render-hero <out.png>         the README / site banner
      --render-dmg-background <out.png> [scale]
                                      background picture for the disk image
    """

    /// Returns an exit code if a CLI flag was given, nil to start the normal app.
    static func run(_ args: [String]) -> Int32? {
        guard args.count > 1, args[1].hasPrefix("--") else { return nil }
        Log.echo = true
        let rest = Array(args.dropFirst(2))
        switch args[1] {
        case "--help", "-h": print(usage); return 0
        case "--probe": return probe()
        case "--play": return play(rest)
        case "--demo": return demo()
        case "--analyze": return analyze(rest)
        case "--selftest": return SelfTest.run()
        case "--watch": return watch(Double(rest.first ?? "") ?? 20)
        case "--speaker": return speakerPlay(rest)
        case "--speaker-tune": return speakerTune()
        case "--melody": return melody(rest)
        case "--render-panel": return Render.panel(to: rest.first ?? "panel.png")
        case "--render-welcome": return Render.welcome(to: rest.first ?? "welcome.png")
        case "--render-hero": return Render.hero(to: rest.first ?? "hero.png")
        case "--render-dmg-background": return Render.dmgBackground(to: rest.first ?? "dmg.png", scale: Double(rest.dropFirst().first ?? "") ?? 1)
        default:
            print("unknown flag \(args[1])\n\n\(usage)")
            return 2
        }
    }

    private static func probe() -> Int32 {
        print("MultitouchSupport: \(MT.handle != nil ? "loaded" : "NOT LOADED")")
        print("haptics functions: \(MT.hapticsAvailable ? "ok" : "MISSING"), touch functions: \(MT.touchAvailable ? "ok" : "MISSING")")
        let devices = MT.actuatorDevices()
        print("actuators: \(devices.isEmpty ? "none" : devices.map(\.description).joined(separator: "; "))")
        guard MT.hapticsAvailable else { return 1 }
        for wave in Waveform.presets {
            let ok = MT.makeActuation(wave.dictionary) != nil
            print("waveform \(wave.key): \(ok ? "builds" : "FAILED")")
        }
        TouchMonitor.shared.start()
        print("touch surface: \(TouchMonitor.shared.surfaceMM.width) x \(TouchMonitor.shared.surfaceMM.height) mm, listening 2 s…")
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        print("touch frames in 2 s: \(TouchMonitor.shared.frames) (0 is normal if nobody touched the trackpad)")
        return devices.isEmpty ? 1 : 0
    }

    private static func play(_ rest: [String]) -> Int32 {
        guard let name = rest.first, let wave = Waveform.named(name) else {
            print("which waveform? \(Waveform.presets.map(\.key).joined(separator: ", ")), sys1..sys6, sys15, sys16")
            return 2
        }
        let strength = rest.count > 1 ? Double(rest[1]) ?? 1 : 1
        let count = rest.count > 2 ? Int(rest[2]) ?? 1 : 1
        let mode = rest.count > 3 ? HapticEngine.OpenMode(rawValue: rest[3]) : nil
        let engine = HapticEngine.shared
        engine.start()
        for i in 0..<count {
            engine.playNow(wave, strength: strength, mode: mode)
            if i < count - 1 { engine.drain(); usleep(250_000) }
        }
        engine.drain()
        let s = engine.stats
        print("\(wave.key) x\(count) strength \(strength): sent \(s.sent), failed \(s.failed) \(s.lastError)")
        return s.failed == 0 ? 0 : 1
    }

    private static func demo() -> Int32 {
        let engine = HapticEngine.shared
        engine.start()
        for wave in Waveform.presets {
            print("→ \(wave.key) (\(wave.title))")
            engine.playNow(wave, strength: 1)
            engine.drain()
            usleep(600_000)
        }
        print("sent \(engine.stats.sent), failed \(engine.stats.failed)")
        return engine.stats.failed == 0 ? 0 : 1
    }

    private static func analyze(_ rest: [String]) -> Int32 {
        guard let path = rest.first else { print("--analyze <audio file> [sensitivity 0...1]"); return 2 }
        let sensitivity = rest.count > 1 ? Double(rest[1]) ?? 0.5 : 0.5
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard let file = try? AVAudioFile(forReading: url) else { print("cannot open \(path)"); return 1 }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.processingFormat.sampleRate,
                                   channels: file.processingFormat.channelCount, interleaved: false)!
        let detector = BeatDetector(sampleRate: format.sampleRate)
        detector.sensitivity = sensitivity
        var hits: [BeatDetector.Hit] = []
        let chunk: AVAudioFrameCount = 4096
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return 1 }
        var mono = [Float](repeating: 0, count: Int(chunk))
        let start = Date()
        while file.framePosition < file.length {
            do { try file.read(into: buffer, frameCount: chunk) } catch { print("read error: \(error)"); return 1 }
            let frames = Int(buffer.frameLength)
            if frames == 0 { break }
            let channels = Int(format.channelCount)
            for i in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += buffer.floatChannelData![c][i] }
                mono[i] = sum / Float(channels)
            }
            mono.withUnsafeBufferPointer { detector.process($0.baseAddress!, count: frames) { hits.append($0) } }
        }
        let duration = Double(file.length) / format.sampleRate
        let kicks = hits.filter { $0.kind == .kick }, snares = hits.filter { $0.kind == .snare }
        print(String(format: "%@: %.1f s, analysed in %.2f s, sensitivity %.2f", url.lastPathComponent, duration, Date().timeIntervalSince(start), sensitivity))
        print(String(format: "kick hits: %d (%.2f/s), snare hits: %d (%.2f/s)", kicks.count, Double(kicks.count) / duration, snares.count, Double(snares.count) / duration))
        let gaps = zip(kicks.dropFirst(), kicks).map { $0.time - $1.time }.filter { $0 > 0.2 && $0 < 1.5 }.sorted()
        if !gaps.isEmpty {
            var bpm = 60 / gaps[gaps.count / 2]
            while bpm < 75 { bpm *= 2 }
            while bpm > 185 { bpm /= 2 }
            print(String(format: "tempo from kicks: ~%.0f BPM", bpm))
        }
        if let csv = ProcessInfo.processInfo.environment["THRUM_CSV"] {
            let lines = ["time,kind,strength"] + hits.map { String(format: "%.4f,%@,%.3f", $0.time, $0.kind.rawValue, $0.strength) }
            try? lines.joined(separator: "\n").write(toFile: csv, atomically: true, encoding: .utf8)
            print("all hits → \(csv)")
        }
        print("first hits (time s, kind, strength):")
        for hit in hits.prefix(40) {
            let bar = String(repeating: "█", count: Int(hit.strength * 10))
            print(String(format: "  %7.3f  %@  %.2f %@", hit.time, hit.kind == .kick ? "KICK " : "snare", hit.strength, bar))
        }
        return 0
    }

    private static func watch(_ seconds: Double) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let model = AppModel.shared
        model.start()
        Log.write("watch: \(Int(seconds)) s, scroll/zoom/edges as configured; music \(model.musicOn ? "on" : "off")")
        var tick = 0
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            tick += 1
            let s = HapticEngine.shared.stats
            Log.write("t=\(tick)s touch frames \(TouchMonitor.shared.frames) fingers \(TouchMonitor.shared.fingerCount) events \(model.input.events) | pulses sent \(s.sent) no-finger \(s.droppedNoTouch) busy \(s.droppedBusy) failed \(s.failed) \(s.lastError) | edges \(model.input.edges.hits) zoom \(model.gestures.zoomTicks) rotate \(model.gestures.rotateTicks) swipe \(model.gestures.swipeTicks)")
            if Double(tick) >= seconds {
                timer.invalidate()
                Log.flush()
                exit(0)
            }
        }
        app.run()
        return 0
    }

    // MARK: trackpad as a speaker (experimental)

    /// Beethoven's "Ode to Joy", first phrase (public domain), one voice.
    static let odeToJoy: [(hz: Double, beats: Double)] = {
        let c = 523.25, d = 587.33, e = 659.26, f = 698.46, g = 783.99
        return [(e, 1), (e, 1), (f, 1), (g, 1), (g, 1), (f, 1), (e, 1), (d, 1),
                (c, 1), (c, 1), (d, 1), (e, 1), (e, 1.5), (d, 0.5), (d, 2)]
    }()

    /// One note: fixed 8 ms frames, or frames that last a whole number of the note's periods,
    /// so every frame ends where the next one starts in phase.
    static func noteFrames(_ hz: Double, seconds: Double, locked: Bool) -> (frames: [[SpeakerTone]], style: SpeakerStyle) {
        let tone = [SpeakerTone(hz: hz, amp: 0.2, square: true)]
        guard locked else {
            let style = SpeakerStyle(hopMS: 8, baseMS: 8, toneMS: nil)
            return (Array(repeating: tone, count: max(1, Int(seconds * 1000 / 8))), style)
        }
        let units = TrackpadSpeaker.periodUnits(hz)
        var periods = max(1, Int((8 * TrackpadSpeaker.unitsPerMS / Double(units)).rounded()))
        while periods * units > 255 && periods > 1 { periods -= 1 }
        let hopMS = Double(periods * units) / TrackpadSpeaker.unitsPerMS
        let style = SpeakerStyle(hopMS: hopMS, baseMS: 8, toneMS: nil)
        return (Array(repeating: tone, count: max(1, Int(seconds * 1000 / hopMS))), style)
    }

    private static func speakerTune() -> Int32 {
        guard let speaker = TrackpadSpeaker() else { print("actuator not available"); return 1 }
        TouchMonitor.shared.start()
        Log.write("tune test armed: rest four fingers on the trackpad for a second (waiting up to 15 minutes)")
        let deadline = Date().addingTimeInterval(900)
        var held = 0.0
        while held < 0.8 && Date() < deadline {
            usleep(20_000)
            held = TouchMonitor.shared.fingerCount >= 4 ? held + 0.02 : 0
        }
        guard Date() < deadline else { Log.write("tune test: no four-finger hold, stopping"); return 1 }
        while TouchMonitor.shared.fingerCount > 0 && Date() < deadline { usleep(20_000) }
        usleep(700_000)
        let beat = 0.4
        for (index, locked) in [false, true].enumerated() {
            Log.write("▶ \(index + 1): \(locked ? "frames locked to the note's period" : "fixed 8 ms frames")")
            for note in odeToJoy {
                let part = noteFrames(note.hz, seconds: note.beats * beat - 0.03, locked: locked)
                speaker.play(part.frames, style: part.style, volume: 1)
                usleep(30_000)
            }
            usleep(1_500_000)
        }
        Log.write("tune test done: frames sent \(speaker.framesSent), failed \(speaker.framesFailed), late \(speaker.lateFrames)")
        return speaker.framesFailed == 0 ? 0 : 1
    }

    /// The melody the tracker hears in a file: one line per 8 ms frame (time, MIDI note or -, level).
    private static func melody(_ rest: [String]) -> Int32 {
        guard let path = rest.first else { print("--melody <audio> [seconds] [offset]"); return 2 }
        let seconds = rest.count > 1 ? Double(rest[1]) ?? 30 : 30
        let offset = rest.count > 2 ? Double(rest[2]) ?? 0 : 0
        guard let audio = loadMono(path, offset: offset, seconds: seconds) else { print("cannot read \(path)"); return 1 }
        let tracker = MelodyTracker(sampleRate: audio.rate)
        let start = Date()
        let notes = tracker.notes(for: audio.samples, hopMS: 8)
        var lines = ["time,midi,level"]
        for (i, note) in notes.enumerated() {
            lines.append(String(format: "%.3f,%@,%.2f", offset + Double(i) * 0.008, note.map { String($0.midi) } ?? "-", note?.level ?? 0))
        }
        if let csv = ProcessInfo.processInfo.environment["THRUM_CSV"] {
            try? lines.joined(separator: "\n").write(toFile: csv, atomically: true, encoding: .utf8)
        }
        let voiced = notes.compactMap { $0 }.count
        print(String(format: "%d frames, %d%% with a note, analysed in %.2f s", notes.count, voiced * 100 / max(notes.count, 1), Date().timeIntervalSince(start)))
        return 0
    }

    private static func speakerPlay(_ rest: [String]) -> Int32 {
        guard let path = rest.first else { print("--speaker <audio> [seconds] [offset]"); return 2 }
        let seconds = rest.count > 1 ? Double(rest[1]) ?? 15 : 15
        let offset = rest.count > 2 ? Double(rest[2]) ?? 0 : 0
        let style = SpeakerMode.style
        guard let audio = loadMono(path, offset: offset, seconds: min(seconds, 120)) else { print("cannot read \(path)"); return 1 }
        let analyzer = PartialAnalyzer(sampleRate: audio.rate)
        let frames = analyzer.frames(for: audio.samples, hopMS: style.hopMS)
        if ProcessInfo.processInfo.environment["THRUM_DRY"] == "1" {
            // Dry run: what would be sent; nothing reaches the motor.
            let sums = frames.map { $0.reduce(0) { $0 + $1.amp } }.sorted()
            let voiced = frames.filter { !$0.isEmpty }
            let tones = voiced.isEmpty ? 0 : Double(voiced.map(\.count).reduce(0, +)) / Double(voiced.count)
            let capped = sums.filter { $0 > TrackpadSpeaker.maxTotalAmplitude }.count
            func pct(_ q: Double) -> Double { sums.isEmpty ? 0 : sums[min(sums.count - 1, Int(q * Double(sums.count)))] }
            print(String(format: "%d frames (%.1f s), voiced %d%%, tones per voiced frame %.1f", frames.count, Double(frames.count) * style.hopMS / 1000, voiced.count * 100 / max(frames.count, 1), tones))
            print(String(format: "sum of tone amplitudes: median %.3f, p90 %.3f, max %.3f; frames above the %.2f cap: %d%%", pct(0.5), pct(0.9), sums.last ?? 0, TrackpadSpeaker.maxTotalAmplitude, capped * 100 / max(frames.count, 1)))
            var kept = 0, chosen = 0
            for (prev, cur) in zip(frames, frames.dropFirst()) {
                let before = Set(prev.map { TrackpadSpeaker.periodUnits($0.hz) })
                for t in cur { chosen += 1; if before.contains(TrackpadSpeaker.periodUnits(t.hz)) { kept += 1 } }
            }
            print("notes kept from the previous frame: \(kept * 100 / max(chosen, 1))%")
            return 0
        }
        guard let speaker = TrackpadSpeaker() else { print("actuator not available"); return 1 }
        Log.write("speaker: \(frames.count) frames, \(style)")
        speaker.play(frames, style: style, volume: 0.5)
        Log.write("speaker done: sent \(speaker.framesSent), failed \(speaker.framesFailed), late \(speaker.lateFrames), worst \(String(format: "%.1f", speaker.worstLateMS)) ms")
        return speaker.framesFailed == 0 ? 0 : 1
    }
}
