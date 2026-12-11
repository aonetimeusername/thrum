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
      --scroll-probe [x y]            page-end check at a point (global, top-left), nothing scrolls:
                                      over text or images that stand still "stuck" (already at the end),
                                      over a canvas or a big pane "unknown" (keeps ticking)
      --scroll-probe real [x y]       posts real 40 pt scrolls there (THRUM_SCROLLS, default 2) and
                                      scrolls back: mid-page "moving", past the end "stuck".
                                      THRUM_SCROLL_STYLE=trackpad: a finger-like glide down, then up
                                      past the top (THRUM_SCROLL_EVENTS × 4 px, default 60)
                                      THRUM_SCROLL_STYLE=flick: THRUM_FLICKS flicks down (default 3),
                                      0.2 s of fingers and a glide each, then as many back up
                                      if the page moved
      --scroll-probe survey           what it would anchor to over every window on screen
      --scroll-probe ends [x y]       where the page under the point ends, read from its structure
      --pressure-probe [seconds] [out.csv]
                                      listens only (the motor stays still): force from the raw finger frames
                                      next to the system's own click stages, to calibrate the thresholds
      --pressure-replay <file.csv> [steps] [deep]
                                      runs press travel over a --pressure-probe recording, motor still:
                                      how many steps would play, and how many land right before a click
      --two-finger-probe [wait s] [out.csv]  listen-only: waits for two fingers, records 25 s of per-finger force
      --trackpads [seconds]           the multitouch devices Thrum sees (force sensors, motor); with seconds, keeps
                                      watching and lists them again when a trackpad comes or goes. Reads only,
                                      writes nothing to Thrum.log
      --zone-apps [name]              how game zones would remember each running app (bundle id, loader, .exe, key);
                                      with a name, only apps whose name or key contains it. Exit 1 if two
                                      different programs would share one key
                                      and size, then says whether pressing one finger moves the other one's force
      --sand-ladder [wait seconds]    A/B for the finger: waits until one finger circles on the trackpad, then
                                      plays six sand recipes for 3 s each, a spoken number before each
      --sand-bench [seconds] [mm/s] [strength]
                                      streams the sand texture at a pretend finger speed (defaults 1.5 s,
                                      60 mm/s, 0.3) with one tick halfway, and prints what the motor took
      --render-panel <out.png>        the menu bar panel as a PNG (THRUM_LANG=en|ru, THRUM_DARK=1, THRUM_EXPAND=1,
                                      THRUM_TEXTURE=1: pointer texture and press travel on)
      --render-zones <out.png>        the game zones editor as a PNG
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
        case "--scroll-probe": return scrollProbe(rest)
        case "--sand-bench": return sandBench(rest)
        case "--sand-ladder": return sandLadder(rest)
        case "--two-finger-probe": return twoFingerProbe(rest)
        case "--zone-apps": return zoneApps(rest.first)
        case "--trackpads": return trackpads(rest.first)
        case "--pressure-probe": return pressureProbe(rest)
        case "--pressure-replay": return pressureReplay(rest)
        case "--render-panel": return Render.panel(to: rest.first ?? "panel.png")
        case "--render-zones": return Render.zones(to: rest.first ?? "zones.png")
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
            Log.write("t=\(tick)s touch frames \(TouchMonitor.shared.frames) fingers \(TouchMonitor.shared.fingerCount) events \(model.input.events) | pulses sent \(s.sent) no-finger \(s.droppedNoTouch) busy \(s.droppedBusy) failed \(s.failed) \(s.lastError) | scroll ticks \(model.input.scroll.ticks) silenced \(model.input.scroll.silenced) end knocks \(model.input.scroll.endKnocks) | edges \(model.input.edges.hits) zoom \(model.gestures.zoomTicks) rotate \(model.gestures.rotateTicks) swipe \(model.gestures.swipeTicks)")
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

    private static func scrollProbe(_ rest: [String]) -> Int32 {
        guard AXIsProcessTrusted() else { print("no Accessibility access: the page-end check is off"); return 1 }
        var args = rest
        let mode = args.first.flatMap { ["real", "survey", "ends"].contains($0) ? $0 : nil }
        if mode != nil { args.removeFirst() }
        if mode == "survey" { return scrollSurvey() }
        var point = CGEvent(source: nil)?.location ?? .zero
        if args.count >= 2, let x = Double(args[0]), let y = Double(args[1]) { point = CGPoint(x: x, y: y) }
        let probe = ScrollMotionProbe()
        if mode == "ends" {
            let started = CACurrentMediaTime()
            let found = probe.findEnds(at: point)
            let ms = (CACurrentMediaTime() - started) * 1000
            guard let found else { print(String(format: "at %.0f,%.0f: can't tell (%.1f ms)", point.x, point.y, ms)); return 1 }
            let f = probe.reader.frame(found.pane) ?? .zero
            print(String(format: "at %.0f,%.0f: bottom %@, top %@ — pane %@ %.0f,%.0f %.0fx%.0f (%.1f ms)", point.x, point.y,
                         "\(found.ends.bottom.map { "\($0)" } ?? "?")", "\(found.ends.top.map { "\($0)" } ?? "?")",
                         probe.reader.role(found.pane) ?? "?", f.minX, f.minY, f.width, f.height, ms))
            return 0
        }
        probe.debug = true
        let first = probe.look(scrolled: .zero, at: point)
        print("at \(Int(point.x)),\(Int(point.y)): \(first)  \(probe.anchorSummary)")
        let down = CGVector(dx: 0, dy: -40)
        if mode == "real" {
            func post(_ dy: Int32) {
                guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0) else { return }
                e.location = point
                e.post(tap: .cghidEventTap)
            }
            if ProcessInfo.processInfo.environment["THRUM_SCROLL_STYLE"] == "flick" {
                // Like flicking: 0.2 s of fingers, then a glide that slows down, THRUM_FLICKS times
                // (default 3), looked at the way Thrum does (fingers and glide, a new gesture each
                // flick). Then the same number of flicks back up, unwatched.
                let flicks = Int(ProcessInfo.processInfo.environment["THRUM_FLICKS"] ?? "") ?? 3
                let start = CACurrentMediaTime()
                var scrolled = CGVector.zero
                var sinceLook = 0
                var moved = false
                func send(_ dy: Int32, phase: Int64, momentum: Int64, look: Bool) {
                    guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0) else { return }
                    e.location = point
                    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                    e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
                    e.post(tap: .cghidEventTap)
                    scrolled.dy += Double(dy)
                    usleep(10_000)
                    sinceLook += 1
                    guard look, sinceLook >= 6 else { return }
                    sinceLook = 0
                    let v = probe.look(scrolled: scrolled, at: point)
                    switch v {
                    case .verdict(let state):
                        scrolled = .zero
                        if state == .moving { moved = true }
                        print(String(format: "  %.2f s: %@", CACurrentMediaTime() - start, "\(state)"))
                    case .anchored: scrolled = .zero
                    default: break
                    }
                }
                func flick(_ sign: Int32, look: Bool) {
                    if look {
                        let r = probe.restart(at: point)
                        if case .kept = r {} else { scrolled = .zero }
                        print(String(format: "  %.2f s: new flick, %@", CACurrentMediaTime() - start, "\(r)"))
                    }
                    for i in 0..<20 { send(12 * sign, phase: i == 0 ? 1 : 2, momentum: 0, look: look) }
                    send(0, phase: 4, momentum: 0, look: false)
                    var speed = 12.0
                    var i = 0
                    while speed >= 1 {
                        send(Int32(speed.rounded()) * sign, phase: 0, momentum: i == 0 ? 1 : 2, look: look)
                        speed *= 0.95
                        i += 1
                    }
                    send(0, phase: 0, momentum: 3, look: false)
                    usleep(250_000)
                }
                print("down:")
                for _ in 0..<flicks { flick(-1, look: true) }
                // Put the page back, unless it never moved (it was at its end already).
                if moved {
                    usleep(300_000)
                    for _ in 0..<flicks { flick(1, look: false) }
                }
                return 0
            }
            if ProcessInfo.processInfo.environment["THRUM_SCROLL_STYLE"] == "trackpad" {
                // Like a finger: 4 px every 10 ms with scroll phases, a look every 60 ms, then the same way back.
                let events = Int(ProcessInfo.processInfo.environment["THRUM_SCROLL_EVENTS"] ?? "") ?? 60
                func glide(_ dy: Int32, look: Bool, count: Int = events) {
                    var scrolled = CGVector.zero
                    for i in 0..<count {
                        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0) else { return }
                        e.location = point
                        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : (i == count - 1 ? 4 : 2))
                        e.post(tap: .cghidEventTap)
                        scrolled.dy += Double(dy)
                        usleep(10_000)
                        if look && i % 6 == 5 {
                            let v = probe.look(scrolled: scrolled, at: point)
                            if case .verdict = v { scrolled = .zero }
                            if case .anchored = v { scrolled = .zero }
                            if case .verdict(let state) = v { print("  t=\(i * 10 + 10) ms: \(state)") }
                        }
                    }
                }
                print("down:")
                glide(-4, look: true)
                usleep(300_000)
                print("back up and on past the top:")
                glide(4, look: true, count: events * 2)
                return 0
            }
            let steps = Int(ProcessInfo.processInfo.environment["THRUM_SCROLLS"] ?? "") ?? 2
            var verdicts: [String] = []
            for _ in 0..<steps {
                post(-40)
                usleep(UInt32(Int(ProcessInfo.processInfo.environment["THRUM_SCROLL_WAIT"] ?? "") ?? 350) * 1000)
                let v = probe.look(scrolled: down, at: point)
                verdicts.append("\(v)")
                print("after a real 40 pt scroll: \(v)")
            }
            post(Int32(40 * steps))          // put the page back
            usleep(200_000)
            return verdicts.first?.contains("moving") == true ? 0 : 1
        }
        usleep(900_000)       // longer than the stuck window of an area never seen moving
        let second = probe.look(scrolled: down, at: point)
        print("after a pretend 40 pt scroll: \(second)")
        if case .verdict = second { return 0 }
        return 1
    }

    /// Anchors over every ordinary window on screen. Reads only; nothing scrolls.
    private static func scrollSurvey() -> Int32 {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where (info[kCGWindowLayer as String] as? Int) == 0 {
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
                  bounds.width >= 300, bounds.height >= 300 else { continue }
            let owner = info[kCGWindowOwnerName as String] as? String ?? "?"
            for (fx, fy) in [(0.5, 0.5), (0.25, 0.6), (0.75, 0.4)] {
                let point = CGPoint(x: bounds.minX + bounds.width * fx, y: bounds.minY + bounds.height * fy)
                let probe = ScrollMotionProbe()
                let outcome = probe.restart(at: point)
                print("\(owner) @\(Int(point.x)),\(Int(point.y)) window \(Int(bounds.width))x\(Int(bounds.height)): \(outcome)  \(probe.anchorSummary)")
            }
        }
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

    /// Streams sand without a finger (the stream itself has no finger gate) and reports timing and CPU.
    static func sandBench(_ args: [String]) -> Int32 {
        let seconds = Double(args.first ?? "") ?? 1.5
        let speed = Double(args.dropFirst().first ?? "") ?? 60
        let strength = Double(args.dropFirst(2).first ?? "") ?? 0.3
        guard MT.hapticsAvailable, !MT.actuatorDevices().isEmpty else { print("actuator not available"); return 1 }
        let stream = TextureStream.shared
        let density = 1.5
        let level = max(0.35, min(1, 0.35 + 0.65 * (speed / 120).squareRoot())) * strength
        let end = CACurrentMediaTime() + seconds
        stream.source = { now in now < end ? (min(SandTexture.maxRate, density * speed), level) : nil }
        let cpu0 = clock()
        let started = CACurrentMediaTime()
        stream.poke()
        Thread.sleep(forTimeInterval: seconds / 2)
        let tickTaken = stream.submit(.tick, intensity: 0.8)
        Thread.sleep(forTimeInterval: seconds / 2 + stream.idleAfter + 0.3)
        let wall = CACurrentMediaTime() - started
        let cpu = Double(clock() - cpu0) / Double(CLOCKS_PER_SEC)
        let s = stream.stats
        print(String(format: "sand %.1f s at %.0f mm/s (%.0f grains/s asked), intensity %.2f", seconds, speed, density * speed, level))
        print("hops \(s.hops), grain frames \(s.grainFrames), grains \(s.grains), pulses \(s.pulses), failed \(s.failed), sessions \(s.sessions)")
        print(String(format: "grains/s actual %.0f, send %.2f ms avg, late hops %d (worst %.1f ms)",
                     Double(s.grains) / seconds, s.grainFrames > 0 ? s.sendMS / Double(s.grainFrames) : 0, s.late, s.worstLateMS))
        print(String(format: "tick through the stream: %@, CPU %.0f %% of one core over %.1f s", tickTaken ? "yes" : "NO", 100 * cpu / wall, wall))
        print("still live after the end: \(stream.isLive ? "YES (bad)" : "no")")
        return s.failed == 0 && tickTaken && !stream.isLive ? 0 : 1
    }


    /// Records force from the finger frames and the system's click events side by side. Nothing is played.
    static func pressureProbe(_ args: [String]) -> Int32 {
        let seconds = Double(args.first ?? "") ?? 60
        let out = args.dropFirst().first ?? "pressure.csv"
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let lock = NSLock()
        var rows: [String] = ["t,kind,pressure,size,stage,fingers"]
        var frames: [(t: Double, p: Float, size: Float)] = []
        var downs: [Double] = [], ups: [Double] = []
        var stageEvents: [(t: Double, stage: Int, p: Float)] = []
        let t0 = CACurrentMediaTime()
        TouchMonitor.shared.onFrame.append { fingers, now in
            guard let f = fingers.first else { return }
            lock.lock()
            frames.append((now - t0, f.pressure, f.size))
            rows.append(String(format: "%.4f,frame,%.3f,%.3f,,%d", now - t0, f.pressure, f.size, fingers.count))
            lock.unlock()
        }
        TouchMonitor.shared.start()
        let mask: NSEvent.EventTypeMask = [.pressure, .leftMouseDown, .leftMouseUp]
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { e in
            let t = CACurrentMediaTime() - t0
            lock.lock()
            switch e.type {
            case .leftMouseDown: downs.append(t); rows.append(String(format: "%.4f,down,,,,", t))
            case .leftMouseUp: ups.append(t); rows.append(String(format: "%.4f,up,,,,", t))
            case .pressure:
                stageEvents.append((t, e.stage, e.pressure))
                rows.append(String(format: "%.4f,stage,%.3f,,%d,", t, e.pressure, e.stage))
            default: break
            }
            lock.unlock()
        }
        print("listening \(Int(seconds)) s: rest a finger, click lightly, then press through to the deep click; repeat a few times")
        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            if let monitor { NSEvent.removeMonitor(monitor) }
            TouchMonitor.shared.stop()
            lock.lock(); defer { lock.unlock() }
            try? rows.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
            func at(_ t: Double) -> Float? {
                frames.min { abs($0.t - t) < abs($1.t - t) }.flatMap { abs($0.t - t) < 0.05 ? $0.p : nil }
            }
            func peak(_ from: Double, _ to: Double) -> Float? { frames.filter { $0.t >= from && $0.t <= to }.map(\.p).max() }
            let all = frames.map(\.p).sorted()
            print("frames with a finger: \(frames.count)" + (all.isEmpty ? "" : String(format: ", force min %.1f, median %.1f, p90 %.1f, max %.1f",
                  all.first!, all[all.count / 2], all[all.count * 9 / 10], all.last!)))
            print("clicks (system): \(downs.count) down, \(ups.count) up")
            for (i, d) in downs.enumerated() {
                let u = ups.first { $0 > d } ?? d + 1
                print(String(format: "  click %d at %.2f s: force at down %@, peak while held %@, held %.2f s", i + 1, d,
                             at(d).map { String(format: "%.1f", $0) } ?? "?", peak(d, u).map { String(format: "%.1f", $0) } ?? "?", u - d))
            }
            let stages = Set(stageEvents.map(\.stage)).sorted()
            print("pressure events seen by a background app: \(stageEvents.count)" + (stages.isEmpty ? "" : ", stages \(stages)"))
            var last = 0
            for e in stageEvents where e.stage != last {
                print(String(format: "  stage %d → %d at %.2f s, frame force %@", last, e.stage, e.t, at(e.t).map { String(format: "%.1f", $0) } ?? "?"))
                last = e.stage
            }
            print("csv: \(out)")
            exit(0)
        }
        app.run()
        return 0
    }


    /// Feeds a recorded force trace through PressureEffect without the motor.
    static func pressureReplay(_ args: [String]) -> Int32 {
        guard let path = args.first, let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("usage: --pressure-replay <file.csv> [steps] [deep]"); return 1
        }
        let effect = PressureEffect()
        effect.enabled = true
        effect.steps = Int(args.dropFirst().first ?? "") ?? 2
        if let deep = Float(args.dropFirst(2).first ?? "") { effect.restoreDeep(deep) }
        var played: [(t: Double, key: String)] = []
        var now = 0.0
        effect.player = { w, _ in played.append((now, w.key)) }
        var downs: [Double] = []
        for line in text.split(separator: "\n").dropFirst() {
            let c = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard c.count >= 3, let t = Double(c[0]) else { continue }
            now = t
            switch c[1] {
            case "frame":
                let f = Finger(id: 1, state: 4, x: 0.5, y: 0.5, size: Float(c[3]) ?? 1, pressure: Float(c[2]) ?? 0)
                effect.process([f], at: t, surface: CGSize(width: 124.8, height: 76.8))
            case "down":
                downs.append(t)
                effect.noteClick(at: t)
            default: break
            }
        }
        let beforeClick = played.filter { p in downs.contains { $0 - p.t >= 0 && $0 - p.t < 0.12 } }
        print("clicks \(downs.count), learned click threshold \(Int(effect.clickThreshold))")
        print("pulses \(played.count): " + Dictionary(grouping: played, by: \.key).map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "))
        print("steps within 120 ms before a click: \(beforeClick.count)")
        for p in played { print(String(format: "  %.2f s %@", p.t, p.key)) }
        return 0
    }


    /// Six sand recipes in a row, so a finger can say which one reads as sand.
    static func sandLadder(_ args: [String]) -> Int32 {
        let wait = args.first.flatMap(Double.init) ?? 1800
        let stages = TextureStream.Recipe.presets.map { (name: $0.name, recipe: $0, intensity: 1.0) }
        guard MT.hapticsAvailable, !MT.actuatorDevices().isEmpty else { print("actuator not available"); return 1 }
        let lock = NSLock()
        var moving = 0, speed = 0.0
        var last: (x: Float, y: Float, t: Double)?
        TouchMonitor.shared.onFrame.append { fingers, now in
            lock.lock(); defer { lock.unlock() }
            guard fingers.count == 1, let f = fingers.first else { last = nil; moving = 0; return }
            if let l = last, now - l.t > 0, now - l.t < 0.05 {
                let s = TouchMonitor.shared.surfaceMM
                let v = hypot(Double(f.x - l.x) * s.width, Double(f.y - l.y) * s.height) / (now - l.t)
                speed += 0.2 * (v - speed)
                moving = speed > 15 ? moving + 1 : 0
            }
            last = (f.x, f.y, now)
        }
        TouchMonitor.shared.start()
        func say(_ text: String) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = ["-v", "Milena", text]
            try? p.run()
        }
        print("waiting up to \(Int(wait)) s for one finger circling on the trackpad")
        let deadline = Date().addingTimeInterval(wait)
        while Date() < deadline {
            lock.lock(); let ready = moving > 30; lock.unlock()
            if ready { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard Date() < deadline else { print("no finger, nothing played"); return 1 }
        let stream = TextureStream.shared
        let words = ["один", "два", "три", "четыре", "пять", "шесть"]
        for (i, stage) in stages.enumerated() {
            say(words[i])
            Thread.sleep(forTimeInterval: 0.9)
            stream.recipe = stage.recipe
            let end = CACurrentMediaTime() + 3
            let level = stage.intensity
            stream.source = { now in now < end ? (90, level) : nil }
            stream.poke()
            Thread.sleep(forTimeInterval: 3.0 + stream.idleAfter + 0.2)
            print("\(i + 1). \(stage.name)")
        }
        say("всё")
        let s = stream.stats
        print("grain frames \(s.grainFrames), grains \(s.grains), failed \(s.failed)")
        Thread.sleep(forTimeInterval: 0.8)
        return 0
    }


    /// The multitouch devices in the IORegistry; with seconds, keeps watching the way the app does and lists them
    /// again after each change (switch a Magic Trackpad off and on meanwhile). The motor stays still.
    private static func trackpads(_ arg: String?) -> Int32 {
        var seconds = 0.0
        if let arg {
            // Int(seconds) below stops the app on infinity or NaN.
            guard let s = Double(arg), s.isFinite, s >= 0, s <= 86_400 else {
                print("--trackpads [seconds]: seconds from 0 to 86400, not \(arg)")
                return 2
            }
            seconds = s
        }
        Log.toFile = false
        func list() {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else {
                print("can't read the IORegistry")
                return
            }
            defer { IOObjectRelease(iterator) }
            var count = 0
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                func prop(_ key: String) -> Any? {
                    IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                func yes(_ key: String) -> String { (prop(key) as? Bool) == true ? "yes" : "no" }
                var entry: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(service, &entry)
                count += 1
                print("\(prop("Product") as? String ?? "?"): \((prop("MT Built-In") as? Bool) == true ? "built-in" : "external"), "
                      + "force sensors \(yes("ForceSupported")), motor \(yes("ActuationSupported")), "
                      + "multitouch id \((prop("Multitouch ID") as? NSNumber)?.uint64Value ?? 0), registry entry \(entry)")
            }
            if count == 0 { print("no multitouch devices") }
        }
        list()
        guard seconds > 0 else { return 0 }
        var known = MT.multitouchServices() ?? []
        let watch = TrackpadWatch(startedWith: { known }, started: { known.count })
        watch.onChange = {
            known = MT.multitouchServices() ?? known
            list()
        }
        watch.start()
        print("watching for \(Int(seconds)) s")
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        return 0
    }

    /// Is the force per finger, or one total shared out? Gas and brake on two thumbs need the first.
    /// What ⌃⌥G would remember for every running app, so a check can see that a game and Steam get different keys.
    static func zoneApps(_ filter: String?) -> Int32 {
        var rows: [(pid: pid_t, bundle: String, loader: String, exe: String, key: String, name: String, program: String)] = []
        for app in NSWorkspace.shared.runningApplications {
            let wine = ZoneApp.isWine(app.bundleIdentifier)
            let args = wine ? ZoneApp.processArguments(app.processIdentifier) : []
            let ref = ZoneApp.of(app)
            let exeArgument = args.first { ZoneApp.windowsExe($0) != nil }
            let row = (pid: app.processIdentifier, bundle: app.bundleIdentifier ?? "-",
                       loader: app.executableURL?.lastPathComponent ?? "-",
                       exe: exeArgument.flatMap(ZoneApp.windowsExe) ?? "-",
                       key: ref?.id ?? "(not remembered)", name: ref?.name ?? app.localizedName ?? "-",
                       program: ZoneApp.program(key: ref?.id ?? "", wine: wine, loader: app.executableURL?.path, exeArgument: exeArgument))
            if let f = filter?.lowercased(), !f.isEmpty,
               ![row.name, row.key, row.bundle, row.loader, row.exe].contains(where: { $0.lowercased().contains(f) }) { continue }
            rows.append(row)
        }
        rows.sort { ($0.key, $0.pid) < ($1.key, $1.pid) }
        print("pid\tbundle\tloader\texe\tkey\tname")
        for r in rows { print("\(r.pid)\t\(r.bundle)\t\(r.loader)\t\(r.exe)\t\(r.key)\t\(r.name)") }
        // Several processes of one program share a key, that's fine; two different programs under one key are not:
        // remembering one would catch the other. A program is the whole .exe path, so two games that both run a
        // Game.exe clash, and one game started from two loader copies doesn't.
        let clashes = ZoneApp.clashes(rows.filter { $0.key != "(not remembered)" }.map { ($0.key, $0.program) })
        for (key, set) in clashes.sorted(by: { $0.key < $1.key }) {
            print("CLASH \(key): " + set.sorted().joined(separator: ", "))
        }
        print(clashes.isEmpty ? "zone-apps: \(rows.count) apps, every key is one program" : "zone-apps: \(clashes.count) shared keys")
        return clashes.isEmpty ? 0 : 1
    }

    static func twoFingerProbe(_ args: [String]) -> Int32 {
        let wait = Double(args.first ?? "") ?? 1800
        let out = args.dropFirst().first ?? "two-fingers.csv"
        let lock = NSLock()
        var rows = ["t,id,x,y,force,size,fingers"]
        var pairs: [(t: Double, a: Float, b: Float, sa: Float, sb: Float)] = []
        var started = -1.0, twoFrames = 0
        let t0 = CACurrentMediaTime()
        TouchMonitor.shared.onFrame.append { fingers, now in
            lock.lock(); defer { lock.unlock() }
            if started < 0 {
                // Two thumbs far apart (a two-finger scroll keeps them side by side).
                // Both in the lower part and away from the edges (a palm on the edge set it off once).
                let inside = fingers.allSatisfy { $0.y < 0.6 && $0.y > 0.02 && $0.x > 0.03 && $0.x < 0.97 }
                let apart = fingers.count == 2 && inside && abs(fingers[0].x - fingers[1].x) > 0.3
                twoFrames = apart ? twoFrames + 1 : 0
                if twoFrames > 60 { started = now }
                return
            }
            guard now - started < 25 else { return }
            for f in fingers {
                rows.append(String(format: "%.4f,%d,%.3f,%.3f,%.1f,%.3f,%d", now - t0, f.id, f.x, f.y, f.pressure, f.size, fingers.count))
            }
            if fingers.count == 2 {
                let s = fingers.sorted { $0.x < $1.x }
                pairs.append((now - t0, s[0].pressure, s[1].pressure, s[0].size, s[1].size))
            }
        }
        TouchMonitor.shared.start()
        print("waiting up to \(Int(wait)) s for two thumbs resting far apart on the lower part of the trackpad")
        let deadline = Date().addingTimeInterval(wait)
        while Date() < deadline {
            lock.lock(); let s = started; lock.unlock()
            if s >= 0, CACurrentMediaTime() - s > 25.5 { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        TouchMonitor.shared.stop()
        lock.lock(); defer { lock.unlock() }
        try? rows.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
        guard pairs.count > 100 else { print("not enough two-finger frames (\(pairs.count))"); return 1 }
        // Baselines: the quietest tenth of each finger. Then: when one finger rises well above its base
        // and the other stays put in size, how much does the other's force move?
        func base(_ v: [Float]) -> Float { let s = v.sorted(); return s[s.count / 10] }
        let ba = base(pairs.map(\.a)), bb = base(pairs.map(\.b))
        func leak(_ press: (Float, Float) -> Bool, _ pick: ((a: Float, b: Float)) -> (Float, Float)) -> String {
            let hit = pairs.filter { press($0.a - ba, $0.b - bb) }
            guard hit.count > 10 else { return "no such presses" }
            let rise = hit.map { pick(($0.a - ba, $0.b - bb)) }
            var pressed: Float = 0, other: Float = 0
            for r in rise { pressed += r.0; other += r.1 }
            pressed /= Float(rise.count); other /= Float(rise.count)
            return String(format: "pressed finger +%.0f, the other +%.0f (%d frames)", pressed, other, hit.count)
        }
        print(String(format: "two-finger frames %d, resting force left %.0f, right %.0f", pairs.count, ba, bb))
        let rightAlone: (Float, Float) -> Bool = { a, b in b > 50 && (a < 25 || b > 3 * a) }
        let leftAlone: (Float, Float) -> Bool = { a, b in a > 50 && (b < 25 || a > 3 * b) }
        let bothPressed: (Float, Float) -> Bool = { a, b in a > 50 && b > 50 }
        let rightFirst: ((a: Float, b: Float)) -> (Float, Float) = { ($0.b, $0.a) }
        let leftFirst: ((a: Float, b: Float)) -> (Float, Float) = { ($0.a, $0.b) }
        print("right pressed alone: " + leak(rightAlone, rightFirst))
        print("left pressed alone:  " + leak(leftAlone, leftFirst))
        print("both pressed:        " + leak(bothPressed, leftFirst))
        print("saved \(out)")
        return 0
    }

}
