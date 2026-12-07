import Accelerate
import AVFoundation
import Foundation

/// Experimental: the trackpad as a loudspeaker.
///
/// The actuator plays parametric waveforms: a base pulse plus tones (sine/square, 94 Hz...12 kHz,
/// up to ~10.6 ms each, time unit 1/24 ms). The dictionary parser keeps at most 5 tones per waveform.
/// So sound goes out as a stream of frames, one every `hopMS`, each with the 5 strongest partials
/// of the music at that moment and the base pulse switched off.
struct SpeakerTone {
    var hz: Double
    var amp: Double            // tone amplitude in factory units (0...1, x255 on the wire)
    var square = false
}

struct SpeakerStyle: CustomStringConvertible {
    var hopMS = 8.0
    var baseMS = 8.0           // base pulse length (amplitude 0); may bound how long the frame plays
    var toneMS: Double? = nil  // nil: whole periods that fit into the hop (phase-continuous)
    var description: String {
        "hop \(hopMS) ms, base \(baseMS) ms, tone " + (toneMS.map { "\($0) ms" } ?? "whole periods")
    }
}

final class TrackpadSpeaker {
    static let maxTones = 5
    /// Safety cap for the sum of tone amplitudes: the strongest single tone in the factory table.
    static let maxTotalAmplitude = 0.29
    static let unitsPerMS = 24.0

    private var actuator: UnsafeMutableRawPointer?
    private let flat: NSDictionary = ["Light": 1.0, "Medium": 1.0, "Firm": 1.0]
    private var timebase = mach_timebase_info_data_t()
    private(set) var framesSent = 0, framesFailed = 0, lateFrames = 0, worstLateMS = 0.0

    init?() {
        guard MT.hapticsAvailable, let device = MT.actuatorDevices().first,
              let handle = MT.actuatorCreate!(device.id) else { return nil }
        guard MT.actuatorOpen!(handle, 0) == 0 else {
            Unmanaged<AnyObject>.fromOpaque(handle).release()
            return nil
        }
        actuator = handle
        mach_timebase_info(&timebase)
    }

    deinit {
        if let a = actuator {
            _ = MT.actuatorClose!(a)
            Unmanaged<AnyObject>.fromOpaque(a).release()
        }
    }

    /// Period on the actuator's 24 kHz grid for a frequency, clamped to 94 Hz...4 kHz.
    static func periodUnits(_ hz: Double) -> Int {
        max(6, min(255, Int((24000 / max(hz, 1)).rounded())))
    }

    /// Sends one frame now (blocks ~4 ms). Returns the IOReturn code.
    @discardableResult
    /// `pulse`: amplitude of the base Gaussian pulse played with the tones (0 = none, 14...48 = a beat).
    func send(_ tones: [SpeakerTone], style: SpeakerStyle, volume: Double = 1, pulse: Double = 0) -> Int32 {
        guard let actuator else { return -1 }
        let strongest = tones.sorted { $0.amp > $1.amp }.prefix(Self.maxTones)
        let total = strongest.reduce(0) { $0 + $1.amp } * volume
        let scale = total > Self.maxTotalAmplitude ? Self.maxTotalAmplitude / total : 1
        let hopUnits = style.hopMS * Self.unitsPerMS
        var list: [NSDictionary] = []
        for tone in strongest {
            let units = Self.periodUnits(tone.hz)
            let durationUnits: Double
            if let ms = style.toneMS {
                durationUnits = min(255, ms * Self.unitsPerMS)
            } else {
                // Whole periods (phase-continuous), never longer than the hop: if the actuator
                // queues frames, anything longer would pile up as growing delay.
                let periods = max(1, Int(hopUnits / Double(units)))
                durationUnits = min(255, hopUnits, Double(periods * units))
            }
            list.append(["Type": tone.square ? "Square" : "Sine",
                         "Amplitude": tone.amp * volume * scale,
                         "DelayMS": 0.0,
                         "DurationMS": durationUnits / Self.unitsPerMS,
                         "FrequencykHz": 24.0 / Double(units)])
        }
        let dict: NSDictionary = [
            "BaseWaveform": ["Amplitude": max(0, min(48, pulse)), "DurationMS": style.baseMS, "Type": "Gaussian"] as NSDictionary,
            "BaseMultipliers": flat,
            "Tones": list as NSArray,
            "ToneMultipliers": flat,
        ]
        guard let actuation = MT.makeActuation(dict) else { framesFailed += 1; return -2 }
        let result = MT.actuationActuate!(actuation, actuator, 1.0, 1.0, 0)
        Unmanaged<AnyObject>.fromOpaque(actuation).release()
        if result == 0 { framesSent += 1 } else { framesFailed += 1 }
        return result
    }

    /// Plays frames back to back on a precise clock (call from a background thread).
    func play(_ frames: [[SpeakerTone]], style: SpeakerStyle, volume: Double = 1, shouldStop: () -> Bool = { false }) {
        let hopTicks = UInt64(style.hopMS * 1_000_000) * UInt64(timebase.denom) / UInt64(timebase.numer)
        var deadline = mach_absolute_time()
        for frame in frames {
            if shouldStop() { break }
            let now = mach_absolute_time()
            if now > deadline + hopTicks / 4 {
                lateFrames += 1
                worstLateMS = max(worstLateMS, Double(now - deadline) * Double(timebase.numer) / Double(timebase.denom) / 1e6)
            }
            send(frame, style: style, volume: volume)
            deadline += hopTicks
            mach_wait_until(deadline)
        }
        // A short silent frame so nothing keeps ringing.
        send([], style: style)
    }

    /// Fires frames as fast as the driver takes them (to hear whether frames queue or replace).
    func burst(_ frames: [[SpeakerTone]], style: SpeakerStyle) -> Double {
        let start = Date()
        for frame in frames { send(frame, style: style) }
        return Date().timeIntervalSince(start) * 1000
    }
}

/// Finds the strongest partials in a block of audio (FFT, peak picking, parabolic refinement).
final class PartialAnalyzer {
    let sampleRate: Double
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var buffer: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var mags: [Float]
    /// Tone amplitude for a full-scale sine partial (before the per-frame safety cap).
    var gain = 0.6
    /// "Clearer melody": prefer partials where voice and melody live (250 Hz–2.5 kHz), keep notes
    /// that were already playing, and drop partials far below the strongest. Off = loudest peaks only.
    var clarity = true
    private var previous: [Int] = []   // period units chosen in the last frame
    /// How much a note that is already playing is preferred (ZT_KEEP to experiment).
    static let keepBonus = Double(ProcessInfo.processInfo.environment["ZT_KEEP"] ?? "") ?? 2.5
    static let clearFloorDB = Double(ProcessInfo.processInfo.environment["ZT_FLOOR_DB"] ?? "") ?? 30

    /// Selection weight: the trackpad has no bass, and the ear finds a tune by its middle range.
    static func melodyWeight(_ hz: Double) -> Double {
        if hz < 250 { return 0.35 + 0.65 * max(0, hz - 125) / 125 }
        if hz <= 2500 { return 1 }
        return max(0.5, 1 - 0.5 * (hz - 2500) / 1500)
    }

    init(sampleRate: Double, size: Int = 2048) {
        self.sampleRate = sampleRate
        self.size = size
        log2n = vDSP_Length(log2(Double(size)))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_DENORM))   // peak 1, coherent gain 0.5
        buffer = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imag = [Float](repeating: 0, count: size / 2)
        mags = [Float](repeating: 0, count: size / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Every spectral peak between `minHz` and `maxHz`: frequency and sine amplitude (0...1 of full scale).
    /// `samples` must hold `size` values.
    func peaks(_ samples: UnsafePointer<Float>, minHz: Double, maxHz: Double) -> [(hz: Double, amp: Double)] {
        vDSP_vmul(samples, 1, window, 1, &buffer, 1, vDSP_Length(size))
        let half = size / 2
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                buffer.withUnsafeBufferPointer { bp in
                    bp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        mags[0] = 0
        let binHz = sampleRate / Double(size)
        let lo = max(2, Int(minHz / binHz)), hi = min(half - 2, Int(maxHz / binHz))
        guard lo < hi else { return [] }
        var found: [(hz: Double, amp: Double)] = []
        for k in lo...hi where mags[k] > mags[k - 1] && mags[k] >= mags[k + 1] && mags[k] > 0 {
            // Parabolic interpolation on dB values.
            let a = 10 * log10(Double(mags[k - 1]) + 1e-20), b = 10 * log10(Double(mags[k]) + 1e-20), c = 10 * log10(Double(mags[k + 1]) + 1e-20)
            let denom = a - 2 * b + c
            let delta = denom == 0 ? 0 : 0.5 * (a - c) / denom
            let peakDB = b - 0.25 * (a - c) * delta
            // Hann (peak 1) + zrip scaling: amplitude = 2 * |X| / N.
            found.append(((Double(k) + delta) * binHz, 2 * pow(10, peakDB / 20) / Double(size)))
        }
        return found
    }

    /// `samples` must hold `size` values. Returns up to `maxCount` partials, strongest first.
    func partials(_ samples: UnsafePointer<Float>, maxCount: Int = TrackpadSpeaker.maxTones,
                  minHz: Double = 120, maxHz: Double = 4000) -> [SpeakerTone] {
        let peaks = self.peaks(samples, minHz: minHz, maxHz: maxHz)
        let strongest = peaks.map(\.amp).max() ?? 0
        guard strongest > 0.001 else { previous = []; return [] }   // below -60 dBFS: silence
        // Score: level, times the melody weight and a bonus for notes that were already playing.
        let floor = clarity ? strongest * pow(10, -Self.clearFloorDB / 20) : strongest * 0.0056   // 30 dB (clear) or 45 dB
        var candidates: [(hz: Double, units: Int, amp: Double, score: Double)] = []
        for p in peaks where p.amp > floor {
            let hz = p.hz
            let units = TrackpadSpeaker.periodUnits(hz)
            var score = p.amp
            if clarity {
                score *= Self.melodyWeight(hz)
                if previous.contains(where: { abs($0 - units) <= max(1, $0 / 50) }) { score *= Self.keepBonus }
            }
            candidates.append((hz, units, p.amp, score))
        }
        var used = Set<Int>()
        var result: [SpeakerTone] = []
        for c in candidates.sorted(by: { $0.score > $1.score }) {
            if used.contains(c.units) { continue }     // two peaks on the same actuator pitch
            used.insert(c.units)
            let level = clarity ? c.amp * Self.melodyWeight(c.hz).squareRoot() : c.amp
            result.append(SpeakerTone(hz: c.hz, amp: level * gain))
            if result.count == maxCount { break }
        }
        previous = result.map { TrackpadSpeaker.periodUnits($0.hz) }
        return result
    }

    /// Frames for a mono signal, one per hop.
    func frames(for signal: [Float], hopMS: Double, maxCount: Int = TrackpadSpeaker.maxTones) -> [[SpeakerTone]] {
        let hop = max(1, Int(sampleRate * hopMS / 1000))
        var out: [[SpeakerTone]] = []
        var padded = [Float](repeating: 0, count: size / 2) + signal + [Float](repeating: 0, count: size)
        var position = 0
        padded.withUnsafeMutableBufferPointer { p in
            while position + size <= p.count - size / 2 {
                out.append(partials(p.baseAddress! + position, maxCount: maxCount))
                position += hop
            }
        }
        return out
    }
}

/// Mono samples of an audio file (optionally a slice).
func loadMono(_ path: String, offset: Double = 0, seconds: Double? = nil) -> (samples: [Float], rate: Double)? {
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    guard let file = try? AVAudioFile(forReading: url) else { return nil }
    let rate = file.processingFormat.sampleRate
    let channels = Int(file.processingFormat.channelCount)
    let start = AVAudioFramePosition(offset * rate)
    guard start < file.length else { return nil }
    file.framePosition = start
    let total = AVAudioFrameCount(min(Double(file.length - start), (seconds ?? 1e9) * rate))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: total),
          (try? file.read(into: buffer, frameCount: total)) != nil, let data = buffer.floatChannelData else { return nil }
    let n = Int(buffer.frameLength)
    var mono = [Float](repeating: 0, count: n)
    for c in 0..<channels {
        let ch = data[c]
        for i in 0..<n { mono[i] += ch[i] / Float(channels) }
    }
    return (mono, rate)
}
