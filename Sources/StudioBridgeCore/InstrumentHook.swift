import AVFoundation
import Combine
import CoreAudio
import Foundation

/// Instrument source for recording a musical hook hint on the Create screen.
public enum HookInstrument: String, CaseIterable, Identifiable, Codable {
    case piano
    case drums
    case guitar
    case beatbox

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .piano: return "Piano"
        case .drums: return "Drums"
        case .guitar: return "Guitar"
        case .beatbox: return "Beatbox"
        }
    }

    public var icon: String {
        switch self {
        case .piano: return "pianokeys"
        case .drums: return "circle.grid.3x3.fill"
        case .guitar: return "guitars"
        case .beatbox: return "mic.fill"
        }
    }

    public var promptHint: String {
        switch self {
        case .piano: return "Play a short riff or chord progression on your Yamaha P-125, then click Stop."
        case .drums: return "Tap a beat on your Maschine pads, then click Stop."
        case .guitar: return "Play a short riff on your guitar (Yamaha mixer Port 3 / mic), then click Stop."
        case .beatbox: return "Beatbox a steady groove (\"boom – tss – kah – tss\") into your mic, then click Stop."
        }
    }

    /// Which AudioHub stem row receives this hook when layered directly into the song.
    public var stemSlot: Int {
        switch self {
        case .drums, .beatbox: return StemKind.rhythm.rawValue
        case .piano, .guitar: return StemKind.backing.rawValue
        }
    }
}

/// How a recorded hook should be used when creating and generating the song.
public enum HookUsageMode: String, CaseIterable, Identifiable, Codable {
    case notesOnly
    case actualHook
    case both

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .notesOnly: return "Notes Hint"
        case .actualHook: return "Actual Hook"
        case .both: return "Both"
        }
    }

    public var includesNotesPrompt: Bool {
        return self == .notesOnly || self == .both
    }

    public var includesActualAudio: Bool {
        return self == .actualHook || self == .both
    }
}

/// An analyzed instrument hook recorded by the musician to seed song creation and audio generation.
public struct RecordedHook: Codable, Equatable {
    public var instrument: HookInstrument
    public var bpm: Int
    public var key: MusicalKey?
    public var tokens: [String]
    public var durationSeconds: Double
    public var summary: String
    public var promptDescription: String
    /// Local WAV file of the actual recorded hook (exact guitar audio, or rendered piano/drum take).
    public var audioURL: URL?
    /// Whether to use the analyzed notes as an AI hint, layer the actual recorded hook into the song, or both.
    public var usageMode: HookUsageMode

    public init(instrument: HookInstrument, bpm: Int, key: MusicalKey?, tokens: [String],
                durationSeconds: Double, summary: String, promptDescription: String,
                audioURL: URL? = nil, usageMode: HookUsageMode = .both) {
        self.instrument = instrument
        self.bpm = bpm
        self.key = key
        self.tokens = tokens
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.promptDescription = promptDescription
        self.audioURL = audioURL
        self.usageMode = usageMode
    }
}

/// Pure musical analysis & audio rendering for recorded Piano MIDI, Drum Pad MIDI, and Guitar Audio hooks.
public enum HookAnalyzer {
    private static let pitchNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    // MARK: - Piano Hook Analysis

    public static func analyzePiano(events: [(time: Double, note: UInt8)],
                                    fallbackBPM: Int = 100,
                                    audioURL: URL? = nil,
                                    usageMode: HookUsageMode = .both) -> RecordedHook? {
        let sorted = events.sorted { $0.time < $1.time }
        guard !sorted.isEmpty else { return nil }

        // Group notes struck within 65 ms into chords or single melody notes.
        var clusters: [(time: Double, notes: [UInt8])] = []
        for event in sorted {
            if let last = clusters.last, event.time - last.time <= 0.065 {
                var merged = last.notes
                if !merged.contains(event.note) { merged.append(event.note) }
                clusters[clusters.count - 1].notes = merged.sorted()
            } else {
                clusters.append((event.time, [event.note]))
            }
        }

        let onsetTimes = clusters.map { $0.time }
        let bpm = estimateBPM(from: onsetTimes, fallback: fallbackBPM)
        let allNotes = sorted.map { $0.note }
        let detectedKey = detectKey(from: allNotes)

        var tokens: [String] = []
        for cluster in clusters.prefix(16) {
            if cluster.notes.count >= 3, let chord = identifyChord(notes: cluster.notes) {
                tokens.append(chord)
            } else if cluster.notes.count == 2 {
                tokens.append(cluster.notes.map { noteName($0) }.joined(separator: "+"))
            } else if let first = cluster.notes.first {
                tokens.append(noteName(first))
            }
        }

        let duration = max(0.5, (sorted.last!.time - sorted.first!.time) + 0.8)
        let sequence = tokens.prefix(8).joined(separator: " → ")
        let keyTitle = detectedKey?.title ?? "Free key"
        let summary = "Piano hook · ~\(bpm) BPM · \(keyTitle) · \(sequence)"

        let prompt = """
        Exact musician-recorded Piano hook (approx. \(bpm) BPM, \(keyTitle), \(sorted.count) notes): \
        played sequence \(tokens.joined(separator: " -> ")). \
        Build the song directly around this exact piano hook, keeping its tempo (\(bpm) BPM), key (\(keyTitle)), \
        and exact chord/melody motif as the signature hook of the arrangement.
        """

        return RecordedHook(
            instrument: .piano,
            bpm: bpm,
            key: detectedKey,
            tokens: tokens,
            durationSeconds: duration,
            summary: summary,
            promptDescription: prompt,
            audioURL: audioURL,
            usageMode: usageMode
        )
    }

    // MARK: - Drum Hook Analysis

    public static func analyzeDrums(events: [(time: Double, pad: Int)],
                                    fallbackBPM: Int = 100,
                                    audioURL: URL? = nil,
                                    usageMode: HookUsageMode = .both) -> RecordedHook? {
        let sorted = events.sorted { $0.time < $1.time }
        guard !sorted.isEmpty else { return nil }

        let onsetTimes = sorted.map { $0.time }
        let bpm = estimateBPM(from: onsetTimes, fallback: fallbackBPM)
        let stepSeconds = 60.0 / Double(bpm) / 4.0 // 16th-note step
        let t0 = sorted.first!.time

        var voiceSteps: [String: Set<Int>] = [:]
        var orderedVoices: [String] = []
        for event in sorted {
            let name = drumName(forPad: event.pad)
            let rawStep = Int(((event.time - t0) / max(0.03, stepSeconds)).rounded())
            let step = (rawStep % 16) + 1 // 1...16
            if voiceSteps[name] == nil {
                orderedVoices.append(name)
                voiceSteps[name] = []
            }
            voiceSteps[name]?.insert(step)
        }

        var tokens: [String] = []
        for voice in orderedVoices {
            let steps = (voiceSteps[voice] ?? []).sorted().map { String($0) }.joined(separator: ",")
            tokens.append("\(voice) on \(steps)")
        }

        let duration = max(0.5, (sorted.last!.time - t0) + 0.5)
        let shortGroove = tokens.prefix(3).joined(separator: " · ")
        let summary = "Drum hook · ~\(bpm) BPM · \(shortGroove)"

        let prompt = """
        Exact musician-recorded Drum groove (approx. \(bpm) BPM, 16-step pattern, \(sorted.count) hits): \
        \(tokens.joined(separator: "; ")). \
        Build the song directly around this exact drum pocket and tempo (\(bpm) BPM), locking the bass and chords \
        to these exact kick/snare/percussion accents.
        """

        return RecordedHook(
            instrument: .drums,
            bpm: bpm,
            key: nil,
            tokens: tokens,
            durationSeconds: duration,
            summary: summary,
            promptDescription: prompt,
            audioURL: audioURL,
            usageMode: usageMode
        )
    }

    // MARK: - Guitar Audio Hook Analysis

    public static func analyzeGuitar(samples: [Float],
                                     sampleRate: Double,
                                     fallbackBPM: Int = 100,
                                     audioURL: URL? = nil,
                                     usageMode: HookUsageMode = .both) -> RecordedHook? {
        guard samples.count >= 4096, sampleRate > 8000 else { return nil }

        let windowSize = 4096
        let hopSize = 1024 // ~21 ms at 48 kHz
        var rawEvents: [(time: Double, note: UInt8)] = []

        var activeNote: UInt8?
        var stableCount = 0
        var activeStart: Double = 0

        var idx = 0
        while idx + windowSize <= samples.count {
            let slice = Array(samples[idx..<(idx + windowSize)])
            let time = Double(idx) / sampleRate
            if let hz = VoiceToStem.detectTunerPitch(samples: slice, sampleRate: sampleRate),
               hz >= 75, hz <= 1150 {
                let midiFloat = 69.0 + 12.0 * log2(hz / 440.0)
                let midi = UInt8(min(max(Int(midiFloat.rounded()), 36), 88))
                if midi == activeNote {
                    stableCount += 1
                    if stableCount == 2 {
                        if rawEvents.last?.note != midi || (activeStart - (rawEvents.last?.time ?? -1)) > 0.28 {
                            rawEvents.append((activeStart, midi))
                        }
                    }
                } else {
                    activeNote = midi
                    stableCount = 1
                    activeStart = time
                }
            } else {
                activeNote = nil
                stableCount = 0
            }
            idx += hopSize
        }

        guard !rawEvents.isEmpty else { return nil }

        let bpm = estimateBPM(from: rawEvents.map { $0.time }, fallback: fallbackBPM)
        let detectedKey = detectKey(from: rawEvents.map { $0.note })
        let tokens = rawEvents.prefix(16).map { noteName($0.note) }
        let duration = Double(samples.count) / sampleRate
        let keyTitle = detectedKey?.title ?? "Free key"
        let sequence = tokens.prefix(8).joined(separator: " → ")
        let summary = "Guitar hook · ~\(bpm) BPM · \(keyTitle) · \(sequence)"

        let prompt = """
        Exact musician-recorded Guitar riff (approx. \(bpm) BPM, \(keyTitle), \(rawEvents.count) notes): \
        played notes \(tokens.joined(separator: " -> ")). \
        Build the song directly around this exact guitar hook, locking the tempo (\(bpm) BPM), key (\(keyTitle)), \
        and harmony to this exact guitar riff as the signature hook.
        """

        return RecordedHook(
            instrument: .guitar,
            bpm: bpm,
            key: detectedKey,
            tokens: tokens,
            durationSeconds: duration,
            summary: summary,
            promptDescription: prompt,
            audioURL: audioURL,
            usageMode: usageMode
        )
    }

    // MARK: - Beatbox Audio Hook Analysis (Extra-Sensitive 3-Voice Timed Groove)

    /// Analyzes a beatbox recording using extra-sensitive high-band onset detection, breath-swell
    /// rejection, exact Beat-1 alignment, 3-voice Kick/Snare/Hat separation (or personal voice
    /// calibration), and tight 16th-note quantization — rendering a usable, bar-locked drum WAV.
    public static func analyzeBeatbox(samples: [Float],
                                      sampleRate: Double,
                                      fallbackBPM: Int = 100,
                                      wavOutputURL: URL? = nil,
                                      usageMode: HookUsageMode = .both) -> RecordedHook? {
        guard samples.count >= 4096, sampleRate > 8000 else { return nil }

        // First pass unquantized to detect exact onset times & estimate the musician's performed BPM
        let rawPass = VoiceToStem.analyzeBeatbox(
            samples: samples,
            sampleRate: sampleRate,
            bpm: fallbackBPM,
            quantize: .off,
            sensitivity: 0.80,
            micBoost: 1.40,
            alignFirstHitToBeatOne: true,
            threeVoiceMode: true
        )
        guard !rawPass.drumHits.isEmpty else { return nil }

        // Prefer kick+snare pulse spacing for tempo estimation when available
        let anchorTimes = rawPass.drumHits.filter { $0.pad == 0 || $0.pad == 1 }.map { $0.time }
        let bpm = estimateBPM(from: anchorTimes.count >= 3 ? anchorTimes : rawPass.drumHits.map { $0.time }, fallback: fallbackBPM)

        // Second pass quantized tightly to 16th notes at the detected BPM
        let tight = VoiceToStem.analyzeBeatbox(
            samples: samples,
            sampleRate: sampleRate,
            bpm: bpm,
            quantize: .sixteenth,
            sensitivity: 0.80,
            micBoost: 1.40,
            alignFirstHitToBeatOne: true,
            threeVoiceMode: true
        )
        guard !tight.drumHits.isEmpty else { return nil }

        // Polish into a tight, gapless 1- or 2-bar quantized studio beat (no trailing dead air)
        let rawEvents = tight.drumHits.map { (time: $0.time, pad: $0.pad, velocity: $0.velocity) }
        let polished = quantizeAndPolishBeat(events: rawEvents, bpm: bpm, isBeatbox: true)
        guard !polished.events.isEmpty else { return nil }

        var renderedURL: URL? = nil
        if let outURL = wavOutputURL {
            if renderDrumHook(events: polished.events, bpm: bpm, exactBars: polished.bars, to: outURL) {
                renderedURL = outURL
            }
        }

        let stepSeconds = 60.0 / Double(bpm) / 4.0
        var voiceSteps: [String: Set<Int>] = [:]
        var orderedVoices: [String] = []
        for hit in polished.events {
            let name = drumName(forPad: hit.pad)
            let step = (Int((hit.time / max(0.03, stepSeconds)).rounded()) % 16) + 1
            if voiceSteps[name] == nil {
                orderedVoices.append(name)
                voiceSteps[name] = []
            }
            voiceSteps[name]?.insert(step)
        }
        var tokens: [String] = []
        for voice in orderedVoices {
            let steps = (voiceSteps[voice] ?? []).sorted().map { String($0) }.joined(separator: ",")
            tokens.append("\(voice) on \(steps)")
        }

        let barSec = (60.0 / Double(bpm)) * 4.0
        let loopDuration = Double(polished.bars) * barSec
        let shortGroove = tokens.prefix(3).joined(separator: " · ")
        let barLabel = polished.bars == 1 ? "1-bar beat" : "\(polished.bars)-bar beat"
        let summary = "Beatbox hook · \(bpm) BPM · \(barLabel) (quantized) · \(shortGroove)"
        let prompt = """
        Exact musician-recorded Beatbox drum groove (\(bpm) BPM, quantized \(barLabel), 16-step pattern, \(polished.events.count) hits): \
        \(tokens.joined(separator: "; ")). \
        Build the song directly around this exact drum pocket and tempo (\(bpm) BPM), locking the bass and chords \
        to these exact kick/snare/hi-hat accents.
        """

        return RecordedHook(
            instrument: .beatbox,
            bpm: bpm,
            key: nil,
            tokens: tokens,
            durationSeconds: loopDuration,
            summary: summary,
            promptDescription: prompt,
            audioURL: renderedURL,
            usageMode: usageMode
        )
    }

    // MARK: - Quantization & Usable Beat Builder

    /// Quantizes drum or beatbox hits cleanly onto a 16th-note grid, snaps the loop length to a
    /// musical bar count (1, 2, or 4 bars with zero trailing dead air), deduplicates double hits,
    /// and (for beatbox) ensures a solid musical pocket (downbeat anchor + gentle hi-hat groove
    /// if none were detected) so the rendered WAV is immediately usable as a real studio beat.
    public static func quantizeAndPolishBeat(
        events: [(time: Double, pad: Int, velocity: UInt8)],
        bpm: Int,
        isBeatbox: Bool
    ) -> (events: [(time: Double, pad: Int, velocity: UInt8)], bars: Int) {
        let sorted = events.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else { return ([], 1) }

        let safeBPM = max(60, min(180, bpm))
        let stepSec = 60.0 / Double(safeBPM) / 4.0 // 16th-note step
        let barSec = stepSec * 16.0
        let span = max(0, last.time - first.time)

        // Choose tight musical bar count without padding almost-empty trailing bars:
        // <= 1.35 bars -> 1 bar; <= 2.60 bars -> 2 bars; else 4 bars.
        let bars: Int
        if span <= barSec * 1.35 {
            bars = 1
        } else if span <= barSec * 2.60 {
            bars = 2
        } else {
            bars = 4
        }
        let totalSteps = bars * 16

        // Snap every hit to its nearest 16th-note step (wrapped cleanly into the loop if slightly past end)
        struct StepKey: Hashable {
            let step: Int
            let pad: Int
        }
        var grid: [StepKey: UInt8] = [:]
        for ev in sorted {
            let rawStep = Int(((ev.time - first.time) / stepSec).rounded())
            let step = ((rawStep % totalSteps) + totalSteps) % totalSteps
            let key = StepKey(step: step, pad: ev.pad)
            if let existing = grid[key] {
                grid[key] = max(existing, ev.velocity)
            } else {
                grid[key] = ev.velocity
            }
        }

        // If a multi-bar loop has an empty trailing bar (e.g. musician stopped partway through bar 2),
        // copy bar 1's pocket into any empty bar so the loop never drops into dead silence.
        if bars > 1 {
            let bar1Hits = grid.filter { $0.key.step < 16 }
            for b in 1..<bars {
                let start = b * 16
                let end = start + 16
                let hasHitsInBar = grid.keys.contains { $0.step >= start && $0.step < end }
                if !hasHitsInBar {
                    for (k, vel) in bar1Hits {
                        grid[StepKey(step: start + k.step, pad: k.pad)] = vel
                    }
                }
            }
        }

        // Beatbox groove polish: keep every user-performed hit while ensuring a tight, usable beat.
        if isBeatbox {
            // Ensure beat 1 of each bar has a solid Kick anchor if no kick exists in that bar.
            for b in 0..<bars {
                let start = b * 16
                let end = start + 16
                let hasKick = grid.keys.contains { $0.pad == 0 && $0.step >= start && $0.step < end }
                if !hasKick {
                    grid[StepKey(step: start, pad: 0)] = 108
                }
            }
            // If the user beatboxed kicks/snares without enough hi-hats to carry the groove,
            // layer a subtle, pocket-tight 8th-note closed hi-hat pulse so it sounds like a complete beat.
            let hatCount = grid.keys.filter { $0.pad == 2 || $0.pad == 3 }.count
            if hatCount < bars * 2 {
                for b in 0..<bars {
                    for eighth in 0..<8 {
                        let step = b * 16 + eighth * 2
                        let key = StepKey(step: step, pad: 2)
                        if grid[key] == nil {
                            // Subtle groove accents on downbeats, softer on offbeats
                            grid[key] = (eighth % 2 == 0) ? 78 : 62
                        }
                    }
                }
            }
        }

        // Subtle musical swing (12 ms on off-beat 16ths) keeps quantized beats feeling alive, not robotic.
        let swingOffset = stepSec * 0.08
        let result: [(time: Double, pad: Int, velocity: UInt8)] = grid.map { key, vel in
            let swing = (key.step % 2 == 1) ? swingOffset : 0
            return (time: Double(key.step) * stepSec + swing, pad: key.pad, velocity: vel)
        }.sorted { lhs, rhs in
            if abs(lhs.time - rhs.time) > 0.0001 { return lhs.time < rhs.time }
            return lhs.pad < rhs.pad
        }
        return (result, bars)
    }

    /// Quantizes piano MIDI events cleanly onto a 16th-note grid (locking chord clusters onto the
    /// exact same step) and snaps to a clean 1-, 2-, or 4-bar loop with no trailing dead air.
    public static func quantizePianoEvents(
        events: [(time: Double, note: UInt8, velocity: UInt8)],
        bpm: Int
    ) -> (events: [(time: Double, note: UInt8, velocity: UInt8)], bars: Int) {
        let sorted = events.sorted { $0.time < $1.time }
        guard let first = sorted.first, let last = sorted.last else { return ([], 1) }

        let safeBPM = max(60, min(180, bpm))
        let stepSec = 60.0 / Double(safeBPM) / 4.0
        let barSec = stepSec * 16.0
        let span = max(0, last.time - first.time)

        let bars: Int
        if span <= barSec * 1.35 {
            bars = 1
        } else if span <= barSec * 2.60 {
            bars = 2
        } else {
            bars = 4
        }
        let totalSteps = bars * 16

        // Cluster notes played within 65 ms so chords stay tightly aligned on the exact same step
        var clusters: [(time: Double, notes: [(note: UInt8, velocity: UInt8)])] = []
        for ev in sorted {
            if let lastCluster = clusters.last, ev.time - lastCluster.time <= 0.065 {
                clusters[clusters.count - 1].notes.append((ev.note, ev.velocity))
            } else {
                clusters.append((ev.time, [(ev.note, ev.velocity)]))
            }
        }

        var quantized: [(time: Double, note: UInt8, velocity: UInt8)] = []
        for cluster in clusters {
            let rawStep = Int(((cluster.time - first.time) / stepSec).rounded())
            let step = min(totalSteps - 1, max(0, rawStep))
            let snappedTime = Double(step) * stepSec
            for item in cluster.notes {
                quantized.append((time: snappedTime, note: item.note, velocity: item.velocity))
            }
        }
        return (quantized, bars)
    }

    // MARK: - Actual Hook Audio Rendering & Looping

    /// Renders a recorded Piano MIDI hook (quantized to the 16th-note grid) to a warm stereo Rhodes WAV file.
    @discardableResult
    public static func renderPianoHook(events: [(time: Double, note: UInt8, velocity: UInt8)],
                                       bpm: Int,
                                       to url: URL) -> Bool {
        let quantized = quantizePianoEvents(events: events, bpm: bpm)
        guard !quantized.events.isEmpty else { return false }

        let sampleRate = 44100.0
        let beatSec = 60.0 / Double(max(60, min(180, bpm)))
        let barSec = beatSec * 4.0
        let totalSec = Double(quantized.bars) * barSec
        let totalFrames = Int(totalSec * sampleRate)
        guard totalFrames > 0 else { return false }

        var left = [Float](repeating: 0, count: totalFrames)
        var right = [Float](repeating: 0, count: totalFrames)

        for ev in quantized.events {
            let startFrame = max(0, Int(ev.time * sampleRate))
            let noteDur = min(1.8, max(0.35, beatSec * 1.4))
            let noteFrames = min(totalFrames - startFrame, Int(noteDur * sampleRate))
            guard noteFrames > 16 else { continue }

            let freq = 440.0 * pow(2.0, (Double(ev.note) - 69.0) / 12.0)
            let vel = Float(max(35, Int(ev.velocity))) / 127.0 * 0.28
            let pan = Float(min(max((Double(ev.note) - 48.0) / 36.0, 0.15), 0.85))
            let gainL = vel * cos(pan * .pi * 0.5)
            let gainR = vel * sin(pan * .pi * 0.5)

            for i in 0..<noteFrames {
                let t = Double(i) / sampleRate
                let attack = min(1.0, t / 0.008)
                let decay = exp(-t * 2.6)
                let env = Float(attack * decay)
                let fundamental = sin(2.0 * .pi * freq * t)
                let tine = 0.28 * sin(2.0 * .pi * freq * 2.0 * t) * exp(-t * 6.5)
                let shimmer = 0.10 * sin(2.0 * .pi * freq * 3.0 * t) * exp(-t * 10.0)
                let sample = Float(fundamental + tine + shimmer) * env
                left[startFrame + i] += sample * gainL
                right[startFrame + i] += sample * gainR
            }
        }

        normalizeStereo(left: &left, right: &right, targetPeak: 0.82)
        return writeStereoWAV(left: left, right: right, sampleRate: sampleRate, to: url)
    }

    /// Renders a quantized Drum Pad or Beatbox hook to a punchy, studio-grade stereo WAV aligned to exact bars.
    @discardableResult
    public static func renderDrumHook(events: [(time: Double, pad: Int, velocity: UInt8)],
                                      bpm: Int,
                                      exactBars: Int? = nil,
                                      to url: URL) -> Bool {
        let prepared: (events: [(time: Double, pad: Int, velocity: UInt8)], bars: Int)
        if let bars = exactBars {
            prepared = (events, max(1, bars))
        } else {
            prepared = quantizeAndPolishBeat(events: events, bpm: bpm, isBeatbox: false)
        }
        guard !prepared.events.isEmpty else { return false }

        let sampleRate = 44100.0
        let beatSec = 60.0 / Double(max(60, min(180, bpm)))
        let barSec = beatSec * 4.0
        let totalSec = Double(prepared.bars) * barSec
        let totalFrames = Int(totalSec * sampleRate)
        guard totalFrames > 0 else { return false }

        var left = [Float](repeating: 0, count: totalFrames)
        var right = [Float](repeating: 0, count: totalFrames)
        var rng: UInt64 = 0x9E37_79B9_7F4A_7C15

        for ev in prepared.events {
            let startFrame = max(0, Int(ev.time * sampleRate))
            let vel = Float(max(42, Int(ev.velocity))) / 127.0
            let voice = ev.pad % 8
            let dur: Double = (voice == 2) ? 0.075 : (voice == 3 ? 0.30 : 0.34)
            let frames = min(totalFrames - startFrame, Int(dur * sampleRate))
            guard frames > 16 else { continue }

            // Subtle stereo width (hats slightly right, snare centered, kick dead center, toms panned)
            let panL: Float
            let panR: Float
            switch voice {
            case 2, 3: panL = 0.88; panR = 1.05
            case 4:    panL = 1.04; panR = 0.92
            case 5:    panL = 1.06; panR = 0.86
            case 6:    panL = 0.86; panR = 1.06
            default:   panL = 1.0;  panR = 1.0
            }

            var prevNoise: Float = 0
            var phase: Double = 0
            for i in 0..<frames {
                let t = Double(i) / sampleRate
                rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
                let noise = Float(Int64(bitPattern: rng) >> 40) / Float(1 << 23)
                let hpNoise = noise - prevNoise * 0.82
                prevNoise = noise

                let s: Float
                switch voice {
                case 0: // Punchy layered studio Kick (sub sweep + beater click)
                    let freq = 48.0 + 135.0 * exp(-t * 42.0)
                    phase += 2.0 * .pi * freq / sampleRate
                    let sub = Float(sin(phase) * exp(-t * 8.2)) * 0.92
                    let click = Float(sin(2.0 * .pi * 1600.0 * t) * exp(-t * 180.0)) * 0.28
                    s = tanh((sub + click) * 1.25)
                case 1: // Crisp layered studio Snare (warm body + snare wire snap)
                    let bodyFreq = 185.0 + 45.0 * exp(-t * 50.0)
                    phase += 2.0 * .pi * bodyFreq / sampleRate
                    let body = Float(sin(phase) * exp(-t * 19.0)) * 0.52
                    let wires = hpNoise * Float(exp(-t * 14.5)) * 0.68
                    let crack = noise * Float(exp(-t * 95.0)) * 0.30
                    s = tanh((body + wires + crack) * 1.15)
                case 2: // Tight Closed Hi-Hat (high-passed metallic shimmer)
                    let metal = Float(sin(2.0 * .pi * 6800.0 * t) * 0.18 + sin(2.0 * .pi * 9400.0 * t) * 0.14)
                    s = (hpNoise * 0.85 + metal) * Float(exp(-t * 62.0)) * 0.44
                case 3: // Open Hi-Hat
                    let metal = Float(sin(2.0 * .pi * 6400.0 * t) * 0.16 + sin(2.0 * .pi * 8900.0 * t) * 0.12)
                    s = (hpNoise * 0.85 + metal) * Float(exp(-t * 9.5)) * 0.40
                case 4: // Layered Studio Handclap (3 micro-bursts + tail)
                    let burst: Double
                    if t < 0.011 { burst = 0.9 }
                    else if t < 0.022 { burst = 1.0 }
                    else if t < 0.032 { burst = 0.95 }
                    else { burst = exp(-(t - 0.032) * 16.0) * 0.75 }
                    s = hpNoise * Float(burst) * 0.62
                default: // Resonant Toms / Perc
                    let base = 92.0 + Double(voice - 5) * 44.0
                    let freq = base + 65.0 * exp(-t * 28.0)
                    phase += 2.0 * .pi * freq / sampleRate
                    s = Float(sin(phase) * exp(-t * 10.5)) * 0.74
                }
                left[startFrame + i] += s * vel * panL
                right[startFrame + i] += s * vel * panR
            }
        }

        normalizeStereo(left: &left, right: &right, targetPeak: 0.86)
        return writeStereoWAV(left: left, right: right, sampleRate: sampleRate, to: url)
    }

    /// Trims leading silence from a recorded guitar take, peak-normalizes it, and saves as stereo WAV.
    @discardableResult
    public static func saveTrimmedGuitarHook(samples: [Float], sampleRate: Double, bpm: Int, to url: URL) -> Bool {
        guard !samples.isEmpty, sampleRate > 8000 else { return false }
        let threshold: Float = 0.012
        var startIdx = 0
        while startIdx < samples.count && abs(samples[startIdx]) < threshold {
            startIdx += 1
        }
        // Keep 15 ms pre-roll so the first pluck transient isn't clipped
        startIdx = max(0, startIdx - Int(sampleRate * 0.015))
        var trimmed = Array(samples[startIdx...])
        guard trimmed.count >= 2048 else { return false }

        // Trim trailing silence too so we measure the actual played riff length accurately
        var endIdx = trimmed.count - 1
        while endIdx > 2048 && abs(trimmed[endIdx]) < threshold * 0.6 {
            endIdx -= 1
        }
        trimmed = Array(trimmed[0...min(trimmed.count - 1, endIdx + Int(sampleRate * 0.08))])

        // Snap cleanly to a musical bar count (1, 2, or 4 bars) without leaving dead-air bars
        let beatSec = 60.0 / Double(max(60, min(180, bpm)))
        let barSec = beatSec * 4.0
        let rawSec = Double(trimmed.count) / sampleRate
        let bars: Int
        if rawSec <= barSec * 1.35 {
            bars = 1
        } else if rawSec <= barSec * 2.60 {
            bars = 2
        } else {
            bars = 4
        }
        let targetFrames = Int(Double(bars) * barSec * sampleRate)
        if trimmed.count < targetFrames {
            trimmed.append(contentsOf: [Float](repeating: 0, count: targetFrames - trimmed.count))
        } else if trimmed.count > targetFrames {
            trimmed = Array(trimmed.prefix(targetFrames))
            // Smooth 20 ms tail fade so the loop boundary never clicks
            let fadeLen = min(Int(sampleRate * 0.02), trimmed.count / 4)
            for i in 0..<fadeLen {
                let g = Float(fadeLen - 1 - i) / Float(max(1, fadeLen))
                trimmed[trimmed.count - fadeLen + i] *= g
            }
        }
        var left = trimmed
        var right = trimmed
        normalizeStereo(left: &left, right: &right, targetPeak: 0.82)
        return writeStereoWAV(left: left, right: right, sampleRate: sampleRate, to: url)
    }

    /// Seamlessly tiles a recorded hook WAV up to `targetDuration` seconds (with 8 ms crossfades)
    /// so the actual recorded hook plays cleanly across the generated song in `2 Stems`.
    @discardableResult
    public static func renderLoopedHook(sourceURL: URL, targetDuration: Double, to destinationURL: URL) -> Bool {
        guard targetDuration > 1.0,
              let file = try? AVAudioFile(forReading: sourceURL) else { return false }
        let format = file.processingFormat
        let sr = format.sampleRate
        let srcFrames = Int(file.length)
        guard srcFrames > 512,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(srcFrames)),
              (try? file.read(into: buf)) != nil,
              let chData = buf.floatChannelData else { return false }

        let n = Int(buf.frameLength)
        let chCount = Int(format.channelCount)
        var srcL = [Float](repeating: 0, count: n)
        var srcR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            srcL[i] = chData[0][i]
            srcR[i] = chCount > 1 ? chData[1][i] : chData[0][i]
        }

        let targetFrames = max(n, Int(targetDuration * sr))
        var outL = [Float](repeating: 0, count: targetFrames)
        var outR = [Float](repeating: 0, count: targetFrames)
        let fade = min(Int(sr * 0.008), n / 8)

        var pos = 0
        while pos < targetFrames {
            let copyCount = min(n, targetFrames - pos)
            for i in 0..<copyCount {
                var gain: Float = 1.0
                if i < fade { gain = Float(i) / Float(max(1, fade)) }
                if i >= n - fade { gain = min(gain, Float(n - 1 - i) / Float(max(1, fade))) }
                outL[pos + i] = srcL[i] * gain
                outR[pos + i] = srcR[i] * gain
            }
            pos += n
        }
        return writeStereoWAV(left: outL, right: outR, sampleRate: sr, to: destinationURL)
    }

    private static func normalizeStereo(left: inout [Float], right: inout [Float], targetPeak: Float) {
        var peak: Float = 0
        for s in left { peak = max(peak, abs(s)) }
        for s in right { peak = max(peak, abs(s)) }
        guard peak > 0.0001 else { return }
        let scale = min(4.0, targetPeak / peak)
        for i in 0..<left.count {
            left[i] = max(-0.98, min(0.98, left[i] * scale))
            right[i] = max(-0.98, min(0.98, right[i] * scale))
        }
    }

    private static func writeStereoWAV(left: [Float], right: [Float], sampleRate: Double, to url: URL) -> Bool {
        guard left.count == right.count, !left.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)),
              let ch = buffer.floatChannelData else { return false }
        buffer.frameLength = AVAudioFrameCount(left.count)
        for i in 0..<left.count {
            ch[0][i] = left[i]
            ch[1][i] = right[i]
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            let outFile = try AVAudioFile(forWriting: url, settings: format.settings)
            try outFile.write(from: buffer)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Helpers

    public static func noteName(_ midi: UInt8) -> String {
        let pc = Int(midi) % 12
        let octave = Int(midi) / 12 - 1
        return "\(pitchNames[pc])\(octave)"
    }

    public static func identifyChord(notes: [UInt8]) -> String? {
        let pcs = Array(Set(notes.map { Int($0) % 12 })).sorted()
        guard pcs.count >= 3 else { return nil }

        let templates: [(String, Set<Int>)] = [
            ("", [0, 4, 7]),
            ("m", [0, 3, 7]),
            ("maj7", [0, 4, 7, 11]),
            ("m7", [0, 3, 7, 10]),
            ("7", [0, 4, 7, 10]),
            ("sus4", [0, 5, 7]),
            ("sus2", [0, 2, 7]),
            ("dim", [0, 3, 6]),
        ]

        let bassPC = Int(notes.min() ?? 60) % 12
        var bestName: String?
        var bestScore = -1

        for root in pcs {
            let intervals = Set(pcs.map { ($0 - root + 12) % 12 })
            for (suffix, template) in templates {
                if template.isSubset(of: intervals) {
                    var score = template.count * 10 - (intervals.count - template.count) * 3
                    if root == bassPC { score += 4 }
                    if score > bestScore {
                        bestScore = score
                        bestName = "\(pitchNames[root])\(suffix)"
                    }
                }
            }
        }
        return bestName
    }

    public static func detectKey(from notes: [UInt8]) -> MusicalKey? {
        guard !notes.isEmpty else { return nil }
        var counts = [Int](repeating: 0, count: 12)
        for n in notes { counts[Int(n) % 12] += 1 }
        let firstPC = Int(notes.first!) % 12
        let lastPC = Int(notes.last!) % 12

        let majorIntervals: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
        let minorIntervals: Set<Int> = [0, 2, 3, 5, 7, 8, 10]

        var bestKey = MusicalKey(root: 0, scale: .major)
        var bestScore = Int.min

        for root in 0..<12 {
            for (scale, intervals) in [(ScaleKind.major, majorIntervals), (ScaleKind.minor, minorIntervals)] {
                var score = 0
                for pc in 0..<12 {
                    let rel = (pc - root + 12) % 12
                    if intervals.contains(rel) {
                        score += counts[pc] * (rel == 0 ? 4 : (rel == 7 ? 3 : 2))
                    } else {
                        score -= counts[pc] * 3
                    }
                }
                if firstPC == root { score += 3 }
                if lastPC == root { score += 3 }
                if score > bestScore {
                    bestScore = score
                    bestKey = MusicalKey(root: root, scale: scale)
                }
            }
        }
        return bestKey
    }

    private static func estimateBPM(from times: [Double], fallback: Int) -> Int {
        guard times.count >= 3 else { return min(max(fallback, 60), 180) }
        var diffs: [Double] = []
        for i in 1..<times.count {
            let dt = times[i] - times[i - 1]
            if dt >= 0.14 && dt <= 1.6 {
                diffs.append(dt)
            }
        }
        guard !diffs.isEmpty else { return min(max(fallback, 60), 180) }
        diffs.sort()
        let median = diffs[diffs.count / 2]
        var bpm = 60.0 / median
        while bpm < 72 { bpm *= 2 }
        while bpm > 152 { bpm /= 2 }
        return min(max(Int(bpm.rounded()), 60), 180)
    }

    private static func drumName(forPad pad: Int) -> String {
        let names = ["Kick", "Snare", "Closed Hat", "Open Hat", "Clap", "Low Tom", "Mid Tom", "High Tom",
                     "Rim", "Crash", "Ride", "Cowbell", "Shaker", "Perc 1", "Perc 2", "FX"]
        if pad >= 0 && pad < names.count {
            return names[pad]
        }
        return "Pad \(pad + 1)"
    }
}

/// Live recorder & preview player for capturing a short Piano, Drum, or Guitar hook on the Create screen.
public final class HookRecorder: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public var selectedInstrument: HookInstrument = .piano
    @Published public private(set) var isRecording = false
    @Published public private(set) var isPreviewing = false
    @Published public private(set) var elapsedSeconds: Double = 0
    @Published public private(set) var capturedCount: Int = 0
    @Published public private(set) var inputLevel: Float = 0
    @Published public private(set) var error: String?

    private var startDate: Date?
    private var timer: Timer?
    private var pianoEvents: [(time: Double, note: UInt8, velocity: UInt8)] = []
    private var drumEvents: [(time: Double, pad: Int, velocity: UInt8)] = []

    private weak var activeBridge: BridgeController?
    private var previousDrumMode = false
    private var completion: ((RecordedHook) -> Void)?
    private var fallbackBPM = 100

    private let meter = MicMeter()
    private var guitarFileURL: URL?
    private var previewPlayer: AVAudioPlayer?

    public override init() {
        super.init()
    }

    public func togglePreview(url: URL?) {
        if isPreviewing {
            stopPreview()
            return
        }
        guard let url = url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            player.play()
            previewPlayer = player
            isPreviewing = true
        } catch {
            self.error = "Could not preview hook: \(error.localizedDescription)"
        }
    }

    public func stopPreview() {
        previewPlayer?.stop()
        previewPlayer = nil
        isPreviewing = false
    }

    public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.isPreviewing = false
            self.previewPlayer = nil
        }
    }

    public func startRecording(bridge: BridgeController,
                               hub: AudioHub,
                               fallbackBPM: Int = 100,
                               onRecorded: @escaping (RecordedHook) -> Void) {
        guard !isRecording else { return }
        stopPreview()
        error = nil
        pianoEvents.removeAll()
        drumEvents.removeAll()
        capturedCount = 0
        elapsedSeconds = 0
        inputLevel = 0
        self.activeBridge = bridge
        self.fallbackBPM = fallbackBPM
        self.completion = onRecorded

        switch selectedInstrument {
        case .piano:
            startDate = Date()
            isRecording = true
            bridge.onPianoNoteOn = { [weak self] note, velocity in
                guard let self = self, self.isRecording, let start = self.startDate else { return }
                let t = Date().timeIntervalSince(start)
                self.pianoEvents.append((t, note, velocity))
                self.capturedCount = self.pianoEvents.count
            }
            startTicker()

        case .drums:
            previousDrumMode = bridge.drumMode
            if !bridge.drumMode {
                bridge.setDrumMode(true)
            }
            startDate = Date()
            isRecording = true
            bridge.onHookPadHit = { [weak self] pad, velocity in
                guard let self = self, self.isRecording, let start = self.startDate else { return }
                let t = Date().timeIntervalSince(start)
                self.drumEvents.append((t, pad, velocity))
                self.capturedCount = self.drumEvents.count
            }
            startTicker()

        case .guitar, .beatbox:
            startAudioCapture(deviceID: hub.resolvedInputDeviceID)
        }
    }

    public func stopRecording() {
        guard isRecording else { return }
        timer?.invalidate()
        timer = nil
        isRecording = false
        inputLevel = 0

        switch selectedInstrument {
        case .piano:
            activeBridge?.onPianoNoteOn = nil
            let basic = pianoEvents.map { ($0.time, $0.note) }
            if var hook = HookAnalyzer.analyzePiano(events: basic, fallbackBPM: fallbackBPM) {
                let wavURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("studiobridge-hook-piano-\(UUID().uuidString.prefix(6)).wav")
                if HookAnalyzer.renderPianoHook(events: pianoEvents, bpm: hook.bpm, to: wavURL) {
                    hook.audioURL = wavURL
                }
                completion?(hook)
            } else {
                error = "No piano notes were heard. Play a few notes or chords on your keyboard and try again."
            }

        case .drums:
            activeBridge?.onHookPadHit = nil
            if let bridge = activeBridge, bridge.drumMode != previousDrumMode {
                bridge.setDrumMode(previousDrumMode)
            }
            let basic = drumEvents.map { ($0.time, $0.pad) }
            if var hook = HookAnalyzer.analyzeDrums(events: basic, fallbackBPM: fallbackBPM) {
                let wavURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("studiobridge-hook-drums-\(UUID().uuidString.prefix(6)).wav")
                if HookAnalyzer.renderDrumHook(events: drumEvents, bpm: hook.bpm, to: wavURL) {
                    hook.audioURL = wavURL
                }
                completion?(hook)
            } else {
                error = "No drum hits were heard. Tap a few pads on your Maschine and try again."
            }

        case .guitar, .beatbox:
            _ = meter.stopWriting()
            meter.stop()
            if let url = guitarFileURL {
                analyzeCapturedAudio(at: url, isBeatbox: selectedInstrument == .beatbox)
                try? FileManager.default.removeItem(at: url)
                guitarFileURL = nil
            }
        }
    }

    private func startTicker() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self = self, self.isRecording, let start = self.startDate else { return }
            self.elapsedSeconds = Date().timeIntervalSince(start)
            if self.selectedInstrument == .guitar || self.selectedInstrument == .beatbox {
                let peaks = self.meter.takePeaks()
                self.inputLevel = min(1, max(peaks.left, peaks.right) * 2.5)
            }
            if self.elapsedSeconds >= 16.0 {
                self.stopRecording()
            }
        }
    }

    private func startAudioCapture(deviceID: AudioDeviceID?) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginAudioMeter(deviceID: deviceID)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if granted {
                        self.beginAudioMeter(deviceID: deviceID)
                    } else {
                        self.error = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
        default:
            error = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
        }
    }

    private func beginAudioMeter(deviceID: AudioDeviceID?) {
        do {
            try meter.start(deviceID: deviceID)
            guard let format = meter.format else {
                meter.stop()
                error = "The audio input did not report a format."
                return
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("studiobridge-audio-raw-\(UUID().uuidString.prefix(6)).wav")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            guitarFileURL = url
            meter.startWriting(to: file)
            startDate = Date()
            isRecording = true
            startTicker()
        } catch {
            meter.stop()
            self.error = "Could not start audio capture: \(error.localizedDescription)"
        }
    }

    private func analyzeCapturedAudio(at url: URL, isBeatbox: Bool) {
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let frameCount = AVAudioFrameCount(file.length)
            guard frameCount >= 4096,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                error = isBeatbox
                    ? "Beatbox take was too short. Beatbox a 1–2 bar groove and click Stop."
                    : "Guitar take was too short. Pluck a short riff and click Stop."
                return
            }
            try file.read(into: buffer)
            let n = Int(buffer.frameLength)
            let channels = Int(format.channelCount)
            guard let floatData = buffer.floatChannelData, channels > 0 else {
                error = "Could not read audio samples."
                return
            }
            var mono = [Float](repeating: 0, count: n)
            if channels == 1 {
                for i in 0..<n { mono[i] = floatData[0][i] }
            } else {
                var sumL: Float = 0
                var sumR: Float = 0
                for i in 0..<n {
                    sumL += abs(floatData[0][i])
                    sumR += abs(floatData[1][i])
                }
                let ch = sumR > sumL * 1.4 ? 1 : (sumL > sumR * 1.4 ? 0 : -1)
                if ch >= 0 {
                    for i in 0..<n { mono[i] = floatData[ch][i] }
                } else {
                    for i in 0..<n { mono[i] = 0.5 * (floatData[0][i] + floatData[1][i]) }
                }
            }
            if isBeatbox {
                let wavURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("studiobridge-hook-beatbox-\(UUID().uuidString.prefix(6)).wav")
                if let hook = HookAnalyzer.analyzeBeatbox(samples: mono, sampleRate: format.sampleRate, fallbackBPM: fallbackBPM, wavOutputURL: wavURL) {
                    capturedCount = hook.tokens.count
                    completion?(hook)
                } else {
                    error = "No clear drum hits were heard. Try sharp \"boom – tss – kah – tss\" sounds closer to the mic."
                }
            } else if var hook = HookAnalyzer.analyzeGuitar(samples: mono, sampleRate: format.sampleRate, fallbackBPM: fallbackBPM) {
                let cleanURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("studiobridge-hook-guitar-\(UUID().uuidString.prefix(6)).wav")
                if HookAnalyzer.saveTrimmedGuitarHook(samples: mono, sampleRate: format.sampleRate, bpm: hook.bpm, to: cleanURL) {
                    hook.audioURL = cleanURL
                }
                capturedCount = hook.tokens.count
                completion?(hook)
            } else {
                error = "No clear guitar notes were detected. Pluck a bit stronger on your guitar and try again."
            }
        } catch {
            self.error = "Could not analyze hook audio: \(error.localizedDescription)"
        }
    }
}
