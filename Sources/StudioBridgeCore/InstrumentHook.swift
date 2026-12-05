import AVFoundation
import Combine
import CoreAudio
import Foundation

/// Instrument source for recording a musical hook hint on the Create screen.
public enum HookInstrument: String, CaseIterable, Identifiable, Codable {
    case piano
    case drums
    case guitar

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .piano: return "Piano"
        case .drums: return "Drums"
        case .guitar: return "Guitar"
        }
    }

    public var icon: String {
        switch self {
        case .piano: return "pianokeys"
        case .drums: return "circle.grid.3x3.fill"
        case .guitar: return "guitars"
        }
    }

    public var promptHint: String {
        switch self {
        case .piano: return "Play a short riff or chord progression on your Yamaha P-125, then click Stop."
        case .drums: return "Tap a beat on your Maschine pads, then click Stop."
        case .guitar: return "Play a short riff on your guitar (Yamaha mixer Port 3 / mic), then click Stop."
        }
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

    public init(instrument: HookInstrument, bpm: Int, key: MusicalKey?, tokens: [String],
                durationSeconds: Double, summary: String, promptDescription: String) {
        self.instrument = instrument
        self.bpm = bpm
        self.key = key
        self.tokens = tokens
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.promptDescription = promptDescription
    }
}

/// Pure musical analysis for recorded Piano MIDI, Drum Pad MIDI, and Guitar Audio hooks.
public enum HookAnalyzer {
    private static let pitchNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

    // MARK: - Piano Hook Analysis

    public static func analyzePiano(events: [(time: Double, note: UInt8)], fallbackBPM: Int = 100) -> RecordedHook? {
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

        let duration = max(0.5, (sorted.last!.time - sorted.first!.time) + 0.5)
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
            promptDescription: prompt
        )
    }

    // MARK: - Drum Hook Analysis

    public static func analyzeDrums(events: [(time: Double, pad: Int)],
                                    fallbackBPM: Int = 100) -> RecordedHook? {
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
            promptDescription: prompt
        )
    }

    // MARK: - Guitar Audio Hook Analysis

    public static func analyzeGuitar(samples: [Float], sampleRate: Double, fallbackBPM: Int = 100) -> RecordedHook? {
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
                        // Avoid duplicating identical consecutive note unless separated by silence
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
            promptDescription: prompt
        )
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

        // Prefer the lowest played note as the chord root when it matches cleanly.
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

/// Live recorder for capturing a short Piano, Drum, or Guitar hook on the Create screen.
public final class HookRecorder: ObservableObject {
    @Published public var selectedInstrument: HookInstrument = .piano
    @Published public private(set) var isRecording = false
    @Published public private(set) var elapsedSeconds: Double = 0
    @Published public private(set) var capturedCount: Int = 0
    @Published public private(set) var inputLevel: Float = 0
    @Published public private(set) var error: String?

    private var startDate: Date?
    private var timer: Timer?
    private var pianoEvents: [(time: Double, note: UInt8)] = []
    private var drumEvents: [(time: Double, pad: Int)] = []

    private weak var activeBridge: BridgeController?
    private var previousDrumMode = false
    private var completion: ((RecordedHook) -> Void)?
    private var fallbackBPM = 100

    private let meter = MicMeter()
    private var guitarFileURL: URL?

    public init() {}

    public func startRecording(bridge: BridgeController,
                               hub: AudioHub,
                               fallbackBPM: Int = 100,
                               onRecorded: @escaping (RecordedHook) -> Void) {
        guard !isRecording else { return }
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
            bridge.onPianoNoteOn = { [weak self] note, _ in
                guard let self = self, self.isRecording, let start = self.startDate else { return }
                let t = Date().timeIntervalSince(start)
                self.pianoEvents.append((t, note))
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
            bridge.onHookPadHit = { [weak self] pad, _ in
                guard let self = self, self.isRecording, let start = self.startDate else { return }
                let t = Date().timeIntervalSince(start)
                self.drumEvents.append((t, pad))
                self.capturedCount = self.drumEvents.count
            }
            startTicker()

        case .guitar:
            startGuitarCapture(deviceID: hub.resolvedInputDeviceID)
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
            if let hook = HookAnalyzer.analyzePiano(events: pianoEvents, fallbackBPM: fallbackBPM) {
                completion?(hook)
            } else {
                error = "No piano notes were heard. Play a few notes or chords on your keyboard and try again."
            }

        case .drums:
            activeBridge?.onHookPadHit = nil
            if let bridge = activeBridge, bridge.drumMode != previousDrumMode {
                bridge.setDrumMode(previousDrumMode)
            }
            if let hook = HookAnalyzer.analyzeDrums(events: drumEvents, fallbackBPM: fallbackBPM) {
                completion?(hook)
            } else {
                error = "No drum hits were heard. Tap a few pads on your Maschine and try again."
            }

        case .guitar:
            _ = meter.stopWriting()
            meter.stop()
            if let url = guitarFileURL {
                analyzeGuitarFile(at: url)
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
            if self.selectedInstrument == .guitar {
                let peaks = self.meter.takePeaks()
                self.inputLevel = min(1, max(peaks.left, peaks.right) * 2.5)
            }
            if self.elapsedSeconds >= 16.0 {
                self.stopRecording()
            }
        }
    }

    private func startGuitarCapture(deviceID: AudioDeviceID?) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginGuitarMeter(deviceID: deviceID)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if granted {
                        self.beginGuitarMeter(deviceID: deviceID)
                    } else {
                        self.error = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
        default:
            error = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
        }
    }

    private func beginGuitarMeter(deviceID: AudioDeviceID?) {
        do {
            try meter.start(deviceID: deviceID)
            guard let format = meter.format else {
                meter.stop()
                error = "The guitar/mixer audio input did not report a format."
                return
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("studiobridge-guitar-hook-\(UUID().uuidString.prefix(6)).wav")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            guitarFileURL = url
            meter.startWriting(to: file)
            startDate = Date()
            isRecording = true
            startTicker()
        } catch {
            meter.stop()
            self.error = "Could not start guitar capture: \(error.localizedDescription)"
        }
    }

    private func analyzeGuitarFile(at url: URL) {
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let frameCount = AVAudioFrameCount(file.length)
            guard frameCount >= 4096,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                error = "Guitar take was too short. Pluck a short riff and click Stop."
                return
            }
            try file.read(into: buffer)
            let n = Int(buffer.frameLength)
            let channels = Int(format.channelCount)
            guard let floatData = buffer.floatChannelData, channels > 0 else {
                error = "Could not read guitar audio samples."
                return
            }
            var mono = [Float](repeating: 0, count: n)
            if channels == 1 {
                for i in 0..<n { mono[i] = floatData[0][i] }
            } else {
                // Pick the louder channel (Yamaha MG10XU guitar transducer is often on L or R)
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
            if let hook = HookAnalyzer.analyzeGuitar(samples: mono, sampleRate: format.sampleRate, fallbackBPM: fallbackBPM) {
                capturedCount = hook.tokens.count
                completion?(hook)
            } else {
                error = "No clear guitar notes were detected. Pluck a bit stronger on your guitar and try again."
            }
        } catch {
            self.error = "Could not analyze guitar hook: \(error.localizedDescription)"
        }
    }
}
