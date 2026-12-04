import Accelerate
import AVFoundation
import Foundation

/// Which kind of stem to turn a vocal recording into.
public enum VoiceStemMode: String, Codable, CaseIterable {
    case beatbox
    case melody

    public var title: String {
        switch self {
        case .beatbox: return "Voice → Drums"
        case .melody: return "Voice → Melody"
        }
    }

    public var subtitle: String {
        switch self {
        case .beatbox: return "Beatbox \"boom – tss – kah\" into a drum groove"
        case .melody: return "Hum or sing a tune into piano, bass, guitar, or synth"
        }
    }
}

/// Built-in macOS General MIDI instruments (from gs_instruments.dls) for Voice → Melody.
public enum MelodicInstrument: Int, Codable, CaseIterable, Identifiable {
    case grandPiano = 0
    case electricPiano = 4
    case organ = 16
    case acousticGuitar = 25
    case fingerBass = 33
    case warmStrings = 48
    case synthLead = 80
    case synthPad = 89

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .grandPiano: return "Grand Piano"
        case .electricPiano: return "Electric Piano"
        case .organ: return "Organ"
        case .acousticGuitar: return "Acoustic Guitar"
        case .fingerBass: return "Electric Bass"
        case .warmStrings: return "Warm Strings"
        case .synthLead: return "Synth Lead"
        case .synthPad: return "Synth Pad"
        }
    }

    /// Suggested octave shift relative to a normal humming register (C3–G4).
    public var defaultOctaveShift: Int {
        switch self {
        case .fingerBass: return -1
        default: return 0
        }
    }
}

/// Beat-snapping grid for detected drum hits and melody notes.
public enum QuantizeGrid: Int, Codable, CaseIterable, Identifiable {
    case off = 0
    case eighth = 2
    case sixteenth = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: return "Free"
        case .eighth: return "1/8 beat"
        case .sixteenth: return "1/16 beat"
        }
    }
}

/// One melodic note extracted from a hummed or sung take.
public struct MelodyNote: Codable, Equatable, Identifiable {
    public let id: Int
    public var start: Double
    public var duration: Double
    public var midiNote: UInt8
    public var velocity: UInt8

    public init(id: Int, start: Double, duration: Double, midiNote: UInt8, velocity: UInt8 = 96) {
        self.id = id
        self.start = max(0, start)
        self.duration = max(0.05, duration)
        self.midiNote = min(max(midiNote, 24), 108)
        self.velocity = min(max(velocity, 1), 127)
    }

    public var noteName: String {
        let names = MusicalKey.rootNames
        let name = names[Int(midiNote) % 12]
        let octave = Int(midiNote) / 12 - 1
        return "\(name)\(octave)"
    }
}

/// Result of analyzing a recorded voice clip.
public struct VoiceAnalysisResult: Equatable {
    public var drumHits: [DrumHit]
    public var melodyNotes: [MelodyNote]
    public var chordNotes: [MelodyNote]
    public var duration: Double
    public var bars: Int

    public init(drumHits: [DrumHit] = [], melodyNotes: [MelodyNote] = [], chordNotes: [MelodyNote] = [], duration: Double = 0, bars: Int = 1) {
        self.drumHits = drumHits
        self.melodyNotes = melodyNotes
        self.chordNotes = chordNotes
        self.duration = duration
        self.bars = max(1, bars)
    }
}

/// Converts a recorded voice clip into either a Drum groove (Beatbox → Drums) or a melodic
/// instrumental stem (Hum → Piano / Bass / Guitar / Synth), and renders it to WAV + MIDI.
public enum VoiceToStem {
    // MARK: - Reading Mono Samples

    /// Loads any audio file readable by AVAudioFile into mono Float samples + sample rate.
    public static func loadMonoSamples(from url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0, format.sampleRate > 0 else {
            throw ServiceError("The voice recording is empty. Try recording a little louder or longer.")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            throw ServiceError("Could not allocate memory to read the voice recording.")
        }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else {
            throw ServiceError("The voice recording could not be decoded.")
        }
        let n = Int(buffer.frameLength)
        let chCount = Int(format.channelCount)
        if chCount == 1 {
            return (Array(UnsafeBufferPointer(start: channels[0], count: n)), format.sampleRate)
        }
        var mono = [Float](repeating: 0, count: n)
        let scale = 1.0 / Float(chCount)
        for ch in 0..<chCount {
            var factor = scale
            vDSP_vsma(channels[ch], 1, &factor, mono, 1, &mono, 1, vDSP_Length(n))
        }
        return (mono, format.sampleRate)
    }

    // MARK: - Beatbox → Drums

    /// Detects vocal drum hits ("boom", "kah", "tss") and classifies them into Kick (pad 0),
    /// Snare (pad 1), Closed Hat (pad 2), or Open Hat (pad 3).
    public static func analyzeBeatbox(
        samples: [Float],
        sampleRate: Double,
        bpm: Int,
        quantize: QuantizeGrid = .sixteenth,
        sensitivity: Float = 0.5
    ) -> VoiceAnalysisResult {
        guard !samples.isEmpty, sampleRate > 0 else { return VoiceAnalysisResult() }
        let totalSeconds = Double(samples.count) / sampleRate
        let hop = max(64, Int(sampleRate * 0.010))       // 10 ms hop
        let win = max(hop * 2, Int(sampleRate * 0.020))  // 20 ms window
        guard samples.count >= win else { return VoiceAnalysisResult(duration: totalSeconds) }

        // 1. Short-time RMS envelope
        let frameCount = (samples.count - win) / hop + 1
        var rms = [Float](repeating: 0, count: frameCount)
        var peakRMS: Float = 0
        samples.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            for i in 0..<frameCount {
                var val: Float = 0
                vDSP_rmsqv(base + i * hop, 1, &val, vDSP_Length(win))
                rms[i] = val
                if val > peakRMS { peakRMS = val }
            }
        }
        guard peakRMS > 0.008 else {
            return VoiceAnalysisResult(duration: totalSeconds, bars: barsFor(seconds: totalSeconds, bpm: bpm))
        }

        // 2. Positive energy flux (onset curve)
        var flux = [Float](repeating: 0, count: frameCount)
        for i in 1..<frameCount {
            flux[i] = max(0, rms[i] - rms[i - 1])
        }
        var maxFlux: Float = 0
        vDSP_maxv(flux, 1, &maxFlux, vDSP_Length(frameCount))
        guard maxFlux > 0 else {
            return VoiceAnalysisResult(duration: totalSeconds, bars: barsFor(seconds: totalSeconds, bpm: bpm))
        }

        // Sensitivity 0...1 maps threshold from 0.24 (strict) down to 0.07 (sensitive)
        let sens = min(max(sensitivity, 0), 1)
        let fluxThreshold = max(maxFlux * (0.24 - sens * 0.17), 0.004)
        let minRMS = max(peakRMS * (0.14 - sens * 0.08), 0.010)
        let minGapFrames = max(1, Int(0.085 / (Double(hop) / sampleRate))) // 85 ms minimum between hits

        var hits: [DrumHit] = []
        var lastHitFrame = -minGapFrames

        for i in 1..<(frameCount - 1) {
            guard i - lastHitFrame >= minGapFrames else { continue }
            guard flux[i] >= fluxThreshold,
                  flux[i] >= flux[i - 1],
                  flux[i] >= flux[i + 1],
                  rms[i] >= minRMS else { continue }

            // Analyze a 45 ms window starting at the onset
            let startSample = i * hop
            let sliceLen = min(Int(sampleRate * 0.045), samples.count - startSample)
            guard sliceLen >= 64 else { continue }
            let pad = classifyDrumSound(samples: samples, start: startSample, length: sliceLen, sampleRate: sampleRate, rmsEnvelope: rms, onsetFrame: i)
            let normAmp = min(max(rms[i] / peakRMS, 0.15), 1.0)
            let velocity = UInt8(min(125, max(58, Int(55 + normAmp * 68))))
            let time = Double(startSample) / sampleRate
            hits.append(DrumHit(time: time, pad: pad, velocity: velocity))
            lastHitFrame = i
        }

        // Shift so the groove starts cleanly near beat 1 if there was leading silence > 0.15s
        if let firstTime = hits.first?.time, firstTime > 0.15 {
            let beat = 60.0 / Double(max(bpm, 40))
            let trim = floor(firstTime / beat) * beat
            if trim > 0 {
                hits = hits.map { DrumHit(time: max(0, $0.time - trim), pad: $0.pad, velocity: $0.velocity) }
            }
        }

        if quantize != .off {
            hits = DrumKit.snap(hits, bpm: bpm, division: quantize.rawValue)
            // Deduplicate identical pad hits that snapped onto the exact same step
            var deduped: [DrumHit] = []
            for hit in hits {
                if let idx = deduped.firstIndex(where: { $0.pad == hit.pad && abs($0.time - hit.time) < 0.01 }) {
                    if hit.velocity > deduped[idx].velocity { deduped[idx] = hit }
                } else {
                    deduped.append(hit)
                }
            }
            hits = deduped.sorted { $0.time < $1.time }
        }

        let endTime = max(hits.last?.time ?? 0, min(totalSeconds, (hits.last?.time ?? 0) + 0.5))
        let bars = barsFor(seconds: max(endTime, 0.5), bpm: bpm)
        let barLength = DeckMath.barDuration(bpm: max(bpm, 40))
        return VoiceAnalysisResult(drumHits: hits, duration: Double(bars) * barLength, bars: bars)
    }

    /// Classifies a short vocal percussion transient into Kick (0), Snare (1), Closed Hat (2), or Open Hat (3).
    private static func classifyDrumSound(
        samples: [Float],
        start: Int,
        length: Int,
        sampleRate: Double,
        rmsEnvelope: [Float],
        onsetFrame: Int
    ) -> Int {
        // 1. Zero-crossing rate (sibilants like "tss" / "ch" have high ZCR > 0.16)
        var crossings = 0
        for idx in (start + 1)..<(start + length) {
            if (samples[idx] >= 0 && samples[idx - 1] < 0) || (samples[idx] < 0 && samples[idx - 1] >= 0) {
                crossings += 1
            }
        }
        let zcr = Double(crossings) / Double(length)

        // 2. Simple 1-pole low-pass (~260 Hz) and high-pass (~2400 Hz) band energy ratios
        let dt = 1.0 / sampleRate
        let lowAlpha = Float(dt / (1.0 / (2.0 * Double.pi * 260.0) + dt))
        let highRC = 1.0 / (2.0 * Double.pi * 2400.0)
        let highAlpha = Float(highRC / (highRC + dt))

        var lp: Float = 0
        var hp: Float = 0
        var prevIn: Float = samples[start]
        var totalEnergy: Float = 0
        var lowEnergy: Float = 0
        var highEnergy: Float = 0

        for idx in start..<(start + length) {
            let x = samples[idx]
            lp = lp + lowAlpha * (x - lp)
            hp = highAlpha * (hp + x - prevIn)
            prevIn = x
            totalEnergy += x * x
            lowEnergy += lp * lp
            highEnergy += hp * hp
        }

        guard totalEnergy > 1e-8 else { return 0 }
        let lowRatio = lowEnergy / totalEnergy
        let highRatio = highEnergy / totalEnergy

        // High-frequency crisp sound -> Hi-Hat (open if tail stays loud > 120ms)
        if zcr > 0.15 || highRatio > 0.38 {
            let tailFrame = min(rmsEnvelope.count - 1, onsetFrame + 12)
            let isLongTail = tailFrame > onsetFrame + 6 && rmsEnvelope[tailFrame] > rmsEnvelope[onsetFrame] * 0.42
            return isLongTail ? 3 : 2 // Open hat vs Closed hat
        }
        // Strong low-end + low ZCR -> Kick
        if lowRatio > 0.36 && zcr < 0.08 {
            return 0 // Kick
        }
        // Punchy mid-band -> Snare
        return 1
    }

    // MARK: - Hum / Sing → Melody

    /// Tracks vocal pitch over time, segments into notes, optionally snaps to key and beat grid,
    /// and optionally generates matching accompaniment chords.
    public static func analyzeMelody(
        samples: [Float],
        sampleRate: Double,
        bpm: Int,
        key: MusicalKey = MusicalKey(),
        snapToKey: Bool = true,
        quantize: QuantizeGrid = .eighth,
        octaveShift: Int = 0,
        addChords: Bool = false
    ) -> VoiceAnalysisResult {
        guard !samples.isEmpty, sampleRate > 0 else { return VoiceAnalysisResult() }
        let totalSeconds = Double(samples.count) / sampleRate
        let win = max(512, Int(sampleRate * 0.042)) // ~42 ms window (captures down to ~72 Hz)
        let hop = max(128, Int(sampleRate * 0.015)) // 15 ms hop
        guard samples.count >= win else { return VoiceAnalysisResult(duration: totalSeconds) }

        let frameCount = (samples.count - win) / hop + 1
        var frameRMS = [Float](repeating: 0, count: frameCount)
        var peakRMS: Float = 0
        samples.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            for i in 0..<frameCount {
                var val: Float = 0
                vDSP_rmsqv(base + i * hop, 1, &val, vDSP_Length(win))
                frameRMS[i] = val
                if val > peakRMS { peakRMS = val }
            }
        }
        guard peakRMS > 0.008 else {
            return VoiceAnalysisResult(duration: totalSeconds, bars: barsFor(seconds: totalSeconds, bpm: bpm))
        }

        let gate = max(peakRMS * 0.14, 0.008)
        var rawMidi = [Int?](repeating: nil, count: frameCount)

        for i in 0..<frameCount {
            guard frameRMS[i] >= gate else { continue }
            if let freq = detectPitchYIN(samples: samples, start: i * hop, length: win, sampleRate: sampleRate) {
                let exact = 69.0 + 12.0 * log2(freq / 440.0)
                let rounded = Int(exact.rounded())
                if rounded >= 36 && rounded <= 92 {
                    rawMidi[i] = rounded
                }
            }
        }

        // 3-frame median smoothing to suppress single-frame pitch glitches
        var smoothed = rawMidi
        if frameCount >= 3 {
            for i in 1..<(frameCount - 1) {
                let triple = [rawMidi[i - 1], rawMidi[i], rawMidi[i + 1]].compactMap { $0 }.sorted()
                if triple.count == 3 {
                    smoothed[i] = triple[1]
                } else if triple.count == 2 && rawMidi[i] == nil {
                    smoothed[i] = triple[0]
                } else if triple.isEmpty {
                    smoothed[i] = nil
                }
            }
        }

        // Segment contiguous frames into MelodyNotes
        let frameSec = Double(hop) / sampleRate
        var notes: [MelodyNote] = []
        var currentPitch: Int? = nil
        var startFrame = 0
        var maxAmp: Float = 0
        var nextID = 0

        func flushNote(endFrame: Int) {
            guard let pitch = currentPitch else { return }
            let dur = Double(endFrame - startFrame) * frameSec
            guard dur >= 0.070 else { return } // Ignore tiny <70ms blips
            var finalPitch = pitch
            if snapToKey {
                finalPitch = snapNoteToKey(finalPitch, key: key)
            }
            finalPitch = min(max(finalPitch + octaveShift * 12, 28), 96)
            let vel = UInt8(min(118, max(62, Int(58 + (maxAmp / peakRMS) * 58))))
            notes.append(MelodyNote(
                id: nextID,
                start: Double(startFrame) * frameSec,
                duration: dur,
                midiNote: UInt8(finalPitch),
                velocity: vel
            ))
            nextID += 1
        }

        for i in 0..<frameCount {
            let p = smoothed[i]
            if p == currentPitch {
                if frameRMS[i] > maxAmp { maxAmp = frameRMS[i] }
            } else {
                flushNote(endFrame: i)
                currentPitch = p
                startFrame = i
                maxAmp = frameRMS[i]
            }
        }
        flushNote(endFrame: frameCount)

        // Trim leading silence > 0.15s to nearest beat
        if let firstStart = notes.first?.start, firstStart > 0.15 {
            let beat = 60.0 / Double(max(bpm, 40))
            let trim = floor(firstStart / beat) * beat
            if trim > 0 {
                notes = notes.map {
                    MelodyNote(id: $0.id, start: max(0, $0.start - trim), duration: $0.duration, midiNote: $0.midiNote, velocity: $0.velocity)
                }
            }
        }

        // Quantize note starts and durations to beat grid
        if quantize != .off && bpm > 0 {
            let step = 60.0 / Double(bpm) / Double(quantize.rawValue)
            notes = notes.enumerated().map { idx, n in
                let qStart = max(0, (n.start / step).rounded() * step)
                let qDur = max(step, (n.duration / step).rounded() * step)
                return MelodyNote(id: idx, start: qStart, duration: qDur, midiNote: n.midiNote, velocity: n.velocity)
            }
            // Prevent same-pitch overlap caused by quantization
            for i in 0..<(max(0, notes.count - 1)) {
                let nextStart = notes[i + 1].start
                if nextStart > notes[i].start && notes[i].start + notes[i].duration > nextStart {
                    notes[i].duration = max(0.06, nextStart - notes[i].start)
                }
            }
        }

        let lastEnd = notes.map { $0.start + $0.duration }.max() ?? 0
        let bars = barsFor(seconds: max(lastEnd, 0.5), bpm: bpm)
        let barLength = DeckMath.barDuration(bpm: max(bpm, 40))
        let chords = addChords ? harmonize(notes: notes, key: key, bpm: bpm, bars: bars) : []

        return VoiceAnalysisResult(
            melodyNotes: notes,
            chordNotes: chords,
            duration: Double(bars) * barLength,
            bars: bars
        )
    }

    /// YIN-style cumulative mean normalized difference pitch detector for monophonic voice (75–900 Hz).
    static func detectPitchYIN(samples: [Float], start: Int, length: Int, sampleRate: Double) -> Double? {
        let minLag = max(16, Int(sampleRate / 900.0))
        let maxLag = min(length / 2, Int(sampleRate / 75.0))
        guard maxLag > minLag + 2 else { return nil }

        let halfLen = length / 2
        var diff = [Float](repeating: 0, count: maxLag + 1)

        for tau in 1...maxLag {
            var sum: Float = 0
            for j in 0..<halfLen {
                let d = samples[start + j] - samples[start + j + tau]
                sum += d * d
            }
            diff[tau] = sum
        }

        // Cumulative mean normalized difference function (CMNDF)
        var cmnd = [Float](repeating: 1, count: maxLag + 1)
        var runningSum: Float = 0
        for tau in 1...maxLag {
            runningSum += diff[tau]
            cmnd[tau] = runningSum > 0 ? diff[tau] * Float(tau) / runningSum : 1
        }

        // Find first local minimum below threshold (0.18 is strict enough to reject unvoiced noise)
        let threshold: Float = 0.18
        var bestTau = -1
        for tau in minLag..<(maxLag - 1) {
            if cmnd[tau] < threshold && cmnd[tau] <= cmnd[tau - 1] && cmnd[tau] <= cmnd[tau + 1] {
                bestTau = tau
                break
            }
        }
        // Fallback: global minimum if still fairly periodic (< 0.28)
        if bestTau < 0 {
            var minVal: Float = 0.28
            for tau in minLag..<(maxLag - 1) {
                if cmnd[tau] < minVal {
                    minVal = cmnd[tau]
                    bestTau = tau
                }
            }
        }
        guard bestTau > minLag && bestTau < maxLag else { return nil }

        // Parabolic interpolation around bestTau for sub-sample frequency precision
        let s0 = cmnd[bestTau - 1]
        let s1 = cmnd[bestTau]
        let s2 = cmnd[bestTau + 1]
        let denom = 2.0 * (s0 - 2.0 * s1 + s2)
        let refinedTau: Double
        if abs(denom) > 1e-6 {
            refinedTau = Double(bestTau) + Double(s0 - s2) / Double(denom)
        } else {
            refinedTau = Double(bestTau)
        }
        guard refinedTau > 0 else { return nil }
        return sampleRate / refinedTau
    }

    /// Snaps a MIDI note to the nearest scale degree in `key`.
    public static func snapNoteToKey(_ midi: Int, key: MusicalKey) -> Int {
        let clamped = min(max(midi, 0), 127)
        if key.contains(UInt8(clamped)) { return clamped }
        for offset in 1...6 {
            if clamped + offset <= 127 && key.contains(UInt8(clamped + offset)) { return clamped + offset }
            if clamped - offset >= 0 && key.contains(UInt8(clamped - offset)) { return clamped - offset }
        }
        return clamped
    }

    /// Generates gentle diatonic backing chords (one chord per bar) that complement the melody.
    public static func harmonize(notes: [MelodyNote], key: MusicalKey, bpm: Int, bars: Int) -> [MelodyNote] {
        guard !notes.isEmpty, bars > 0 else { return [] }
        let barDur = DeckMath.barDuration(bpm: max(bpm, 40))
        let intervals = key.scale.intervals
        guard intervals.count >= 5 else { return [] }

        // Build candidate triads on scale degrees 0, 3, 4, 5 (I, IV, V, vi)
        let candidateDegrees = [0, 3, 4, 5].filter { $0 < intervals.count }
        var chords: [MelodyNote] = []
        var nextID = 10_000

        for bar in 0..<bars {
            let start = Double(bar) * barDur
            let end = start + barDur
            let barNotes = notes.filter { $0.start >= start - 0.05 && $0.start < end - 0.05 }
            guard !barNotes.isEmpty else { continue }

            // Pick the diatonic triad with the most pitch-class overlap with the bar's melody
            var bestTriad = triadPitchClasses(degree: 0, key: key)
            var bestScore = -1.0
            for deg in candidateDegrees {
                let triad = triadPitchClasses(degree: deg, key: key)
                var score = 0.0
                for n in barNotes {
                    let pc = Int(n.midiNote) % 12
                    if triad.contains(pc) {
                        score += n.duration
                    }
                }
                if score > bestScore {
                    bestScore = score
                    bestTriad = triad
                }
            }

            // Voicing in warm middle-low register (C3–B3 = MIDI 48...59)
            for pc in bestTriad {
                var midi = 48 + pc
                if midi > 62 { midi -= 12 }
                chords.append(MelodyNote(
                    id: nextID,
                    start: start,
                    duration: max(0.25, barDur - 0.04),
                    midiNote: UInt8(min(max(midi, 36), 72)),
                    velocity: 62
                ))
                nextID += 1
            }
        }
        return chords
    }

    private static func triadPitchClasses(degree: Int, key: MusicalKey) -> [Int] {
        let scale = key.scale.intervals
        let count = scale.count
        let rootPC = (key.root + scale[degree % count]) % 12
        let thirdPC = (key.root + scale[(degree + 2) % count]) % 12
        let fifthPC = (key.root + scale[(degree + 4) % count]) % 12
        return [rootPC, thirdPC, fifthPC]
    }

    public static func barsFor(seconds: Double, bpm: Int) -> Int {
        let barDur = DeckMath.barDuration(bpm: max(bpm, 40))
        guard barDur > 0 else { return 1 }
        return max(1, Int(ceil(seconds / barDur - 0.12)))
    }

    // MARK: - Loop Duplication

    /// Repeats a drum groove `times` times on exact bar boundaries.
    public static func loopDrums(_ hits: [DrumHit], barCount: Int, bpm: Int, times: Int) -> [DrumHit] {
        let repeatCount = max(1, times)
        guard repeatCount > 1 else { return hits }
        let span = Double(max(1, barCount)) * DeckMath.barDuration(bpm: max(bpm, 40))
        var all: [DrumHit] = []
        for r in 0..<repeatCount {
            let offset = Double(r) * span
            for h in hits {
                all.append(DrumHit(time: h.time + offset, pad: h.pad, velocity: h.velocity))
            }
        }
        return all.sorted { $0.time < $1.time }
    }

    /// Repeats a melody (and optional chords) `times` times on exact bar boundaries.
    public static func loopMelody(_ notes: [MelodyNote], barCount: Int, bpm: Int, times: Int) -> [MelodyNote] {
        let repeatCount = max(1, times)
        guard repeatCount > 1 else { return notes }
        let span = Double(max(1, barCount)) * DeckMath.barDuration(bpm: max(bpm, 40))
        var all: [MelodyNote] = []
        var nextID = 0
        for r in 0..<repeatCount {
            let offset = Double(r) * span
            for n in notes {
                all.append(MelodyNote(id: nextID, start: n.start + offset, duration: n.duration, midiNote: n.midiNote, velocity: n.velocity))
                nextID += 1
            }
        }
        return all.sorted { $0.start < $1.start }
    }

    // MARK: - Offline Melodic Rendering (macOS Built-in SoundBank)

    /// Renders melodic notes (and optional accompaniment chords) into a 24-bit stereo WAV file
    /// using macOS's built-in General MIDI SoundBank (`gs_instruments.dls`), faster than real time.
    public static func renderMelody(
        notes: [MelodyNote],
        chords: [MelodyNote] = [],
        instrument: MelodicInstrument,
        to url: URL
    ) throws {
        guard DrumKit.isAvailable else {
            throw ServiceError("This Mac's built-in instrument sounds could not be found.")
        }
        let allNotes = notes + chords
        guard !allNotes.isEmpty else {
            throw ServiceError("No notes were detected. Try humming a little louder or closer to the mic.")
        }

        // Build sorted Note-On / Note-Off event schedule
        struct MidiEvent {
            let time: Double
            let isOn: Bool
            let note: UInt8
            let velocity: UInt8
        }
        var events: [MidiEvent] = []
        events.reserveCapacity(allNotes.count * 2)
        for n in allNotes {
            events.append(MidiEvent(time: n.start, isOn: true, note: n.midiNote, velocity: n.velocity))
            events.append(MidiEvent(time: n.start + n.duration, isOn: false, note: n.midiNote, velocity: 0))
        }
        events.sort { a, b in
            if abs(a.time - b.time) < 1e-6 { return !a.isOn && b.isOn } // Note-off before Note-on at same instant
            return a.time < b.time
        }
        let endTime = events.last?.time ?? 1.0

        let rate = Mixdown.sampleRate
        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        engine.attach(sampler)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 256)
        engine.connect(sampler, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { engine.stop() }

        try sampler.loadSoundBankInstrument(
            at: DrumKit.soundBank,
            program: UInt8(instrument.rawValue),
            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
            bankLSB: UInt8(kAUSampler_DefaultBankLSB)
        )

        let temporary = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".wav")
        do {
            let file = try AVAudioFile(forWriting: temporary, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 256) else {
                throw ServiceError("Could not allocate audio buffer for rendering.")
            }
            let totalFrames = AVAudioFramePosition((endTime + 1.5) * rate)
            var nextEvent = 0
            while engine.manualRenderingSampleTime < totalFrames {
                let blockEnd = Double(engine.manualRenderingSampleTime + 256) / rate
                while nextEvent < events.count && events[nextEvent].time < blockEnd {
                    let ev = events[nextEvent]
                    if ev.isOn {
                        sampler.startNote(ev.note, withVelocity: ev.velocity, onChannel: 0)
                    } else {
                        sampler.stopNote(ev.note, onChannel: 0)
                    }
                    nextEvent += 1
                }
                let wanted = AVAudioFrameCount(min(256, totalFrames - engine.manualRenderingSampleTime))
                if try engine.renderOffline(wanted, to: buffer) == .success {
                    try file.write(from: buffer)
                } else {
                    throw ServiceError("The instrument could not be rendered into an audio file.")
                }
            }
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    // MARK: - Standard MIDI File (.mid) Export

    /// Writes a Standard MIDI File (Type 0) so the user can drag their beat or melody straight
    /// into Ableton Live or play it through their Yamaha P-125.
    public static func writeMIDI(
        drumHits: [DrumHit] = [],
        melodyNotes: [MelodyNote] = [],
        instrument: MelodicInstrument = .grandPiano,
        bpm: Int = 100,
        to url: URL
    ) throws {
        let ppq: UInt16 = 480
        let safeBPM = max(bpm, 40)
        let microsPerBeat = UInt32(60_000_000 / safeBPM)
        let ticksPerSecond = Double(ppq) * Double(safeBPM) / 60.0

        struct RawEvent {
            let tick: UInt32
            let bytes: [UInt8]
        }
        var rawEvents: [RawEvent] = []

        // Tempo meta event at tick 0
        rawEvents.append(RawEvent(tick: 0, bytes: [
            0xFF, 0x51, 0x03,
            UInt8((microsPerBeat >> 16) & 0xFF),
            UInt8((microsPerBeat >> 8) & 0xFF),
            UInt8(microsPerBeat & 0xFF),
        ]))

        if !melodyNotes.isEmpty {
            // Program change on channel 0
            rawEvents.append(RawEvent(tick: 0, bytes: [0xC0, UInt8(instrument.rawValue)]))
            for n in melodyNotes {
                let onTick = UInt32(max(0, (n.start * ticksPerSecond).rounded()))
                let offTick = UInt32(max(Double(onTick + 1), ((n.start + n.duration) * ticksPerSecond).rounded()))
                rawEvents.append(RawEvent(tick: onTick, bytes: [0x90, n.midiNote, n.velocity]))
                rawEvents.append(RawEvent(tick: offTick, bytes: [0x80, n.midiNote, 0]))
            }
        }

        if !drumHits.isEmpty {
            // General MIDI percussion uses channel 10 (0-based 9 -> 0x99 / 0x89)
            for h in drumHits where h.pad >= 0 && h.pad < DrumKit.pads.count {
                let note = DrumKit.pads[h.pad].note
                let onTick = UInt32(max(0, (h.time * ticksPerSecond).rounded()))
                let offTick = onTick + UInt32(ppq / 4)
                rawEvents.append(RawEvent(tick: onTick, bytes: [0x99, note, min(max(h.velocity, 1), 127)]))
                rawEvents.append(RawEvent(tick: offTick, bytes: [0x89, note, 0]))
            }
        }

        rawEvents.sort { $0.tick < $1.tick }

        var track = Data()
        var lastTick: UInt32 = 0
        for ev in rawEvents {
            let delta = ev.tick >= lastTick ? ev.tick - lastTick : 0
            lastTick = ev.tick
            track.append(contentsOf: variableLengthQuantity(delta))
            track.append(contentsOf: ev.bytes)
        }
        // End of track meta event
        track.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00])

        var fileData = Data()
        // Header chunk: "MThd", length 6, format 0, 1 track, ppq
        fileData.append(contentsOf: [0x4D, 0x54, 0x68, 0x64])
        fileData.append(contentsOf: bigEndian32(6))
        fileData.append(contentsOf: bigEndian16(0))
        fileData.append(contentsOf: bigEndian16(1))
        fileData.append(contentsOf: bigEndian16(ppq))
        // Track chunk: "MTrk", length, track bytes
        fileData.append(contentsOf: [0x4D, 0x54, 0x72, 0x6B])
        fileData.append(contentsOf: bigEndian32(UInt32(track.count)))
        fileData.append(track)

        try fileData.write(to: url, options: .atomic)
    }

    private static func variableLengthQuantity(_ value: UInt32) -> [UInt8] {
        var v = value
        var bytes: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 {
            bytes.insert(UInt8((v & 0x7F) | 0x80), at: 0)
            v >>= 7
        }
        return bytes
    }

    private static func bigEndian16(_ value: UInt16) -> [UInt8] {
        return [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private static func bigEndian32(_ value: UInt32) -> [UInt8] {
        return [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
    }
}
