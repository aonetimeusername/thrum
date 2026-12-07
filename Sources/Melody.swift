import Foundation

/// Follows the lead line of a song (voice or lead instrument), one note at a time.
///
/// For every frame it scores candidate fundamentals from 110 Hz to 1.5 kHz (a third of a semitone
/// apart) by how many spectral peaks sit on their harmonics (harmonic summation), prefers the note
/// that was already playing, snaps to the nearest semitone, and holds a note until a new one wins
/// two frames in a row. The trackpad then plays that note like an old phone ringtone.
final class MelodyTracker {
    struct Note: Equatable {
        let midi: Int          // nearest semitone, used to decide when the note changes
        let level: Double      // 0...1, loudness of the lead's own fundamental right now
        var exactHz: Double?   // the measured pitch (vibrato, slides); nil = the semitone itself
        var hz: Double { exactHz ?? 440 * pow(2, Double(midi - 69) / 12) }
    }

    let analyzer: PartialAnalyzer
    static let lowMIDI = 45.0    // A2, 110 Hz
    static let highMIDI = 90.0   // F#6, 1480 Hz
    private let steps = 3        // candidates per semitone
    // Tuning (THRUM_MEL_* environment variables for experiments).
    static let env = ProcessInfo.processInfo.environment
    static let ownPeakShare = Double(env["THRUM_MEL_OWN"] ?? "") ?? 0.35
    static let missingFundamentalPenalty = Double(env["THRUM_MEL_PENALTY"] ?? "") ?? 0.35
    static let octaveUpShare = Double(env["THRUM_MEL_OCTAVE"] ?? "") ?? 0.75
    static let voicing = Double(env["THRUM_MEL_VOICING"] ?? "") ?? 0.22

    private var current: Note?
    private var challenger: Int?
    private var challengerFrames = 0
    private var runningMax = 1e-6
    private var loudest = 1e-6        // running maximum of the fundamental's amplitude
    private var lastMIDI: Double?

    init(sampleRate: Double) {
        analyzer = PartialAnalyzer(sampleRate: sampleRate)
    }

    var size: Int { analyzer.size }

    /// `samples` must hold `size` values. Returns the note to play now, or nil for silence.
    func track(_ samples: UnsafePointer<Float>) -> Note? {
        let peaks = analyzer.peaks(samples, minHz: 100, maxHz: 6000)
        let strongestAmp = peaks.map(\.amp).max() ?? 0
        guard strongestAmp > 0.002 else { return hold(nil) }   // below about -54 dBFS
        let strong = peaks.filter { $0.amp > strongestAmp * 0.03 }.sorted { $0.amp > $1.amp }.prefix(30)

        // Score every candidate; remember how much came from its own fundamental (h = 1).
        let count = Int((Self.highMIDI - Self.lowMIDI) * Double(steps))
        var scores = [Double](repeating: 0, count: count + 1)
        var ownPeak = [Double](repeating: 0, count: count + 1)
        for c in 0...count {
            let midi = Self.lowMIDI + Double(c) / Double(steps)
            let f0 = 440 * pow(2, (midi - 69) / 12)
            var score = 0.0
            for p in strong {
                let ratio = p.hz / f0
                let h = ratio.rounded()
                guard h >= 1, h <= 10 else { continue }
                let deviation = abs(log2(ratio / h))          // in octaves
                guard deviation < 0.035 else { continue }     // within ~0.4 semitone
                let part = pow(p.amp, 0.6) * pow(0.82, h - 1) * (1 - deviation / 0.035)
                score += part
                if h == 1 { ownPeak[c] = max(ownPeak[c], part) }
            }
            scores[c] = score
        }
        // A note without a peak of its own is usually a subharmonic of the real one: an octave or a fifth too low.
        let strongestOwn = ownPeak.max() ?? 0
        for c in 0...count where ownPeak[c] < strongestOwn * Self.ownPeakShare {
            scores[c] *= Self.missingFundamentalPenalty
        }
        for c in 0...count {
            let midi = Self.lowMIDI + Double(c) / Double(steps)
            if let last = lastMIDI, abs(midi - last) < 0.75 { scores[c] *= 1.3 }
        }
        var best = scores.indices.max { scores[$0] < scores[$1] } ?? 0
        // Octave check upwards: a close second an octave higher, with its own peak, is the real note.
        let octave = 12 * steps
        while best + octave <= count, scores[best + octave] >= scores[best] * Self.octaveUpShare, ownPeak[best + octave] > 0 {
            best += octave
        }
        let bestScore = scores[best]
        let bestMIDI = Self.lowMIDI + Double(best) / Double(steps)
        runningMax = max(bestScore, runningMax * 0.996)
        guard bestScore > runningMax * Self.voicing else { return hold(nil) }
        lastMIDI = bestMIDI
        // The real pitch and loudness come from the lead's own fundamental peak, if there is one.
        let f0 = 440 * pow(2, (bestMIDI - 69) / 12)
        let own = strong.filter { abs(12 * log2($0.hz / f0)) < 0.6 }.max { $0.amp < $1.amp }
        loudest = max(own?.amp ?? 0, loudest * 0.998)
        let level = own.map { min(1, ($0.amp / loudest).squareRoot()) } ?? min(1, bestScore / runningMax) * 0.6
        return hold(Note(midi: Int(bestMIDI.rounded()), level: level, exactHz: own?.hz))
    }

    /// A new note has to win two frames in a row; a gap of one frame doesn't end a note.
    private func hold(_ candidate: Note?) -> Note? {
        guard let candidate else {
            if challenger == -1 { challengerFrames += 1 } else { challenger = -1; challengerFrames = 1 }
            if challengerFrames >= 2 { current = nil; lastMIDI = nil }
            return current
        }
        if let note = current, note.midi == candidate.midi {
            challenger = nil
            current = candidate
            return current
        }
        if challenger == candidate.midi { challengerFrames += 1 } else { challenger = candidate.midi; challengerFrames = 1 }
        if current == nil || challengerFrames >= 2 {
            current = candidate
            challenger = nil
        }
        return current
    }

    /// Notes for a mono signal, one per hop (nil = silence). For tests and file playback.
    func notes(for signal: [Float], hopMS: Double) -> [Note?] {
        let hop = max(1, Int(analyzer.sampleRate * hopMS / 1000))
        var out: [Note?] = []
        let padded = [Float](repeating: 0, count: size / 2) + signal + [Float](repeating: 0, count: size)
        var position = 0
        padded.withUnsafeBufferPointer { p in
            while position + size <= p.count - size / 2 {
                out.append(track(p.baseAddress! + position))
                position += hop
            }
        }
        return out
    }
}
