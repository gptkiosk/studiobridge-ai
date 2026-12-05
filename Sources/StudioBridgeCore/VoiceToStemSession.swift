import AVFoundation
import CoreAudio
import Foundation

/// Live state & controller for the Voice-to-Stem workflow:
/// record your voice (beatbox or humming) -> analyze & render to WAV + MIDI -> preview -> add to Mix & save to Documents.
public final class VoiceToStemSession: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public var mode: VoiceStemMode = .beatbox
    @Published public var instrument: MelodicInstrument = .grandPiano
    @Published public var drumKit: Int = 0
    @Published public var quantize: QuantizeGrid = .sixteenth
    @Published public var snapToKey: Bool = true
    @Published public var addChords: Bool = false
    @Published public var octaveShift: Int = 0
    @Published public var loopRepeat: Int = 2
    @Published public var sensitivity: Float = 0.68
    @Published public var micBoost: Float = 1.5

    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var isProcessing: Bool = false
    @Published public private(set) var isPreviewing: Bool = false
    @Published public private(set) var recordingSeconds: Double = 0
    @Published public private(set) var inputLevel: Float = 0
    @Published public private(set) var hasTake: Bool = false
    @Published public private(set) var analysis: VoiceAnalysisResult = VoiceAnalysisResult()
    @Published public private(set) var renderedURL: URL?
    @Published public private(set) var status: String = ""
    @Published public private(set) var error: String?

    /// Called after a stem is saved into `~/Documents/studiobridge-ai/stems/` so Local Library refreshes.
    public var onArchiveUpdated: (() -> Void)?

    private let meter = MicMeter()
    private var recordTimer: Timer?
    private var recordStart: Date?
    private var capturedSamples: [Float] = []
    private var capturedSampleRate: Double = 44_100
    private var rawRecordingURL: URL?
    private var previewPlayer: AVAudioPlayer?
    private var renderToken: Int = 0
    private let workQueue = DispatchQueue(label: "StudioBridge.VoiceToStem", qos: .userInitiated)
    private let tempDir: URL

    public override init() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StudioBridge-VoiceToStem", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.tempDir = dir
        super.init()
    }

    deinit {
        stopPreview()
        recordTimer?.invalidate()
        meter.stop()
    }

    // MARK: - Recording Voice

    /// Starts capturing microphone audio from the selected input device (Yamaha MG10XU or Mac mic).
    public func startRecording(inputDeviceID: AudioDeviceID?) {
        guard !isRecording else { return }
        stopPreview()
        error = nil
        status = ""

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginCapture(inputDeviceID: inputDeviceID)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if granted {
                        self.beginCapture(inputDeviceID: inputDeviceID)
                    } else {
                        self.error = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
        default:
            error = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
        }
    }

    private func beginCapture(inputDeviceID: AudioDeviceID?) {
        do {
            try meter.start(deviceID: inputDeviceID)
            guard let format = meter.format else {
                meter.stop()
                error = "The microphone input did not report an audio format."
                return
            }
            let url = tempDir.appendingPathComponent("voice-take-\(UUID().uuidString.prefix(6)).wav")
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            rawRecordingURL = url
            meter.startWriting(to: file)
            isRecording = true
            recordingSeconds = 0
            recordStart = Date()
            status = mode == .beatbox
                ? "Listening… beatbox a groove (\"boom – tss – kah – tss\"), then click Stop."
                : "Listening… hum or sing your melody, then click Stop."

            recordTimer?.invalidate()
            recordTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                let peaks = self.meter.takePeaks()
                self.inputLevel = min(1, max(peaks.left, peaks.right) * self.micBoost)
                if let start = self.recordStart {
                    self.recordingSeconds = Date().timeIntervalSince(start)
                }
            }
        } catch {
            meter.stop()
            self.error = "Could not start the microphone: \(error.localizedDescription)"
        }
    }

    /// Stops recording and analyzes + renders the captured voice into a playable stem.
    public func stopRecording(bpm: Int, key: MusicalKey) {
        guard isRecording else { return }
        recordTimer?.invalidate()
        recordTimer = nil
        _ = meter.stopWriting()
        meter.stop()
        isRecording = false
        inputLevel = 0

        guard let url = rawRecordingURL else {
            error = "No recording was captured."
            return
        }
        loadAndAnalyze(file: url, bpm: bpm, key: key)
    }

    /// Loads an existing audio file (e.g. a voice memo) as the source voice clip.
    public func importVoiceFile(_ url: URL, bpm: Int, key: MusicalKey) {
        stopPreview()
        error = nil
        loadAndAnalyze(file: url, bpm: bpm, key: key)
    }

    private func loadAndAnalyze(file url: URL, bpm: Int, key: MusicalKey) {
        isProcessing = true
        status = "Analyzing your voice…"
        workQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let loaded = try VoiceToStem.loadMonoSamples(from: url)
                DispatchQueue.main.async {
                    self.capturedSamples = loaded.samples
                    self.capturedSampleRate = loaded.sampleRate
                    self.hasTake = true
                    self.reRender(bpm: bpm, key: key)
                }
            } catch {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    self.status = ""
                    self.error = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Instant Re-Analysis & Re-Rendering

    /// Re-analyzes and re-renders the current voice take whenever the user changes mode,
    /// instrument, drum kit, quantize grid, key snapping, chords, octave, or loop repeat.
    public func reRender(bpm: Int, key: MusicalKey) {
        guard hasTake, !capturedSamples.isEmpty else { return }
        stopPreview()
        renderToken += 1
        let token = renderToken
        let samples = capturedSamples
        let sampleRate = capturedSampleRate
        let currentMode = mode
        let currentInstrument = instrument
        let currentKit = drumKit
        let currentQuantize = quantize
        let currentSnap = snapToKey
        let currentChords = addChords
        let currentOctave = octaveShift
        let currentLoop = max(1, loopRepeat)
        let currentSensitivity = sensitivity
        let currentBoost = micBoost
        let outURL = tempDir.appendingPathComponent("preview-\(token).wav")

        isProcessing = true
        error = nil
        status = currentMode == .beatbox ? "Building drum stem…" : "Building \(currentInstrument.title.lowercased()) stem…"

        workQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let barLen = DeckMath.barDuration(bpm: max(bpm, 40))
                if currentMode == .beatbox {
                    let result = VoiceToStem.analyzeBeatbox(
                        samples: samples,
                        sampleRate: sampleRate,
                        bpm: bpm,
                        quantize: currentQuantize,
                        sensitivity: currentSensitivity,
                        micBoost: currentBoost
                    )
                    guard !result.drumHits.isEmpty else {
                        throw ServiceError("No drum hits were detected. Try raising Mic Boost or Hit Sensitivity.")
                    }
                    let looped = VoiceToStem.loopDrums(result.drumHits, barCount: result.bars, bpm: bpm, times: currentLoop)
                    let exactDur = Double(result.bars * currentLoop) * barLen
                    try DrumKit.render(looped, to: outURL, kit: currentKit, exactDuration: exactDur)
                    let summary = Self.drumSummary(hits: result.drumHits, bars: result.bars, repeatCount: currentLoop)
                    DispatchQueue.main.async {
                        guard self.renderToken == token else { return }
                        self.analysis = result
                        self.renderedURL = outURL
                        self.isProcessing = false
                        self.status = summary
                    }
                } else {
                    let result = VoiceToStem.analyzeMelody(
                        samples: samples,
                        sampleRate: sampleRate,
                        bpm: bpm,
                        key: key,
                        snapToKey: currentSnap,
                        quantize: currentQuantize,
                        octaveShift: currentOctave,
                        addChords: currentChords,
                        micBoost: currentBoost
                    )
                    guard !result.melodyNotes.isEmpty else {
                        throw ServiceError("No clear melody notes were detected. Try humming a little louder or raising Mic Boost.")
                    }
                    let loopedNotes = VoiceToStem.loopMelody(result.melodyNotes, barCount: result.bars, bpm: bpm, times: currentLoop)
                    let loopedChords = VoiceToStem.loopMelody(result.chordNotes, barCount: result.bars, bpm: bpm, times: currentLoop)
                    let exactDur = Double(result.bars * currentLoop) * barLen
                    try VoiceToStem.renderMelody(notes: loopedNotes, chords: loopedChords, instrument: currentInstrument, to: outURL, exactDuration: exactDur)
                    let summary = Self.melodySummary(notes: result.melodyNotes, key: key, snap: currentSnap, chords: !result.chordNotes.isEmpty, bars: result.bars, repeatCount: currentLoop)
                    DispatchQueue.main.async {
                        guard self.renderToken == token else { return }
                        self.analysis = result
                        self.renderedURL = outURL
                        self.isProcessing = false
                        self.status = summary
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.renderToken == token else { return }
                    self.isProcessing = false
                    self.renderedURL = nil
                    self.status = ""
                    self.error = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Interactive Drum Hit Editing

    /// Cycles a detected drum hit to the next drum sound (Kick -> Snare -> Closed Hat -> Open Hat -> Clap -> Tom)
    /// and re-renders the loop immediately without re-recording.
    public func cycleDrumHit(at index: Int, bpm: Int) {
        guard mode == .beatbox, index >= 0, index < analysis.drumHits.count else { return }
        let nextPad = VoiceToStem.nextBeatboxPad(after: analysis.drumHits[index].pad)
        setDrumHitPad(at: index, pad: nextPad, bpm: bpm)
    }

    /// Reassigns a detected drum hit to a specific drum pad and re-renders the loop.
    public func setDrumHitPad(at index: Int, pad: Int, bpm: Int) {
        guard mode == .beatbox, index >= 0, index < analysis.drumHits.count else { return }
        var updated = analysis
        updated.drumHits[index].pad = pad
        analysis = updated
        renderEditedDrums(bpm: bpm)
    }

    /// Removes an unwanted detected hit (e.g. an accidental breath or mic bump) and re-renders.
    public func removeDrumHit(at index: Int, bpm: Int) {
        guard mode == .beatbox, index >= 0, index < analysis.drumHits.count else { return }
        var updated = analysis
        updated.drumHits.remove(at: index)
        analysis = updated
        renderEditedDrums(bpm: bpm)
    }

    private func renderEditedDrums(bpm: Int) {
        stopPreview()
        guard !analysis.drumHits.isEmpty else {
            renderedURL = nil
            status = "No hits left — record a new take or raise sensitivity."
            return
        }
        renderToken += 1
        let token = renderToken
        let hits = analysis.drumHits
        let bars = analysis.bars
        let currentLoop = max(1, loopRepeat)
        let currentKit = drumKit
        let outURL = tempDir.appendingPathComponent("preview-\(token).wav")
        isProcessing = true

        workQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let barLen = DeckMath.barDuration(bpm: max(bpm, 40))
                let looped = VoiceToStem.loopDrums(hits, barCount: bars, bpm: bpm, times: currentLoop)
                let exactDur = Double(bars * currentLoop) * barLen
                try DrumKit.render(looped, to: outURL, kit: currentKit, exactDuration: exactDur)
                let summary = Self.drumSummary(hits: hits, bars: bars, repeatCount: currentLoop)
                DispatchQueue.main.async {
                    guard self.renderToken == token else { return }
                    self.renderedURL = outURL
                    self.isProcessing = false
                    self.status = summary
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.renderToken == token else { return }
                    self.isProcessing = false
                    self.error = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Preview Playback

    public func togglePreview() {
        if isPreviewing {
            stopPreview()
            return
        }
        guard let url = renderedURL else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.numberOfLoops = -1 // Loop until user stops
            player.prepareToPlay()
            player.play()
            previewPlayer = player
            isPreviewing = true
        } catch {
            self.error = "Could not play preview: \(error.localizedDescription)"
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
        }
    }

    // MARK: - Save & Add to Mix + MIDI Export

    /// Saves the rendered WAV (and matching .mid file) into `~/Documents/studiobridge-ai/stems/<song>-voice-<id>/`
    /// and returns the saved WAV URL so the caller can add it non-destructively to the Mix.
    public func saveStem(songName: String, bpm: Int, archiveRoot: URL = StemLibrary.defaultStemsRoot) throws -> URL {
        guard let sourceWAV = renderedURL else {
            throw ServiceError("Record and generate a stem first.")
        }
        let cleanTitle = songName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Voice Idea" : songName
        let folderName = StemLibrary.stemArchiveFolderName(for: "\(cleanTitle) voice")
        let destFolder = archiveRoot.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)

        let stemBaseName: String
        if mode == .beatbox {
            stemBaseName = "Voice Drums (\(DrumKit.kitName(drumKit)))"
        } else {
            stemBaseName = "Voice \(instrument.title)"
        }
        let wavDest = destFolder.appendingPathComponent("\(stemBaseName).wav")
        let midiDest = destFolder.appendingPathComponent("\(stemBaseName).mid")

        if FileManager.default.fileExists(atPath: wavDest.path) {
            try? FileManager.default.removeItem(at: wavDest)
        }
        try FileManager.default.copyItem(at: sourceWAV, to: wavDest)

        // Also save matching MIDI file alongside the WAV for Ableton Live / Yamaha P-125
        try? writeCurrentMIDI(to: midiDest, bpm: bpm)

        onArchiveUpdated?()
        return wavDest
    }

    /// Exports the current detected drum beat or melody as a Standard MIDI File (.mid).
    public func writeCurrentMIDI(to url: URL, bpm: Int) throws {
        let repeatCount = max(1, loopRepeat)
        if mode == .beatbox {
            let looped = VoiceToStem.loopDrums(analysis.drumHits, barCount: analysis.bars, bpm: bpm, times: repeatCount)
            try VoiceToStem.writeMIDI(drumHits: looped, bpm: bpm, to: url)
        } else {
            let loopedNotes = VoiceToStem.loopMelody(analysis.melodyNotes, barCount: analysis.bars, bpm: bpm, times: repeatCount)
            let loopedChords = VoiceToStem.loopMelody(analysis.chordNotes, barCount: analysis.bars, bpm: bpm, times: repeatCount)
            try VoiceToStem.writeMIDI(melodyNotes: loopedNotes + loopedChords, instrument: instrument, bpm: bpm, to: url)
        }
    }

    /// Suggested Mix slot: Rhythm / drums (1) for beatbox, Backing (0) for melody.
    public var defaultMixSlot: Int {
        return mode == .beatbox ? 1 : 0
    }

    public func resetTake() {
        stopPreview()
        capturedSamples = []
        hasTake = false
        analysis = VoiceAnalysisResult()
        renderedURL = nil
        status = ""
        error = nil
        recordingSeconds = 0
    }

    /// Populates a sample detected groove for headless documentation screenshots without touching the microphone.
    public func loadDemoState(mode: VoiceStemMode, analysis: VoiceAnalysisResult, status: String) {
        self.mode = mode
        self.analysis = analysis
        self.hasTake = true
        self.status = status
    }

    // MARK: - Human-Readable Summaries

    private static func drumSummary(hits: [DrumHit], bars: Int, repeatCount: Int) -> String {
        let kicks = hits.filter { $0.pad == 0 }.count
        let snares = hits.filter { $0.pad == 1 }.count
        let hats = hits.filter { $0.pad == 2 || $0.pad == 3 }.count
        let claps = hits.filter { $0.pad == 8 }.count
        let toms = hits.filter { $0.pad == 5 }.count
        var parts: [String] = []
        if kicks > 0 { parts.append("\(kicks) kick") }
        if snares > 0 { parts.append("\(snares) snare") }
        if hats > 0 { parts.append("\(hats) hat") }
        if claps > 0 { parts.append("\(claps) clap") }
        if toms > 0 { parts.append("\(toms) tom") }
        let breakdown = parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
        let totalBars = bars * repeatCount
        let barLabel = totalBars == 1 ? "1 bar" : "\(totalBars) bars"
        return "\(hits.count) hits\(breakdown) · \(barLabel)"
    }

    private static func melodySummary(notes: [MelodyNote], key: MusicalKey, snap: Bool, chords: Bool, bars: Int, repeatCount: Int) -> String {
        let totalBars = bars * repeatCount
        let barLabel = totalBars == 1 ? "1 bar" : "\(totalBars) bars"
        let keyLabel = snap ? "in \(key.title)" : "chromatic"
        let chordLabel = chords ? " + chords" : ""
        return "\(notes.count) notes \(keyLabel)\(chordLabel) · \(barLabel)"
    }
}
