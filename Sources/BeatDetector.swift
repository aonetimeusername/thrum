import Foundation

/// Finds drum hits in a mono stream. Pure DSP, no I/O, so it runs the same live and offline (--analyze).
///
/// Two bands: low (kick, bass notes) below ~150 Hz and high (snare, claps, hats) above ~2 kHz.
/// For each 5.3 ms hop it takes the log energy, the onset strength is the rise over the recent
/// average, and a hit is a local peak above an adaptive threshold (median + k * spread).
final class BeatDetector {
    enum Kind: String { case kick, snare }

    struct Hit {
        let time: Double      // seconds since stream start
        let kind: Kind
        let strength: Double  // 0...1
    }

    /// 0...1, higher = more hits.
    var sensitivity = 0.5
    /// Minimum gap between hits of the same kind, seconds.
    var minGap = 0.11

    let sampleRate: Double
    let hop: Int
    private(set) var level = 0.0          // recent RMS, dBFS-ish (-90...0), for the UI meter
    private(set) var hits = 0

    private var lowA = Biquad.lowPass(cutoff: 150, q: 0.707, rate: 48000)
    private var lowB = Biquad.lowPass(cutoff: 150, q: 0.707, rate: 48000)
    private var highA = Biquad.highPass(cutoff: 2000, q: 0.707, rate: 48000)
    private var bands: [Band]
    private var hopFill = 0
    private var lowSum = 0.0, highSum = 0.0, fullSum = 0.0
    private var hopIndex = 0

    /// Tuning overrides for experiments: ZT_RISE_MS, ZT_LOW_HZ, ZT_HIGH_HZ.
    static let env = ProcessInfo.processInfo.environment
    static let riseMS = Double(env["ZT_RISE_MS"] ?? "") ?? 25
    static let lowHz = Double(env["ZT_LOW_HZ"] ?? "") ?? 150
    static let highHz = Double(env["ZT_HIGH_HZ"] ?? "") ?? 2000

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        hop = max(64, Int(sampleRate * 0.00533))
        lowA = .lowPass(cutoff: Self.lowHz, q: 0.707, rate: sampleRate)
        lowB = .lowPass(cutoff: Self.lowHz, q: 0.707, rate: sampleRate)
        highA = .highPass(cutoff: Self.highHz, q: 0.707, rate: sampleRate)
        let hopsPerSecond = sampleRate / Double(hop)
        bands = [Band(kind: .kick, hopsPerSecond: hopsPerSecond), Band(kind: .snare, hopsPerSecond: hopsPerSecond)]
    }

    /// Feed mono samples. Calls `onHit` for every hit (time = position of the peak).
    func process(_ samples: UnsafePointer<Float>, count: Int, onHit: (Hit) -> Void) {
        for i in 0..<count {
            let x = Double(samples[i])
            let low = lowB.run(lowA.run(x))
            let high = highA.run(x)
            lowSum += low * low
            highSum += high * high
            fullSum += x * x
            hopFill += 1
            if hopFill == hop {
                finishHop(onHit: onHit)
            }
        }
    }

    private func finishHop(onHit: (Hit) -> Void) {
        let n = Double(hop)
        let lowE = 10 * log10(lowSum / n + 1e-10)
        let highE = 10 * log10(highSum / n + 1e-10)
        let fullE = 10 * log10(fullSum / n + 1e-10)
        level = level * 0.9 + fullE * 0.1
        lowSum = 0; highSum = 0; fullSum = 0; hopFill = 0
        let time = Double(hopIndex * hop) / sampleRate
        hopIndex += 1
        // Silence gate: nothing below -55 dBFS counts.
        let gate = fullE > -55
        let k = 2.6 - 1.8 * min(max(sensitivity, 0), 1)   // threshold multiplier
        for b in 0..<bands.count {
            let energy = bands[b].kind == .kick ? lowE : highE
            if let hit = bands[b].push(energy: energy, time: time, k: k, gate: gate, minGap: minGap) {
                hits += 1
                onHit(hit)
            }
        }
    }

    /// Onset tracking for one band.
    private struct Band {
        let kind: Kind
        let hopsPerSecond: Double
        var history: [Double] = []        // recent energies (for the rise)
        var onsets: [Double] = []         // recent onset strengths (for the threshold)
        var prev2 = 0.0, prev1 = 0.0      // last two onset values, to find a local peak
        var prevTime = 0.0
        var lastHit = -10.0
        var peakRecent = 1.0

        init(kind: Kind, hopsPerSecond: Double) {
            self.kind = kind
            self.hopsPerSecond = hopsPerSecond
        }

        mutating func push(energy: Double, time: Double, k: Double, gate: Bool, minGap: Double) -> Hit? {
            // Rise over the mean of the previous ~25 ms.
            let window = max(1, Int(BeatDetector.riseMS / 1000 * hopsPerSecond))
            let base = history.isEmpty ? energy : history.suffix(window).reduce(0, +) / Double(min(window, history.count))
            history.append(energy)
            if history.count > 64 { history.removeFirst(history.count - 64) }
            let onset = max(0, energy - base)

            onsets.append(onset)
            let span = Int(1.5 * hopsPerSecond)
            if onsets.count > span { onsets.removeFirst(onsets.count - span) }

            defer { prev2 = prev1; prev1 = onset; prevTime = time }
            // The previous hop is a peak if it beats both neighbours and the threshold.
            guard gate, onsets.count > 20, prev1 > prev2, prev1 >= onset else { return nil }
            let sorted = onsets.sorted()
            let median = sorted[sorted.count / 2]
            let upper = sorted[Int(Double(sorted.count) * 0.9)]
            let spread = max(upper - median, 0.5)
            let threshold = median + k * spread
            // Absolute floor: a rise of a few dB is never a drum hit.
            guard prev1 > max(threshold, 3.0), prevTime - lastHit >= minGap else { return nil }
            lastHit = prevTime
            peakRecent = max(prev1, peakRecent * 0.98)
            let strength = min(1, max(0.15, (prev1 - threshold) / max(peakRecent - threshold, 1) * 0.85 + 0.15))
            return Hit(time: prevTime, kind: kind, strength: strength)
        }
    }
}

/// Second-order IIR filter (RBJ cookbook).
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z1 = 0.0, z2 = 0.0

    mutating func run(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    static func lowPass(cutoff: Double, q: Double, rate: Double) -> Biquad {
        let w = 2 * Double.pi * cutoff / rate, alpha = sin(w) / (2 * q), c = cos(w)
        let a0 = 1 + alpha
        return Biquad(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
    }

    static func highPass(cutoff: Double, q: Double, rate: Double) -> Biquad {
        let w = 2 * Double.pi * cutoff / rate, alpha = sin(w) / (2 * q), c = cos(w)
        let a0 = 1 + alpha
        return Biquad(b0: (1 + c) / 2 / a0, b1: -(1 + c) / a0, b2: (1 + c) / 2 / a0, a1: -2 * c / a0, a2: (1 - alpha) / a0)
    }
}
