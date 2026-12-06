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
        case .beatbox: return "Beatbox a groove — adapts to your voice & mic tone"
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
    /// The drum pads exposed in the beatbox classifier and clickable hit editor.
    public static let beatboxPads: [(pad: Int, label: String)] = [
        (0, "Kick"),
        (1, "Snare"),
        (2, "Closed Hat"),
        (3, "Open Hat"),
        (8, "Clap"),
        (5, "Tom"),
    ]

    /// Next drum pad in the cycle when the user clicks a hit in the preview.
    public static func nextBeatboxPad(after pad: Int) -> Int {
        let order = beatboxPads.map { $0.pad }
        if let idx = order.firstIndex(of: pad) {
            return order[(idx + 1) % order.count]
        }
        return order[0]
    }

    // MARK: - Reading & Pre-conditioning Mono Samples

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
        // Pick the stronger channel or average cleanly so a mono mic plugged into one side
        // of a stereo USB mixer (like Yamaha MG10XU) doesn't lose 6 dB of level.
        var mono = [Float](repeating: 0, count: n)
        var chPeaks = [Float](repeating: 0, count: chCount)
        for ch in 0..<chCount {
            vDSP_maxmgv(channels[ch], 1, &chPeaks[ch], vDSP_Length(n))
        }
        let maxPeak = chPeaks.max() ?? 0
        if chCount == 2 && maxPeak > 0 && min(chPeaks[0], chPeaks[1]) < maxPeak * 0.15 {
            let active = chPeaks[0] >= chPeaks[1] ? 0 : 1
            return (Array(UnsafeBufferPointer(start: channels[active], count: n)), format.sampleRate)
        }
        let scale = 1.0 / Float(chCount)
        for ch in 0..<chCount {
            var factor = scale
            vDSP_vsma(channels[ch], 1, &factor, mono, 1, &mono, 1, vDSP_Length(n))
        }
        return (mono, format.sampleRate)
    }

    /// Removes DC offset, applies user mic boost (`gain`), and gently normalizes quiet recordings
    /// without letting a single loud pop crush softer hits.
    static func prepareSamples(_ raw: [Float], gain: Float = 1.0) -> [Float] {
        guard !raw.isEmpty else { return raw }
        let n = vDSP_Length(raw.count)
        var mean: Float = 0
        vDSP_meanv(raw, 1, &mean, n)
        var centered = [Float](repeating: 0, count: raw.count)
        var negMean = -mean
        vDSP_vsadd(raw, 1, &negMean, &centered, 1, n)

        var peak: Float = 0
        vDSP_maxmgv(centered, 1, &peak, n)
        guard peak > 1e-5 else { return centered }

        // Auto-lift quiet recordings toward 0.75 peak, multiplied by user mic boost, with soft limiting
        let autoLift: Float = peak < 0.45 ? min(6.0, 0.75 / peak) : 1.0
        let totalGain = autoLift * min(max(gain, 0.5), 4.0)
        if abs(totalGain - 1.0) < 0.01 { return centered }

        var out = [Float](repeating: 0, count: raw.count)
        for i in 0..<raw.count {
            let x = centered[i] * totalGain
            // Soft tanh-like saturation above 0.9 so boosted quiet hits stay clean without hard clipping
            if abs(x) > 0.9 {
                out[i] = x > 0 ? 0.9 + 0.1 * tanh((x - 0.9) * 2.0) : -0.9 + 0.1 * tanh((x + 0.9) * 2.0)
            } else {
                out[i] = x
            }
        }
        return out
    }

    // MARK: - Beatbox → Drums (Extra-Sensitive Multi-band Onset + Breath Rejection + Voice Calibration)

    /// Optional 3-second personal voice calibration centroids for Kick ("Boom"), Snare ("Kah"), and Hi-Hat ("Tss").
    public struct BeatboxVoiceProfile: Codable, Equatable {
        public struct Centroid: Codable, Equatable {
            public var lowRatio: Double
            public var highRatio: Double
            public var zcr: Double
            public var brightness: Double

            public init(lowRatio: Double, highRatio: Double, zcr: Double, brightness: Double) {
                self.lowRatio = lowRatio
                self.highRatio = highRatio
                self.zcr = zcr
                self.brightness = brightness
            }
        }

        public var kick: Centroid?
        public var snare: Centroid?
        public var hat: Centroid?

        public init(kick: Centroid? = nil, snare: Centroid? = nil, hat: Centroid? = nil) {
            self.kick = kick
            self.snare = snare
            self.hat = hat
        }

        public var isComplete: Bool {
            return kick != nil && snare != nil && hat != nil
        }

        private static let defaultsKey = "beatbox.voiceProfile.v1"

        public static func loadSaved() -> BeatboxVoiceProfile {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey),
                  let profile = try? JSONDecoder().decode(BeatboxVoiceProfile.self, from: data) else {
                return BeatboxVoiceProfile()
            }
            return profile
        }

        public func save() {
            if let data = try? JSONEncoder().encode(self) {
                UserDefaults.standard.set(data, forKey: BeatboxVoiceProfile.defaultsKey)
            }
        }

        public static func clearSaved() {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }
    }

    private struct HitFeatures {
        let startSample: Int
        let time: Double
        let rms: Float
        let lowRatio: Double
        let midRatio: Double
        let highRatio: Double
        let zcr: Double
        let brightness: Double
        let tailRatio: Double
        let isTonal: Bool
    }

    /// Extracts a personal calibration centroid from a short single-sound recording ("Boom", "Kah", or "Tss").
    public static func calibrateVoiceSample(samples rawSamples: [Float], sampleRate: Double) -> BeatboxVoiceProfile.Centroid? {
        let samples = prepareSamples(rawSamples, gain: 1.4)
        let win = max(128, Int(sampleRate * 0.048))
        guard samples.count >= win, sampleRate > 8000 else { return nil }

        // Find the loudest 48 ms attack slice in the calibration clip
        let hop = max(64, Int(sampleRate * 0.008))
        var bestIdx = 0
        var bestRMS: Float = 0
        var i = 0
        while i + win <= samples.count {
            var r: Float = 0
            samples.withUnsafeBufferPointer { p in
                vDSP_rmsqv(p.baseAddress! + i, 1, &r, vDSP_Length(win))
            }
            if r > bestRMS {
                bestRMS = r
                bestIdx = i
            }
            i += hop
        }
        guard bestRMS > 0.006 else { return nil }

        let dt = 1.0 / sampleRate
        let lowAlpha = Float(dt / (1.0 / (2.0 * Double.pi * 240.0) + dt))
        let highRC = 1.0 / (2.0 * Double.pi * 2600.0)
        let highAlpha = Float(highRC / (highRC + dt))
        var lowBand = [Float](repeating: 0, count: samples.count)
        var highBand = [Float](repeating: 0, count: samples.count)
        var lp: Float = 0
        var hp: Float = 0
        var prev: Float = samples[0]
        for idx in 0..<samples.count {
            let x = samples[idx]
            lp = lp + lowAlpha * (x - lp)
            hp = highAlpha * (hp + x - prev)
            prev = x
            lowBand[idx] = lp
            highBand[idx] = hp
        }

        let feat = extractHitFeatures(
            samples: samples,
            lowBand: lowBand,
            highBand: highBand,
            start: bestIdx,
            length: win,
            sampleRate: sampleRate,
            fullRMS: [bestRMS],
            onsetFrame: 0,
            hop: hop,
            hitRMS: bestRMS
        )
        return BeatboxVoiceProfile.Centroid(
            lowRatio: feat.lowRatio,
            highRatio: feat.highRatio,
            zcr: feat.zcr,
            brightness: feat.brightness
        )
    }

    /// Detects vocal drum hits using extra-sensitive multi-band log-compressed onset flux,
    /// breath-swell rejection, exact Beat-1 alignment, and optional 3-voice / personal-voice calibration.
    public static func analyzeBeatbox(
        samples rawSamples: [Float],
        sampleRate: Double,
        bpm: Int,
        quantize: QuantizeGrid = .sixteenth,
        sensitivity: Float = 0.72,
        micBoost: Float = 1.0,
        alignFirstHitToBeatOne: Bool = true,
        threeVoiceMode: Bool = false,
        voiceProfile: BeatboxVoiceProfile? = nil
    ) -> VoiceAnalysisResult {
        guard !rawSamples.isEmpty, sampleRate > 0 else { return VoiceAnalysisResult() }
        let samples = prepareSamples(rawSamples, gain: micBoost)
        let totalSeconds = Double(samples.count) / sampleRate
        let hop = max(64, Int(sampleRate * 0.006))       // 6 ms hop for crisp transient timing
        let win = max(hop * 2, Int(sampleRate * 0.016))  // 16 ms window
        guard samples.count >= win else { return VoiceAnalysisResult(duration: totalSeconds) }

        // Pre-filter into Low (< 280 Hz) and High (> 2200 Hz) bands so crisp hi-hats have their own onset track
        let dt = 1.0 / sampleRate
        let lowAlpha = Float(dt / (1.0 / (2.0 * Double.pi * 280.0) + dt))
        let highRC = 1.0 / (2.0 * Double.pi * 2200.0)
        let highAlpha = Float(highRC / (highRC + dt))

        var lowBand = [Float](repeating: 0, count: samples.count)
        var highBand = [Float](repeating: 0, count: samples.count)
        var lp: Float = 0
        var hp: Float = 0
        var prevIn: Float = samples[0]
        for i in 0..<samples.count {
            let x = samples[i]
            lp = lp + lowAlpha * (x - lp)
            hp = highAlpha * (hp + x - prevIn)
            prevIn = x
            lowBand[i] = lp
            highBand[i] = hp
        }

        let frameCount = (samples.count - win) / hop + 1
        var fullRMS = [Float](repeating: 0, count: frameCount)
        var logFull = [Float](repeating: 0, count: frameCount)
        var logLow = [Float](repeating: 0, count: frameCount)
        var logHigh = [Float](repeating: 0, count: frameCount)
        var peakRMS: Float = 0

        for i in 0..<frameCount {
            let offset = i * hop
            var rFull: Float = 0
            var rLow: Float = 0
            var rHigh: Float = 0
            samples.withUnsafeBufferPointer { p in
                vDSP_rmsqv(p.baseAddress! + offset, 1, &rFull, vDSP_Length(win))
            }
            lowBand.withUnsafeBufferPointer { p in
                vDSP_rmsqv(p.baseAddress! + offset, 1, &rLow, vDSP_Length(win))
            }
            highBand.withUnsafeBufferPointer { p in
                vDSP_rmsqv(p.baseAddress! + offset, 1, &rHigh, vDSP_Length(win))
            }
            fullRMS[i] = rFull
            if rFull > peakRMS { peakRMS = rFull }
            // Log compression lifts quiet sibilant hi-hats relative to booming kicks
            logFull[i] = log1p(38.0 * rFull)
            logLow[i] = log1p(38.0 * rLow)
            logHigh[i] = log1p(78.0 * rHigh)
        }

        guard peakRMS > 0.003 else {
            return VoiceAnalysisResult(duration: totalSeconds, bars: barsFor(seconds: totalSeconds, bpm: bpm))
        }

        // Multi-band positive onset flux (boosted high-end so soft "tss" hats always register)
        var flux = [Float](repeating: 0, count: frameCount)
        for i in 1..<frameCount {
            let df = max(0, logFull[i] - logFull[i - 1])
            let dl = max(0, logLow[i] - logLow[i - 1])
            let dh = max(0, logHigh[i] - logHigh[i - 1])
            flux[i] = max(df, max(dl, dh * 1.38))
        }

        // Noise floor from the quietest 15% of frames, capped so continuous dense beatboxing isn't treated as noise
        let sortedRMS = fullRMS.sorted()
        let rawFloor = sortedRMS[min(sortedRMS.count - 1, Int(Double(sortedRMS.count) * 0.15))]
        let noiseFloor = min(rawFloor, peakRMS * 0.09)

        // Sensitivity 0...1 controls how far above local average & noise floor an onset must rise
        let sens = min(max(sensitivity, 0), 1)
        let localMult: Float = 2.45 - sens * 1.60       // 2.45x (strict) down to 0.85x (extra sensitive)
        let minFluxAbs: Float = 0.20 - sens * 0.165     // 0.20 down to 0.035
        let minRMSAbs: Float = max(noiseFloor * (2.4 - sens * 1.3), 0.0028)
        let minGapFrames = max(1, Int(0.058 / (Double(hop) / sampleRate))) // 58 ms (catches fast 16th-note hats)
        let localRadius = max(4, Int(0.18 / (Double(hop) / sampleRate)))   // ±180 ms local adaptive window

        var detectedFeatures: [HitFeatures] = []
        var lastHitFrame = -minGapFrames

        for i in 1..<(frameCount - 1) {
            guard i - lastHitFrame >= minGapFrames else { continue }
            guard flux[i] >= minFluxAbs,
                  flux[i] >= flux[i - 1],
                  flux[i] >= flux[i + 1] else { continue }

            // Peak RMS in the immediate 24 ms attack
            let attackEnd = min(frameCount - 1, i + 4)
            var hitRMS = fullRMS[i]
            for k in i...attackEnd where fullRMS[k] > hitRMS { hitRMS = fullRMS[k] }
            guard hitRMS >= minRMSAbs else { continue }

            // Local adaptive flux average so quiet hats after a loud kick still trigger cleanly
            let lo = max(0, i - localRadius)
            let hi = min(frameCount - 1, i + localRadius)
            var localSum: Float = 0
            for k in lo...hi { localSum += flux[k] }
            let localMean = localSum / Float(hi - lo + 1)
            guard flux[i] >= localMean * localMult + 0.015 else { continue }

            // Breath-swell rejection: slow inhales have high energy already present 24-36ms before the peak
            if i >= 6 {
                let preAvg = (fullRMS[i - 4] + fullRMS[i - 5] + fullRMS[i - 6]) / 3.0
                if preAvg > hitRMS * 0.72 && flux[i] < 0.28 {
                    continue
                }
            }

            let startSample = i * hop
            let sliceLen = min(Int(sampleRate * 0.048), samples.count - startSample)
            guard sliceLen >= 64 else { continue }

            let feat = extractHitFeatures(
                samples: samples,
                lowBand: lowBand,
                highBand: highBand,
                start: startSample,
                length: sliceLen,
                sampleRate: sampleRate,
                fullRMS: fullRMS,
                onsetFrame: i,
                hop: hop,
                hitRMS: hitRMS
            )

            // Post-kick low-band refractory guard (95 ms): prevents "boom-uh" lip release double-kicks
            // while still letting crisp 16th-note "tss" hi-hats trigger right after a kick.
            if let prev = detectedFeatures.last,
               (feat.time - prev.time) < 0.095,
               prev.lowRatio > 0.34,
               feat.lowRatio > 0.26 && feat.highRatio < 0.24 && feat.rms < prev.rms * 0.85 {
                continue
            }

            detectedFeatures.append(feat)
            lastHitFrame = i
        }

        guard !detectedFeatures.isEmpty else {
            return VoiceAnalysisResult(duration: totalSeconds, bars: barsFor(seconds: totalSeconds, bpm: bpm))
        }

        // Self-calibrating classification (or personal calibrated voice centroids if available)
        let activeProfile = voiceProfile ?? BeatboxVoiceProfile.loadSaved()
        let pads = classifyTakeHits(detectedFeatures, threeVoiceMode: threeVoiceMode, profile: activeProfile.isComplete ? activeProfile : nil)

        // Normalize velocities cleanly (using 90th-percentile hit RMS so one pop doesn't make everything quiet)
        let sortedHitRMS = detectedFeatures.map { $0.rms }.sorted()
        let refRMS = max(sortedHitRMS[min(sortedHitRMS.count - 1, Int(Double(sortedHitRMS.count) * 0.85))], 0.01)

        var hits: [DrumHit] = []
        for (idx, feat) in detectedFeatures.enumerated() {
            let normAmp = min(max(feat.rms / refRMS, 0.25), 1.0)
            let velocity = UInt8(min(124, max(68, Int(62 + normAmp * 60))))
            hits.append(DrumHit(time: feat.time, pad: pads[idx], velocity: velocity))
        }

        // Exact Beat-1 (0.0s) alignment so leading silence never shifts the groove off the grid.
        if let firstTime = hits.first?.time, firstTime > 0.02 {
            if alignFirstHitToBeatOne {
                hits = hits.map { DrumHit(time: max(0, $0.time - firstTime), pad: $0.pad, velocity: $0.velocity) }
            } else if firstTime > 0.15 {
                let beat = 60.0 / Double(max(bpm, 40))
                let trim = floor(firstTime / beat) * beat
                if trim > 0 {
                    hits = hits.map { DrumHit(time: max(0, $0.time - trim), pad: $0.pad, velocity: $0.velocity) }
                }
            }
        }

        if quantize != .off {
            hits = DrumKit.snap(hits, bpm: bpm, division: quantize.rawValue)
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

        let endTime = max(hits.last?.time ?? 0, min(totalSeconds, (hits.last?.time ?? 0) + 0.35))
        let bars = barsFor(seconds: max(endTime, 0.5), bpm: bpm)
        let barLength = DeckMath.barDuration(bpm: max(bpm, 40))
        return VoiceAnalysisResult(drumHits: hits, duration: Double(bars) * barLength, bars: bars)
    }

    private static func extractHitFeatures(
        samples: [Float],
        lowBand: [Float],
        highBand: [Float],
        start: Int,
        length: Int,
        sampleRate: Double,
        fullRMS: [Float],
        onsetFrame: Int,
        hop: Int,
        hitRMS: Float
    ) -> HitFeatures {
        var crossings = 0
        var totalE: Double = 0
        var lowE: Double = 0
        var highE: Double = 0

        for idx in start..<(start + length) {
            if idx > start {
                if (samples[idx] >= 0 && samples[idx - 1] < 0) || (samples[idx] < 0 && samples[idx - 1] >= 0) {
                    crossings += 1
                }
            }
            let x = Double(samples[idx])
            let l = Double(lowBand[idx])
            let h = Double(highBand[idx])
            totalE += x * x
            lowE += l * l
            highE += h * h
        }

        let safeTotal = max(totalE, 1e-9)
        let lowRatio = min(1.0, lowE / safeTotal)
        let highRatio = min(1.0, highE / safeTotal)
        let midRatio = max(0.0, 1.0 - lowRatio - highRatio)
        let zcr = Double(crossings) / Double(length)

        // Composite brightness score (0 = deep bass thump, 1 = bright airy hiss)
        let brightness = min(1.0, highRatio * 0.65 + min(1.0, zcr / 0.28) * 0.35)

        // Tail ratio at ~100 ms after onset (distinguishes Open Hat / Tom from tight Closed Hat / Clap)
        let tailOffsetFrames = max(4, Int(0.10 / (Double(hop) / sampleRate)))
        let tailFrame = min(fullRMS.count - 1, onsetFrame + tailOffsetFrames)
        let tailRatio = hitRMS > 1e-5 ? Double(fullRMS[tailFrame] / hitRMS) : 0

        // Check if this hit has a clear vocal pitch (100–360 Hz -> pitched mouth-tom like "doom"/"bom")
        let tonalLen = min(length, Int(sampleRate * 0.036))
        let isTonal: Bool
        if tonalLen >= 256 && lowRatio < 0.65 && highRatio < 0.25 {
            if let f = detectPitchYIN(samples: samples, start: start, length: tonalLen, sampleRate: sampleRate) {
                isTonal = (f >= 110 && f <= 380)
            } else {
                isTonal = false
            }
        } else {
            isTonal = false
        }

        return HitFeatures(
            startSample: start,
            time: Double(start) / sampleRate,
            rms: hitRMS,
            lowRatio: lowRatio,
            midRatio: midRatio,
            highRatio: highRatio,
            zcr: zcr,
            brightness: brightness,
            tailRatio: tailRatio,
            isTonal: isTonal
        )
    }

    /// Classifies all hits in a take using personal voice calibration (when present) or
    /// take-relative acoustic adaptation (3-voice Kick/Snare/Hat mode or full 6-voice mode).
    private static func classifyTakeHits(_ features: [HitFeatures],
                                         threeVoiceMode: Bool = false,
                                         profile: BeatboxVoiceProfile? = nil) -> [Int] {
        guard !features.isEmpty else { return [] }

        // If the musician calibrated their own voice ("Boom", "Kah", "Tss"), use nearest-centroid matching.
        if let p = profile, let k = p.kick, let s = p.snare, let h = p.hat {
            func dist(_ f: HitFeatures, _ c: BeatboxVoiceProfile.Centroid) -> Double {
                let dLow = (f.lowRatio - c.lowRatio) * 1.4
                let dHigh = (f.highRatio - c.highRatio) * 1.4
                let dZcr = (f.zcr - c.zcr) * 3.0
                let dBright = (f.brightness - c.brightness) * 1.2
                return dLow * dLow + dHigh * dHigh + dZcr * dZcr + dBright * dBright
            }
            return features.map { f in
                let dk = dist(f, k)
                let ds = dist(f, s)
                let dh = dist(f, h)
                if dh <= dk && dh <= ds {
                    return (!threeVoiceMode && f.tailRatio > 0.36) ? 3 : 2
                } else if dk <= ds {
                    return 0
                } else {
                    return 1
                }
            }
        }

        // Compute take-relative brightness & bass percentiles when there are multiple hits
        let sortedBright = features.map { $0.brightness }.sorted()
        let sortedLow = features.map { $0.lowRatio }.sorted()
        let medianBright = sortedBright[sortedBright.count / 2]
        let brightSpan = max(0.12, (sortedBright.last ?? 0.5) - (sortedBright.first ?? 0.0))
        let medianLow = sortedLow[sortedLow.count / 2]
        let hasContrast = features.count >= 3 && brightSpan > 0.18

        return features.map { f in
            // 1. Crisp / sibilant high-frequency hit -> Closed Hat (2) or Open Hat (3)
            let isHighAbsolute = f.zcr > 0.145 || f.highRatio > 0.34
            let isHighRelative = hasContrast && (f.brightness > medianBright + brightSpan * 0.25) && (f.zcr > 0.095 || f.highRatio > 0.20)
            if isHighAbsolute || isHighRelative {
                return (!threeVoiceMode && f.tailRatio > 0.34) ? 3 : 2
            }

            // 2. Deep low-end thump -> Kick (0)
            let isLowAbsolute = f.lowRatio > 0.34 && f.zcr < 0.09
            let isLowRelative = hasContrast && (f.lowRatio > medianLow + 0.12) && (f.brightness < medianBright - brightSpan * 0.10) && f.zcr < 0.105
            if isLowAbsolute || isLowRelative {
                return 0
            }

            if !threeVoiceMode {
                // 3. Pitched resonant mid-low mouth drum ("dum", "bom") -> Mid Tom (5)
                if f.isTonal && f.tailRatio > 0.22 && f.lowRatio > 0.16 && f.zcr < 0.09 {
                    return 5
                }
                // 4. Dry, sharp mid-high snap/pop -> Clap (8)
                if f.highRatio > 0.20 && f.zcr > 0.10 && f.tailRatio < 0.18 {
                    return 8
                }
            }

            // 5. Punchy mid-band burst ("kah", "pf", "pah") -> Snare (1)
            return 1
        }
    }

    // MARK: - Hum / Sing → Melody (Noise-Floor Gate + Smooth Legato Segmentation)

    /// Tracks vocal pitch over time, segments smoothly into notes (merging brief vibrato/breath dips),
    /// optionally snaps to key and beat grid, and optionally generates matching accompaniment chords.
    public static func analyzeMelody(
        samples rawSamples: [Float],
        sampleRate: Double,
        bpm: Int,
        key: MusicalKey = MusicalKey(),
        snapToKey: Bool = true,
        quantize: QuantizeGrid = .eighth,
        octaveShift: Int = 0,
        addChords: Bool = false,
        micBoost: Float = 1.0
    ) -> VoiceAnalysisResult {
        guard !rawSamples.isEmpty, sampleRate > 0 else { return VoiceAnalysisResult() }
        let samples = prepareSamples(rawSamples, gain: micBoost)
        let totalSeconds = Double(samples.count) / sampleRate
        let win = max(512, Int(sampleRate * 0.042)) // ~42 ms window (captures down to ~72 Hz)
        let hop = max(128, Int(sampleRate * 0.014)) // 14 ms hop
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
        guard peakRMS > 0.004 else {
            return VoiceAnalysisResult(duration: totalSeconds, bars: barsFor(seconds: totalSeconds, bpm: bpm))
        }

        // Noise-floor-relative gate with hysteresis, capped so continuous singing isn't treated as noise
        let sortedRMS = frameRMS.sorted()
        let rawFloor = sortedRMS[min(sortedRMS.count - 1, Int(Double(sortedRMS.count) * 0.10))]
        let noiseFloor = min(rawFloor, peakRMS * 0.10)
        let startGate = max(noiseFloor * 1.8, min(peakRMS * 0.08, 0.015), 0.005)
        let sustainGate = startGate * 0.62

        var rawMidi = [Int?](repeating: nil, count: frameCount)
        var active = false

        for i in 0..<frameCount {
            let threshold = active ? sustainGate : startGate
            guard frameRMS[i] >= threshold else {
                active = false
                continue
            }
            if let freq = detectPitchYIN(samples: samples, start: i * hop, length: win, sampleRate: sampleRate) {
                let exact = 69.0 + 12.0 * log2(freq / 440.0)
                var rounded = Int(exact.rounded())
                if rounded >= 36 && rounded <= 92 {
                    if snapToKey {
                        rounded = snapNoteToKey(rounded, key: key)
                    }
                    rawMidi[i] = rounded
                    active = true
                }
            }
        }

        // 5-frame median smoothing to eliminate pitch wobbles & single-frame gaps
        var smoothed = rawMidi
        if frameCount >= 5 {
            for i in 2..<(frameCount - 2) {
                let window = [rawMidi[i - 2], rawMidi[i - 1], rawMidi[i], rawMidi[i + 1], rawMidi[i + 2]].compactMap { $0 }.sorted()
                if window.count >= 3 {
                    smoothed[i] = window[window.count / 2]
                } else if window.isEmpty {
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
            guard dur >= 0.065 else { return }
            let finalPitch = min(max(pitch + octaveShift * 12, 28), 96)
            let vel = UInt8(min(118, max(68, Int(64 + min(1.0, maxAmp / max(peakRMS * 0.8, 0.01)) * 52))))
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

        // Merge same-pitch notes separated by tiny < 85ms breath/vibrato dips so held notes aren't choppy
        if notes.count > 1 {
            var merged: [MelodyNote] = [notes[0]]
            for n in notes.dropFirst() {
                if let last = merged.last, last.midiNote == n.midiNote, (n.start - (last.start + last.duration)) < 0.085 {
                    merged[merged.count - 1].duration = (n.start + n.duration) - last.start
                    merged[merged.count - 1].velocity = max(last.velocity, n.velocity)
                } else {
                    merged.append(n)
                }
            }
            notes = merged.enumerated().map { idx, n in
                MelodyNote(id: idx, start: n.start, duration: n.duration, midiNote: n.midiNote, velocity: n.velocity)
            }
        }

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
        }

        // Gentle legato bridging: close tiny < 130ms gaps between consecutive notes so melodies flow smoothly
        if notes.count > 1 {
            for i in 0..<(notes.count - 1) {
                let end = notes[i].start + notes[i].duration
                let nextStart = notes[i + 1].start
                let gap = nextStart - end
                if gap > 0 && gap < 0.13 {
                    notes[i].duration = max(0.06, nextStart - notes[i].start - 0.015)
                } else if gap < 0 && nextStart > notes[i].start {
                    notes[i].duration = max(0.06, nextStart - notes[i].start - 0.01)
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

        // Slightly more forgiving threshold (0.22) so breathy humming tracks smoothly
        let threshold: Float = 0.22
        var bestTau = -1
        for tau in minLag..<(maxLag - 1) {
            if cmnd[tau] < threshold && cmnd[tau] <= cmnd[tau - 1] && cmnd[tau] <= cmnd[tau + 1] {
                bestTau = tau
                break
            }
        }
        if bestTau < 0 {
            var minVal: Float = 0.32
            for tau in minLag..<(maxLag - 1) {
                if cmnd[tau] < minVal {
                    minVal = cmnd[tau]
                    bestTau = tau
                }
            }
        }
        guard bestTau > minLag && bestTau < maxLag else { return nil }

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

    /// Pitch detector tuned specifically for live acoustic guitar piezo transducers & voice (68–1000 Hz):
    /// removes DC offset, normalizes quiet plucks, applies a 2-pole ~1100 Hz low-pass filter to tame
    /// bright transducer overtones, and guards against octave-up harmonic errors on low strings (E2/A2/D3).
    public static func detectTunerPitch(samples raw: [Float], sampleRate: Double) -> Double? {
        guard raw.count >= 1024, sampleRate > 0 else { return nil }
        let prepared = prepareSamples(raw, gain: 1.5)
        var peak: Float = 0
        vDSP_maxmgv(prepared, 1, &peak, vDSP_Length(prepared.count))
        guard peak > 0.01 else { return nil }

        // 2-pole low-pass at ~1100 Hz to suppress piezo scratch & high harmonics while preserving E2..E5
        let dt = 1.0 / sampleRate
        let alpha = Float(dt / (1.0 / (2.0 * Double.pi * 1100.0) + dt))
        var filtered = [Float](repeating: 0, count: prepared.count)
        var y1: Float = 0
        var y2: Float = 0
        for i in 0..<prepared.count {
            y1 += alpha * (prepared[i] - y1)
            y2 += alpha * (y1 - y2)
            filtered[i] = y2
        }

        let length = filtered.count
        let minLag = max(16, Int(sampleRate / 1000.0))
        let maxLag = min(length / 2 - 2, Int(sampleRate / 68.0))
        guard maxLag > minLag + 4 else { return nil }

        let halfLen = length / 2
        var diff = [Float](repeating: 0, count: maxLag + 1)
        for tau in 1...maxLag {
            var sum: Float = 0
            for j in 0..<halfLen {
                let d = filtered[j] - filtered[j + tau]
                sum += d * d
            }
            diff[tau] = sum
        }

        var cmnd = [Float](repeating: 1, count: maxLag + 1)
        var runningSum: Float = 0
        for tau in 1...maxLag {
            runningSum += diff[tau]
            cmnd[tau] = runningSum > 0 ? diff[tau] * Float(tau) / runningSum : 1
        }

        // Forgiving threshold (0.35) for harmonic-rich acoustic guitar pickups
        let threshold: Float = 0.35
        var bestTau = -1
        for tau in minLag..<(maxLag - 1) {
            if cmnd[tau] < threshold && cmnd[tau] <= cmnd[tau - 1] && cmnd[tau] <= cmnd[tau + 1] {
                bestTau = tau
                break
            }
        }
        if bestTau < 0 {
            var minVal: Float = 0.45
            for tau in minLag..<(maxLag - 1) {
                if cmnd[tau] < minVal {
                    minVal = cmnd[tau]
                    bestTau = tau
                }
            }
        }
        guard bestTau > minLag && bestTau < maxLag else { return nil }

        // Octave-error guard: only prefer 2 * bestTau when bestTau is noticeably imperfect
        // and 2 * bestTau is a significantly deeper minimum (true sub-harmonic fundamental).
        let doubleTau = bestTau * 2
        if cmnd[bestTau] > 0.12 && doubleTau < maxLag - 2 {
            var localBest = doubleTau
            for candidate in max(minLag, doubleTau - 4)...min(maxLag - 1, doubleTau + 4) {
                if cmnd[candidate] < cmnd[localBest] { localBest = candidate }
            }
            if cmnd[localBest] < cmnd[bestTau] * 0.72 {
                bestTau = localBest
            }
        }

        let s0 = cmnd[bestTau - 1]
        let s1 = cmnd[bestTau]
        let s2 = cmnd[bestTau + 1]
        let denom = 2.0 * (s0 - 2.0 * s1 + s2)
        let refinedTau: Double = abs(denom) > 1e-6 ? Double(bestTau) + Double(s0 - s2) / Double(denom) : Double(bestTau)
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

        let candidateDegrees = [0, 3, 4, 5].filter { $0 < intervals.count }
        var chords: [MelodyNote] = []
        var nextID = 10_000

        for bar in 0..<bars {
            let start = Double(bar) * barDur
            let end = start + barDur
            let barNotes = notes.filter { $0.start >= start - 0.05 && $0.start < end - 0.05 }
            guard !barNotes.isEmpty else { continue }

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
    /// When `exactDuration` is provided, the rendered file ends cleanly on the bar boundary for gapless looping.
    public static func renderMelody(
        notes: [MelodyNote],
        chords: [MelodyNote] = [],
        instrument: MelodicInstrument,
        to url: URL,
        exactDuration: Double? = nil
    ) throws {
        guard DrumKit.isAvailable else {
            throw ServiceError("This Mac's built-in instrument sounds could not be found.")
        }
        let allNotes = notes + chords
        guard !allNotes.isEmpty else {
            throw ServiceError("No notes were detected. Try humming a little louder or raising Mic Boost.")
        }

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
            if abs(a.time - b.time) < 1e-6 { return !a.isOn && b.isOn }
            return a.time < b.time
        }
        let endTime = events.last?.time ?? 1.0
        let durationSeconds = exactDuration.map { max($0, 0.25) } ?? (endTime + 1.2)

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
            let totalFrames = AVAudioFramePosition(durationSeconds * rate)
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

        rawEvents.append(RawEvent(tick: 0, bytes: [
            0xFF, 0x51, 0x03,
            UInt8((microsPerBeat >> 16) & 0xFF),
            UInt8((microsPerBeat >> 8) & 0xFF),
            UInt8(microsPerBeat & 0xFF),
        ]))

        if !melodyNotes.isEmpty {
            rawEvents.append(RawEvent(tick: 0, bytes: [0xC0, UInt8(instrument.rawValue)]))
            for n in melodyNotes {
                let onTick = UInt32(max(0, (n.start * ticksPerSecond).rounded()))
                let offTick = UInt32(max(Double(onTick + 1), ((n.start + n.duration) * ticksPerSecond).rounded()))
                rawEvents.append(RawEvent(tick: onTick, bytes: [0x90, n.midiNote, n.velocity]))
                rawEvents.append(RawEvent(tick: offTick, bytes: [0x80, n.midiNote, 0]))
            }
        }

        if !drumHits.isEmpty {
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
        track.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00])

        var fileData = Data()
        fileData.append(contentsOf: [0x4D, 0x54, 0x68, 0x64])
        fileData.append(contentsOf: bigEndian32(6))
        fileData.append(contentsOf: bigEndian16(0))
        fileData.append(contentsOf: bigEndian16(1))
        fileData.append(contentsOf: bigEndian16(ppq))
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
