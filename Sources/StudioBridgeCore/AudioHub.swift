import AVFoundation
import Combine
import CoreAudio

/// Playback position, published on its own so that only the transport redraws as it moves.
public final class PlaybackClock: ObservableObject {
    @Published public fileprivate(set) var position: Double = 0
    @Published public fileprivate(set) var countingIn = false
}

/// A live pitch reading for the guitar & vocal tuner.
public struct TunerReading: Equatable {
    public let noteName: String
    public let pitchClass: String
    public let midiNote: Int
    public let frequency: Double
    /// Deviation from exact pitch in cents (-50...+50).
    public let cents: Int
    public var inTune: Bool { abs(cents) <= 8 }

    public init(noteName: String, pitchClass: String, midiNote: Int, frequency: Double, cents: Int) {
        self.noteName = noteName
        self.pitchClass = pitchClass
        self.midiNote = midiNote
        self.frequency = frequency
        self.cents = cents
    }

    /// Standard 6-string guitar tuning MIDI notes: E2 (40), A2 (45), D3 (50), G3 (55), B3 (59), E4 (64).
    public static let guitarStrings: [(label: String, midi: Int)] = [
        ("E", 40), ("A", 45), ("D", 50), ("G", 55), ("B", 59), ("e", 64),
    ]

    public static func from(frequency: Double) -> TunerReading? {
        guard frequency >= 68, frequency <= 1100 else { return nil }
        let exact = 69.0 + 12.0 * log2(frequency / 440.0)
        let rounded = Int(exact.rounded())
        guard rounded >= 32 && rounded <= 88 else { return nil }
        let cents = Int(((exact - Double(rounded)) * 100.0).rounded())
        let pc = MusicalKey.rootNames[((rounded % 12) + 12) % 12]
        let octave = rounded / 12 - 1
        return TunerReading(
            noteName: "\(pc)\(octave)",
            pitchClass: pc,
            midiNote: rounded,
            frequency: frequency,
            cents: min(max(cents, -50), 50)
        )
    }
}

/// Mic levels and live guitar/vocal tuner, published on their own so only meters redraw.
public final class MicLevels: ObservableObject {
    /// Linear peaks, 1.0 is full scale.
    @Published public fileprivate(set) var left: Float = 0
    @Published public fileprivate(set) var right: Float = 0
    @Published public fileprivate(set) var clipLeft = false
    @Published public fileprivate(set) var clipRight = false
    @Published public fileprivate(set) var tuner: TunerReading?
}

/// One instrument inside a deck row, playable and mutable on its own.
public struct StemLayer: Identifiable, Equatable {
    public let id: Int
    public let name: String
    public let url: URL
    public var muted: Bool
}

/// A part the user recorded or brought in. It plays beside the song's own tracks but does not
/// follow the key shift, because it was performed in the key that was heard.
public struct ExtraTrack: Identifiable, Equatable {
    public let id: Int
    public var name: String
    public var url: URL
    public var volume: Float
    public var muted: Bool
    /// Whether the vocal polish is applied.
    public var polished: Bool
    /// Whether the electric guitar amp/FX chain is applied.
    public var isGuitar: Bool

    public init(id: Int, name: String, url: URL, volume: Float, muted: Bool, polished: Bool, isGuitar: Bool = false) {
        self.id = id
        self.name = name
        self.url = url
        self.volume = volume
        self.muted = muted
        self.polished = polished
        self.isGuitar = isGuitar
    }
}

/// What a finished recording pass hands back.
public struct RecordedTake: Equatable {
    /// The audio that was captured; nil for a pass played on the drum pads.
    public let url: URL?
    public let fileStart: Double
    public let start: Double
    public let end: Double
    /// The pad hits of a drum pass.
    public let hits: [DrumHit]
}

/// The karaoke deck: three audio stems and a metronome that start on the same sample, a key
/// shifter, and a level meter for the mixer's inputs.
///
/// Everything here is called on the main thread. The audio engine only starts when playback is
/// first requested, so an idle app holds no audio device and uses no CPU.
public final class AudioHub: ObservableObject {
    public static let audioSlots = 3
    public static let metronomeSlot = StemKind.metronome.rawValue

    public let clock = PlaybackClock()
    public let levels = MicLevels()

    @Published public private(set) var stems: [StemState]
    /// The file loaded in each of the three audio slots.
    @Published public private(set) var files: [URL?] = [nil, nil, nil]
    /// Separate instruments inside each audio row, when a song has been split that finely. A row
    /// with layers plays them in place of its single mixed file, so each can be switched off.
    @Published public private(set) var layers: [[StemLayer]] = [[], [], []]
    @Published public private(set) var mode: KaraokeMode = .full
    @Published public private(set) var pitch: Int
    @Published public private(set) var bpm: Int
    @Published public private(set) var countIn: Bool
    @Published public private(set) var currentDrumKit: Int = 0
    @Published public private(set) var customPadSamples: [Int: URL] = [:]
    @Published public private(set) var guitarTone: GuitarTonePreset = .acoustic
    @Published public private(set) var guitarMonitorOn: Bool = false
    @Published public private(set) var liveVoiceFXOn: Bool = false
    @Published public private(set) var liveVoiceTune: VocalTuneStyle = .pop

    /// Supplies the song's base musical key so Live Voice FX tunes to the active (shifted) karaoke key.
    public var songKeyProvider: () -> MusicalKey = { MusicalKey() }
    @Published public private(set) var isPlaying = false
    /// Length of the longest loaded file, in seconds.
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var devices: [AudioDevice] = []
    @Published public private(set) var outputChoice: String
    @Published public private(set) var inputChoice: String
    @Published public private(set) var meterOn = false
    /// The user's own parts, playing alongside the song.
    @Published public private(set) var extras: [ExtraTrack] = []
    @Published public private(set) var polish = VocalPolish()
    @Published public private(set) var isRecording = false
    /// A problem worth showing to the user; nil when there is none.
    @Published public var message: String?

    /// Called after the vocal mode has changed.
    public var onModeChanged: ((KaraokeMode) -> Void)?

    /// Called on the main thread when a recording pass ends, however it ended.
    public var onRecordingFinished: ((RecordedTake) -> Void)?

    /// Called shortly after any saved setting changes.
    public var onSettingsChanged: ((DeckSettings) -> Void)?

    private let mixerMatches: [String]
    private let engine = AVAudioEngine()
    private let players: [AVAudioPlayerNode] = (0..<4).map { _ in AVAudioPlayerNode() }
    private let stemMix = AVAudioMixerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let master = AVAudioMixerNode()
    /// Several full-level stems played together add up to more than the output can carry, which
    /// is heard as harsh distortion. The limiter turns the mix down for those moments instead.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    private let clickFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var audioFiles: [AVAudioFile?] = [nil, nil, nil]
    private var layerPlayers: [[AVAudioPlayerNode]] = [[], [], []]
    private var layerFiles: [[AVAudioFile]] = [[], [], []]
    private var extraPlayers: [AVAudioPlayerNode] = []
    private var extraFiles: [AVAudioFile] = []
    private var extraChains: [VocalChain?] = []
    private var extraGuitarChains: [GuitarAmpChain?] = []
    private var liveAmpCaptureEngine: AVAudioEngine?
    private var liveAmpPlayEngine: AVAudioEngine?
    private var liveAmpPlayer: AVAudioPlayerNode?
    private var liveAmpChain: GuitarAmpChain?
    private var liveVoiceCaptureEngine: AVAudioEngine?
    private var liveVoicePlayEngine: AVAudioEngine?
    private var liveVoicePlayer: AVAudioPlayerNode?
    private var liveVoiceTimePitch: AVAudioUnitTimePitch?
    private var liveVoiceChain: VocalChain?
    private var liveVoiceSmoothedCents: Double = 0
    private var liveVoiceBuffer: [Float] = []
    private let liveVoiceLock = NSLock()
    private let drums = AVAudioUnitSampler()
    private var drumsLoaded = false
    private var drumProgram = 0
    private var padSampleBuffers: [Int: AVAudioPCMBuffer] = [:]
    private var padSamplePlayer = AVAudioPlayerNode()
    private var padSamplePlayerAttached = false
    private var recordingDrums = false
    private var drumHits: [DrumHit] = []
    private var recordingURL: URL?
    private var recordingPunch: Double = 0
    private var recordingLatency: Double = 0
    private var graphBuilt = false

    private var startHostTime: UInt64 = 0     // when position `startPosition` is (or was) heard
    private var startPosition: Double = 0
    private var playToken = 0
    private var clockTimer: Timer?

    private let meter = MicMeter()
    private var meterTimer: Timer?
    private var clipLeftUntil = Date.distantPast
    private var clipRightUntil = Date.distantPast
    private var tunerHoldUntil = Date.distantPast
    private var meterTickCount = 0
    private var lastAudibleMode: KaraokeMode = .full
    private var pendingSave: DispatchWorkItem?

    public init(settings: DeckSettings = DeckSettings(), mixerMatches: [String] = ["MG-XU", "MG10XU"]) {
        var clean = settings
        clean.sanitize()
        self.mixerMatches = mixerMatches
        stems = clean.volumes.enumerated().map { index, volume in
            StemState(volume: volume, muted: index == AudioHub.metronomeSlot ? !clean.metronomeOn : false, solo: false)
        }
        pitch = clean.pitch
        bpm = clean.bpm
        countIn = clean.countIn
        outputChoice = clean.outputDevice
        inputChoice = clean.inputDevice

        devices = AudioDevices.all()
        AudioDevices.observeChanges { [weak self] in
            self?.devices = AudioDevices.all()
        }
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // The output device changed or went away; the engine has stopped itself.
            self?.pause()
        }

        for (slot, path) in clean.stemPaths.enumerated() where !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) { load(url, into: slot, announce: false) }
        }
        if clean.meterOn { setMeter(on: true) }
    }

    public var settings: DeckSettings {
        var result = DeckSettings()
        result.stemPaths = files.map { $0?.path ?? "" }
        result.volumes = stems.map { $0.volume }
        result.metronomeOn = !stems[AudioHub.metronomeSlot].muted
        result.bpm = bpm
        result.countIn = countIn
        result.pitch = pitch
        result.meterOn = meterOn
        result.outputDevice = outputChoice
        result.inputDevice = inputChoice
        return result
    }

    public var resolvedInputDeviceID: AudioDeviceID? {
        return AudioDevices.resolve(chosen: inputChoice, mixerMatches: mixerMatches, input: true, in: devices)?.id
            ?? AudioDevices.defaultID(input: true)
    }

    /// True when the user's USB mixer (e.g. Yamaha MG10XU) is connected as an audio input.
    public var mixerConnected: Bool {
        return AudioDevices.resolve(chosen: inputChoice, mixerMatches: mixerMatches, input: true, in: devices) != nil
    }

    private func settingsChanged() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.onSettingsChanged?(self.settings)
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: Files

    public func load(_ url: URL, into slot: Int) {
        load(url, into: slot, announce: true)
    }

    private func load(_ url: URL, into slot: Int, announce: Bool) {
        guard slot >= 0 && slot < AudioHub.audioSlots else { return }
        do {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0 else {
                message = "\(url.lastPathComponent) has no audio in it."
                return
            }
            pause()
            removeLayers(slot)
            audioFiles[slot] = file
            files[slot] = url
            if graphBuilt { connect(slot) }
            updateDuration()
            if announce {
                message = nil
                settingsChanged()
            }
        } catch {
            message = "Could not open \(url.lastPathComponent). Use a WAV, AIFF, MP3 or M4A file."
        }
    }

    public func clear(slot: Int) {
        guard slot >= 0 && slot < AudioHub.audioSlots, files[slot] != nil else { return }
        pause()
        removeLayers(slot)
        audioFiles[slot] = nil
        files[slot] = nil
        updateDuration()
        settingsChanged()
    }

    // MARK: Instrument layers

    /// Gives a row its separate instruments. Call after loading the row's mixed file; files that
    /// cannot be opened are left out, and with none the row simply keeps playing its mix.
    public func setLayers(_ urls: [URL], slot: Int) {
        guard slot >= 0 && slot < AudioHub.audioSlots else { return }
        pause()
        removeLayers(slot)
        var made: [StemLayer] = []
        for url in urls {
            guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { continue }
            let player = AVAudioPlayerNode()
            if graphBuilt {
                engine.attach(player)
                engine.connect(player, to: stemMix, format: file.processingFormat)
            }
            layerPlayers[slot].append(player)
            layerFiles[slot].append(file)
            made.append(StemLayer(id: made.count, name: url.deletingPathExtension().lastPathComponent, url: url, muted: false))
        }
        layers[slot] = made
        applyGains()
    }

    public func setLayerMuted(_ muted: Bool, slot: Int, layer: Int) {
        guard layers.indices.contains(slot), layers[slot].indices.contains(layer) else { return }
        layers[slot][layer].muted = muted
        applyGains()
    }

    /// Adds a stem into a row without erasing what is already there. If the row currently has a
    /// single loaded track, that track is preserved as a switchable chip beside the new stem.
    /// When `muteExisting` is true, previous layers in the row are muted so the new stem is heard
    /// immediately while the old ones stay one click away.
    public func addLayer(_ url: URL, into slot: Int, muteExisting: Bool = true) {
        guard slot >= 0 && slot < AudioHub.audioSlots else { return }
        if files[slot] == nil {
            load(url, into: slot)
            return
        }
        guard let newFile = try? AVAudioFile(forReading: url), newFile.length > 0 else {
            message = "Could not open \(url.lastPathComponent). Use a WAV, AIFF, MP3 or M4A file."
            return
        }
        pause()

        // Preserve the existing single track as a switchable layer before adding the new one.
        if layers[slot].isEmpty, let existingURL = files[slot], let existingFile = audioFiles[slot] {
            let existingPlayer = AVAudioPlayerNode()
            if graphBuilt {
                engine.attach(existingPlayer)
                engine.connect(existingPlayer, to: stemMix, format: existingFile.processingFormat)
            }
            layerPlayers[slot].append(existingPlayer)
            layerFiles[slot].append(existingFile)
            layers[slot].append(StemLayer(
                id: 0,
                name: existingURL.deletingPathExtension().lastPathComponent,
                url: existingURL,
                muted: muteExisting
            ))
        } else if muteExisting {
            for idx in layers[slot].indices {
                layers[slot][idx].muted = true
            }
        }

        let player = AVAudioPlayerNode()
        if graphBuilt {
            engine.attach(player)
            engine.connect(player, to: stemMix, format: newFile.processingFormat)
        }
        layerPlayers[slot].append(player)
        layerFiles[slot].append(newFile)
        let nextID = (layers[slot].map { $0.id }.max() ?? -1) + 1
        layers[slot].append(StemLayer(
            id: nextID,
            name: url.deletingPathExtension().lastPathComponent,
            url: url,
            muted: false
        ))
        updateDuration()
        applyGains()
        message = nil
    }

    /// Enables one layer in a row and mutes the others in that same row (one-click A/B swap).
    public func soloLayer(slot: Int, layer: Int) {
        guard layers.indices.contains(slot), layers[slot].indices.contains(layer) else { return }
        for idx in layers[slot].indices {
            layers[slot][idx].muted = (idx != layer)
        }
        applyGains()
    }

    /// Removes one switchable layer chip from a row without deleting its file on disk.
    public func removeLayer(slot: Int, layer: Int) {
        guard layers.indices.contains(slot), layers[slot].indices.contains(layer) else { return }
        pause()
        let player = layerPlayers[slot].remove(at: layer)
        player.stop()
        if graphBuilt { engine.detach(player) }
        layerFiles[slot].remove(at: layer)
        layers[slot].remove(at: layer)
        for idx in layers[slot].indices {
            let item = layers[slot][idx]
            layers[slot][idx] = StemLayer(id: idx, name: item.name, url: item.url, muted: item.muted)
        }
        updateDuration()
        applyGains()
    }

    private func removeLayers(_ slot: Int) {
        for player in layerPlayers[slot] {
            player.stop()
            if graphBuilt { engine.detach(player) }
        }
        layerPlayers[slot] = []
        layerFiles[slot] = []
        if !layers[slot].isEmpty { layers[slot] = [] }
    }

    private func updateDuration() {
        // Array(...) keeps this an [AVAudioFile] + [AVAudioFile] chain; Swift 6.1
        // (the CI toolchain) cannot type-check it with a bare joined() in the middle.
        let allFiles = audioFiles.compactMap { $0 } + Array(layerFiles.joined()) + extraFiles
        duration = allFiles.map { Double($0.length) / $0.processingFormat.sampleRate }.max() ?? 0
        if clock.position > duration { clock.position = 0 }
    }

    // MARK: Mixer controls

    public func setVolume(_ volume: Float, slot: Int) {
        guard stems.indices.contains(slot) else { return }
        stems[slot].volume = min(max(volume, 0), 1)
        applyGains()
        settingsChanged()
    }

    public func setMuted(_ muted: Bool, slot: Int) {
        guard stems.indices.contains(slot) else { return }
        stems[slot].muted = muted
        applyGains()
        if slot == AudioHub.metronomeSlot { settingsChanged() }
    }

    public func setSolo(_ solo: Bool, slot: Int) {
        guard stems.indices.contains(slot) else { return }
        stems[slot].solo = solo
        applyGains()
    }

    public func setMode(_ newMode: KaraokeMode) {
        guard newMode != mode else { return }
        if newMode != .karaoke { lastAudibleMode = newMode }
        mode = newMode
        applyGains()
        onModeChanged?(newMode)
    }

    /// The pad's one-button toggle: vocals off, or back to whichever mode was in use before.
    public func setVocalMuted(_ muted: Bool) {
        if muted {
            setMode(.karaoke)
        } else if mode == .karaoke {
            setMode(lastAudibleMode)
        }
    }

    public func setPitch(_ semitones: Int) {
        pitch = min(max(semitones, -6), 6)
        applyPitch()
        settingsChanged()
    }

    public func setBPM(_ value: Int) {
        let clamped = min(max(value, 40), 240)
        guard clamped != bpm else { return }
        bpm = clamped
        settingsChanged()
        if isPlaying { replay() }
    }

    public func setCountIn(_ value: Bool) {
        countIn = value
        settingsChanged()
    }

    private func applyGains() {
        let gains = DeckMath.gains(stems: stems, mode: mode)
        for (index, player) in players.enumerated() {
            // When a row has individual instrument layers active, mute the row's single mixed
            // player so it can never double-play or comb-filter on top of the layers.
            if index < AudioHub.audioSlots && !layerPlayers[index].isEmpty {
                player.volume = 0
            } else {
                player.volume = gains[index]
            }
        }
        for slot in 0..<AudioHub.audioSlots {
            for (index, player) in layerPlayers[slot].enumerated() {
                player.volume = layers[slot][index].muted ? 0 : gains[slot]
            }
        }
        // A solo on one of the song's tracks silences the user's parts too.
        let anySolo = stems.contains { $0.solo }
        for (index, player) in extraPlayers.enumerated() {
            player.volume = (extras[index].muted || anySolo) ? 0 : extras[index].volume
        }
        if clock.countingIn {
            // The count-in is heard even when the metronome is switched off for the song itself.
            players[AudioHub.metronomeSlot].volume = max(stems[AudioHub.metronomeSlot].volume, 0.3)
        }
    }

    private func applyPitch() {
        timePitch.pitch = Float(pitch * 100)   // cents
        timePitch.bypass = pitch == 0           // no processing cost or colouring at the original key
    }

    // MARK: Engine

    private func buildGraph() {
        guard !graphBuilt else { return }
        for player in players { engine.attach(player) }
        engine.attach(stemMix)
        engine.attach(timePitch)
        engine.attach(master)
        engine.attach(limiter)
        // The three stems share the key shifter; the metronome bypasses it. Everything then
        // passes through the limiter on its way out.
        engine.connect(stemMix, to: timePitch, format: nil)
        engine.connect(timePitch, to: master, format: nil)
        engine.connect(players[AudioHub.metronomeSlot], to: master, format: clickFormat)
        engine.connect(master, to: limiter, format: nil)
        engine.connect(limiter, to: engine.mainMixerNode, format: nil)
        graphBuilt = true
        for slot in 0..<AudioHub.audioSlots {
            connect(slot)
            for (index, player) in layerPlayers[slot].enumerated() {
                engine.attach(player)
                engine.connect(player, to: stemMix, format: layerFiles[slot][index].processingFormat)
            }
        }
        for index in extraPlayers.indices { attachExtra(index) }
        engine.attach(drums)
        engine.connect(drums, to: master, format: clickFormat)
        applyPitch()
        applyGains()
    }

    private func attachExtra(_ index: Int) {
        let player = extraPlayers[index]
        let format = extraFiles[index].processingFormat
        engine.attach(player)
        if let chain = extraChains[index] {
            chain.attach(to: engine)
            chain.connect(player, to: master, format: format, in: engine)
            chain.apply(polish)
        } else if let gChain = extraGuitarChains[index] {
            gChain.attach(to: engine)
            gChain.connect(player, to: master, format: format, in: engine)
            gChain.apply(guitarTone)
        } else {
            engine.connect(player, to: master, format: format)
        }
    }

    private func connect(_ slot: Int) {
        engine.disconnectNodeOutput(players[slot])
        engine.connect(players[slot], to: stemMix, format: audioFiles[slot]?.processingFormat ?? clickFormat)
    }

    private func startEngine() -> Bool {
        buildGraph()
        if engine.isRunning { return true }
        if let device = AudioDevices.resolve(chosen: outputChoice, mixerMatches: mixerMatches, input: false, in: devices) {
            do {
                try engine.outputNode.auAudioUnit.setDeviceID(device.id)
            } catch {
                message = "Could not use \(device.name) for output; using the system default."
            }
        }
        do {
            engine.prepare()
            try engine.start()
            return true
        } catch {
            message = "Audio could not start: \(error.localizedDescription)"
            return false
        }
    }

    public func setOutputDevice(_ name: String) {
        guard name != outputChoice else { return }
        pause()
        engine.stop()
        outputChoice = name
        settingsChanged()
    }

    /// The output device that will be used, for display.
    public var resolvedOutputName: String {
        return AudioDevices.resolve(chosen: outputChoice, mixerMatches: mixerMatches, input: false, in: devices)?.name ?? "System default"
    }

    public var resolvedInputName: String {
        return AudioDevices.resolve(chosen: inputChoice, mixerMatches: mixerMatches, input: true, in: devices)?.name ?? "System default"
    }

    // MARK: Transport

    public var canPlay: Bool {
        return duration > 0 || !stems[AudioHub.metronomeSlot].muted
    }

    public func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    public func play() {
        play(forceCountIn: false)
    }

    private func play(forceCountIn: Bool) {
        guard !isPlaying, canPlay || !extraFiles.isEmpty || forceCountIn, startEngine() else { return }
        var position = clock.position
        if duration > 0 && position >= duration - 0.05 { position = 0 }

        let barLength = DeckMath.barDuration(bpm: bpm)
        let countInLength = ((countIn || forceCountIn) && position == 0) ? barLength : 0
        // A short lead gives every player time to be ready, so they all start on the same sample.
        let firstSound = mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.15)
        let stemsStart = firstSound + AVAudioTime.hostTime(forSeconds: countInLength)

        for slot in 0..<AudioHub.audioSlots {
            // A row with separate instruments plays those; otherwise its single mixed file.
            var sources: [(AVAudioPlayerNode, AVAudioFile)] = Array(zip(layerPlayers[slot], layerFiles[slot]))
            if sources.isEmpty, let file = audioFiles[slot] { sources = [(players[slot], file)] }
            for (player, file) in sources {
                let startFrame = AVAudioFramePosition(position * file.processingFormat.sampleRate)
                let remaining = file.length - startFrame
                guard remaining > 0 else { continue }
                player.scheduleSegment(file, startingFrame: startFrame, frameCount: AVAudioFrameCount(remaining), at: nil, completionHandler: nil)
                player.play(at: AVAudioTime(hostTime: stemsStart))
            }
        }
        // The user's parts go round the key shifter, so they wait as long as it delays the rest.
        let partsStart = stemsStart + AVAudioTime.hostTime(forSeconds: shifterDelay)
        for (player, file) in zip(extraPlayers, extraFiles) {
            let startFrame = AVAudioFramePosition(position * file.processingFormat.sampleRate)
            let remaining = file.length - startFrame
            guard remaining > 0 else { continue }
            player.scheduleSegment(file, startingFrame: startFrame, frameCount: AVAudioFrameCount(remaining), at: nil, completionHandler: nil)
            player.play(at: AVAudioTime(hostTime: partsStart))
        }
        scheduleClicks(from: position, withCountIn: countInLength > 0)
        players[AudioHub.metronomeSlot].play(at: AVAudioTime(hostTime: firstSound))

        startHostTime = stemsStart
        startPosition = position
        clock.position = position
        clock.countingIn = countInLength > 0
        isPlaying = true
        playToken += 1
        applyGains()
        startClock()
    }

    public func pause() {
        guard isPlaying else { return }
        let position = currentPosition()
        haltPlayers()
        clock.position = max(0, min(position, duration > 0 ? duration : position))
    }

    public func stop() {
        haltPlayers()
        clock.position = 0
    }

    /// Jumps back or forward by a number of seconds.
    public func skip(by seconds: Double) {
        seek(to: (isPlaying ? max(0, currentPosition()) : clock.position) + seconds)
    }

    /// Goes back to the beginning and plays.
    public func restart(playing: Bool = true) {
        haltPlayers()
        clock.position = 0
        if playing { play() }
    }

    public func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        let wasPlaying = isPlaying
        haltPlayers()
        clock.position = target
        if wasPlaying { play() }
    }

    private func replay() {
        let position = max(0, currentPosition())
        haltPlayers()
        clock.position = position
        play()
    }

    private func haltPlayers() {
        let endedAt = currentPosition()
        if graphBuilt {
            for player in players { player.stop() }
            for player in layerPlayers.joined() { player.stop() }
            for player in extraPlayers { player.stop() }
        }
        if isRecording { finishRecording(at: endedAt) }
        clockTimer?.invalidate()
        clockTimer = nil
        isPlaying = false
        clock.countingIn = false
        playToken += 1
        applyGains()
    }

    /// Negative while the count-in bar is playing.
    private func currentPosition() -> Double {
        guard isPlaying else { return clock.position }
        let now = mach_absolute_time()
        if now >= startHostTime {
            return startPosition + AVAudioTime.seconds(forHostTime: now - startHostTime)
        }
        return startPosition - AVAudioTime.seconds(forHostTime: startHostTime - now)
    }

    private func startClock() {
        clockTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func tick() {
        guard isPlaying else { return }
        let position = currentPosition()
        if position < 0 { return }
        if clock.countingIn {
            clock.countingIn = false
            applyGains()
        }
        if duration > 0 && position >= duration {
            stop()
            return
        }
        clock.position = position
    }

    // MARK: The user's own parts

    private var shifterDelay: Double {
        return pitch == 0 ? 0 : timePitch.auAudioUnit.latency
    }

    /// Replaces the user's parts. Files that cannot be opened are left out.
    public func setExtras(_ tracks: [ExtraTrack]) {
        let wasPlaying = isPlaying
        let position = max(0, currentPosition())
        haltPlayers()
        for (index, player) in extraPlayers.enumerated() where graphBuilt {
            engine.detach(player)
            extraChains[index]?.detach(from: engine)
            extraGuitarChains[index]?.detach(from: engine)
        }
        extraPlayers = []
        extraFiles = []
        extraChains = []
        extraGuitarChains = []
        var kept: [ExtraTrack] = []
        for track in tracks {
            guard let file = try? AVAudioFile(forReading: track.url), file.length > 0 else { continue }
            extraPlayers.append(AVAudioPlayerNode())
            extraFiles.append(file)
            extraChains.append(track.polished ? VocalChain() : nil)
            extraGuitarChains.append(track.isGuitar ? GuitarAmpChain() : nil)
            kept.append(track)
            if graphBuilt { attachExtra(extraPlayers.count - 1) }
        }
        extras = kept
        updateDuration()
        clock.position = duration > 0 ? min(position, duration) : 0
        applyGains()
        if wasPlaying { play() }
    }

    public func setExtraMix(id: Int, volume: Float, muted: Bool) {
        guard let index = extras.firstIndex(where: { $0.id == id }) else { return }
        extras[index].volume = min(max(volume, 0), 1)
        extras[index].muted = muted
        applyGains()
    }

    public func setPolish(_ value: VocalPolish) {
        polish = value
        for chain in extraChains { chain?.apply(value) }
        liveVoiceChain?.apply(value)
    }

    /// Sets the electric guitar amp/FX preset for both live inline monitoring and recorded guitar parts.
    public func setGuitarTone(_ preset: GuitarTonePreset) {
        guitarTone = preset
        for chain in extraGuitarChains { chain?.apply(preset) }
        liveAmpChain?.apply(preset)
    }

    /// Starts or stops real-time inline electric guitar monitoring (Port 3 -> GuitarAmpChain -> output).
    public func setGuitarMonitor(on: Bool) {
        if !on {
            liveAmpCaptureEngine?.inputNode.removeTap(onBus: 0)
            liveAmpCaptureEngine?.stop()
            liveAmpPlayer?.stop()
            liveAmpPlayEngine?.stop()
            liveAmpCaptureEngine = nil
            liveAmpPlayEngine = nil
            liveAmpPlayer = nil
            liveAmpChain = nil
            guitarMonitorOn = false
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard granted else {
                    self.message = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
                    self.guitarMonitorOn = false
                    return
                }
                self.startLiveGuitarMonitor()
            }
        }
    }

    /// Sets the Auto-Tune intensity for live karaoke singing in 4 Sing.
    public func setLiveVoiceTune(_ style: VocalTuneStyle) {
        liveVoiceTune = style
        if style == .off {
            liveVoiceTimePitch?.pitch = 0
            liveVoiceSmoothedCents = 0
        }
    }

    /// Starts or stops real-time Karaoke Voice FX (key-matched Auto-Tune + Vocal Polish + Reverb).
    public func setLiveVoiceFX(on: Bool) {
        if !on {
            liveVoiceCaptureEngine?.inputNode.removeTap(onBus: 0)
            liveVoiceCaptureEngine?.stop()
            liveVoicePlayer?.stop()
            liveVoicePlayEngine?.stop()
            liveVoiceCaptureEngine = nil
            liveVoicePlayEngine = nil
            liveVoicePlayer = nil
            liveVoiceTimePitch = nil
            liveVoiceChain = nil
            liveVoiceSmoothedCents = 0
            liveVoiceLock.lock()
            liveVoiceBuffer = []
            liveVoiceLock.unlock()
            liveVoiceFXOn = false
            return
        }
        // Avoid two competing live input monitors on the same mixer
        if guitarMonitorOn { setGuitarMonitor(on: false) }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard granted else {
                    self.message = "Microphone access is off. Allow StudioBridge AI in System Settings → Privacy & Security → Microphone."
                    self.liveVoiceFXOn = false
                    return
                }
                self.startLiveVoiceFX()
            }
        }
    }

    /// Decoupled capture -> playback graph so AVAudioUnitTimePitch and cross-device/sample-rate
    /// routing (e.g. Yamaha MG10XU input -> Headphones output) never hit AVAudioEngine's input-chain restriction.
    private func startLiveVoiceFX() {
        setLiveVoiceFX(on: false)

        let captureEngine = AVAudioEngine()
        let input = captureEngine.inputNode
        if let inID = resolvedInputDeviceID {
            try? input.auAudioUnit.setDeviceID(inID)
        }
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.channelCount > 0, inFormat.sampleRate > 0 else {
            message = "Could not start Live Voice FX: input has no audio channels."
            liveVoiceFXOn = false
            return
        }

        let playEngine = AVAudioEngine()
        if let outID = AudioDevices.resolve(chosen: outputChoice, mixerMatches: mixerMatches, input: false, in: devices)?.id {
            try? playEngine.outputNode.auAudioUnit.setDeviceID(outID)
        }
        let outRate = playEngine.outputNode.outputFormat(forBus: 0).sampleRate
        let procFormat = AVAudioFormat(standardFormatWithSampleRate: outRate > 0 ? outRate : 44_100, channels: 2)!
        let converter = AVAudioConverter(from: inFormat, to: procFormat)

        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = 1.0
        timePitch.pitch = 0
        let chain = VocalChain()

        playEngine.attach(player)
        playEngine.attach(timePitch)
        chain.attach(to: playEngine)
        playEngine.connect(player, to: timePitch, format: procFormat)
        chain.connect(timePitch, to: playEngine.mainMixerNode, format: procFormat, in: playEngine)
        chain.apply(polish)

        let sampleRate = inFormat.sampleRate
        input.installTap(onBus: 0, bufferSize: 512, format: inFormat) { [weak self, weak player, weak timePitch] buffer, _ in
            guard let self = self, let player = player, let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }

            // 1. Forward audio cleanly to the playback engine (converting sample rate/channels if needed)
            if let outBuf = Self.convertLiveBuffer(buffer, to: procFormat, converter: converter) {
                player.scheduleBuffer(outBuf, completionHandler: nil)
            }

            // 2. Track vocal pitch and update Auto-Tune smoothly
            let n = Int(buffer.frameLength)
            var mono = [Float](repeating: 0, count: n)
            let c0 = channels[0]
            if buffer.format.channelCount > 1 {
                let c1 = channels[1]
                for i in 0..<n { mono[i] = 0.5 * (c0[i] + c1[i]) }
            } else {
                for i in 0..<n { mono[i] = c0[i] }
            }

            self.liveVoiceLock.lock()
            self.liveVoiceBuffer.append(contentsOf: mono)
            if self.liveVoiceBuffer.count > 2048 {
                self.liveVoiceBuffer.removeFirst(self.liveVoiceBuffer.count - 2048)
            }
            let snapshot = self.liveVoiceBuffer.count >= 2048 ? self.liveVoiceBuffer : nil
            self.liveVoiceLock.unlock()

            guard let window = snapshot else { return }
            let style = self.liveVoiceTune
            guard style != .off else {
                timePitch?.pitch = 0
                return
            }

            let baseKey = self.songKeyProvider()
            let activeKey = MusicalKey(root: baseKey.root + self.pitch, scale: baseKey.scale)

            var targetCents: Double = 0
            if let freq = VoiceToStem.detectPitchYIN(samples: window, start: 0, length: window.count, sampleRate: sampleRate) {
                let exactMidi = 69.0 + 12.0 * log2(freq / 440.0)
                if exactMidi >= 36 && exactMidi <= 88 {
                    let snapped = Double(VoiceToStem.snapNoteToKey(Int(exactMidi.rounded()), key: activeKey))
                    let rawCents = (snapped - exactMidi) * 100.0
                    if abs(rawCents) <= 180.0 {
                        targetCents = rawCents * style.strength
                    }
                }
            }
            let alpha = 1.0 - style.smoothing
            self.liveVoiceSmoothedCents = self.liveVoiceSmoothedCents + alpha * (targetCents - self.liveVoiceSmoothedCents)
            let clamped = Float(min(max(self.liveVoiceSmoothedCents, -200.0), 200.0))
            timePitch?.pitch = clamped
        }

        do {
            playEngine.prepare()
            try playEngine.start()
            player.play()
            captureEngine.prepare()
            try captureEngine.start()
            liveVoiceCaptureEngine = captureEngine
            liveVoicePlayEngine = playEngine
            liveVoicePlayer = player
            liveVoiceTimePitch = timePitch
            liveVoiceChain = chain
            liveVoiceFXOn = true
        } catch {
            input.removeTap(onBus: 0)
            captureEngine.stop()
            player.stop()
            playEngine.stop()
            message = "Could not start Live Voice FX: \(error.localizedDescription)"
            liveVoiceFXOn = false
        }
    }

    private func startLiveGuitarMonitor() {
        if liveVoiceFXOn { setLiveVoiceFX(on: false) }
        setGuitarMonitor(on: false)

        let captureEngine = AVAudioEngine()
        let input = captureEngine.inputNode
        if let inID = resolvedInputDeviceID {
            try? input.auAudioUnit.setDeviceID(inID)
        }
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.channelCount > 0, inFormat.sampleRate > 0 else {
            message = "Could not start live guitar amp monitor: input has no audio channels."
            guitarMonitorOn = false
            return
        }

        let playEngine = AVAudioEngine()
        if let outID = AudioDevices.resolve(chosen: outputChoice, mixerMatches: mixerMatches, input: false, in: devices)?.id {
            try? playEngine.outputNode.auAudioUnit.setDeviceID(outID)
        }
        let outRate = playEngine.outputNode.outputFormat(forBus: 0).sampleRate
        let procFormat = AVAudioFormat(standardFormatWithSampleRate: outRate > 0 ? outRate : 44_100, channels: 2)!
        let converter = AVAudioConverter(from: inFormat, to: procFormat)

        let player = AVAudioPlayerNode()
        let chain = GuitarAmpChain()
        playEngine.attach(player)
        chain.attach(to: playEngine)
        playEngine.connect(player, to: chain.input, format: procFormat)
        // Connect internal chain nodes from input mixer to playEngine.mainMixerNode
        playEngine.connect(chain.input, to: chain.preEQ, format: procFormat)
        playEngine.connect(chain.preEQ, to: chain.distortion, format: procFormat)
        playEngine.connect(chain.distortion, to: chain.delay, format: procFormat)
        playEngine.connect(chain.delay, to: chain.reverb, format: procFormat)
        playEngine.connect(chain.reverb, to: playEngine.mainMixerNode, format: procFormat)
        chain.apply(guitarTone)

        input.installTap(onBus: 0, bufferSize: 512, format: inFormat) { [weak player] buffer, _ in
            guard let player = player, buffer.frameLength > 0 else { return }
            if let outBuf = AudioHub.convertLiveBuffer(buffer, to: procFormat, converter: converter) {
                player.scheduleBuffer(outBuf, completionHandler: nil)
            }
        }

        do {
            playEngine.prepare()
            try playEngine.start()
            player.play()
            captureEngine.prepare()
            try captureEngine.start()
            liveAmpCaptureEngine = captureEngine
            liveAmpPlayEngine = playEngine
            liveAmpPlayer = player
            liveAmpChain = chain
            guitarMonitorOn = true
        } catch {
            input.removeTap(onBus: 0)
            captureEngine.stop()
            player.stop()
            playEngine.stop()
            message = "Could not start live guitar amp monitor: \(error.localizedDescription)"
            guitarMonitorOn = false
        }
    }

    private static func convertLiveBuffer(_ input: AVAudioPCMBuffer, to target: AVAudioFormat, converter: AVAudioConverter?) -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / max(input.format.sampleRate, 1)
        let cap = AVAudioFrameCount(max(64, ceil(Double(input.frameLength) * ratio) + 16))
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return nil }
        if input.format == target {
            out.frameLength = input.frameLength
            if let src = input.floatChannelData, let dst = out.floatChannelData {
                let count = Int(input.frameLength)
                for ch in 0..<Int(target.channelCount) {
                    dst[ch].update(from: src[ch], count: count)
                }
            }
            return out
        }
        guard let converter = converter else { return nil }
        var delivered = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, outStatus in
            if delivered {
                outStatus.pointee = .noDataNow
                return nil
            }
            delivered = true
            outStatus.pointee = .haveData
            return input
        }
        return (err == nil && out.frameLength > 0) ? out : nil
    }

    /// Everything that is audible now, as a plan for the export. The metronome is left out.
    public func mixPlan() -> MixPlan {
        var plan = MixPlan()
        plan.pitch = pitch
        plan.polish = polish
        plan.guitarTone = guitarTone
        let gains = DeckMath.gains(stems: stems, mode: mode)
        let anySolo = stems.contains { $0.solo }
        for slot in 0..<AudioHub.audioSlots {
            if !layers[slot].isEmpty {
                for layer in layers[slot] where !layer.muted {
                    plan.stems.append(MixPlan.Source(url: layer.url, gain: gains[slot]))
                }
            } else if let url = files[slot] {
                plan.stems.append(MixPlan.Source(url: url, gain: gains[slot]))
            }
        }
        for track in extras {
            plan.parts.append(MixPlan.Source(url: track.url, gain: (track.muted || anySolo) ? 0 : track.volume, polished: track.polished, isGuitar: track.isGuitar))
        }
        return plan
    }

    // MARK: Recording

    /// Records the input device into `url` while the song plays. Playback starts a bar before
    /// the current position (or with a count-in at the very beginning) so there is a run-up.
    public func startRecording(to url: URL) {
        guard !isRecording else { return }
        let punch = isPlaying ? max(0, currentPosition()) : (duration > 0 && clock.position >= duration - 0.05 ? 0 : clock.position)
        haltPlayers()
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard granted else {
                    self.message = "Microphone access is off for StudioBridge AI. Turn it on under Privacy, Microphone in System Settings."
                    return
                }
                self.beginRecording(to: url, punch: punch)
            }
        }
    }

    private func beginRecording(to url: URL, punch: Double) {
        guard !isRecording, !isPlaying else { return }
        if !meter.isRunning { startMeter() }
        guard meter.isRunning, let format = meter.format else { return }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: min(format.channelCount, 2),
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forWriting: url, settings: format.channelCount <= 2 ? settings : format.settings,
                                   commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        } catch {
            message = "The recording could not be started: \(error.localizedDescription)"
            return
        }
        let start = TakeMath.preRoll(punch: punch, bar: DeckMath.barDuration(bpm: bpm))
        clock.position = start.position
        let input = AudioDevices.resolve(chosen: inputChoice, mixerMatches: mixerMatches, input: true, in: devices)?.id ?? AudioDevices.defaultID(input: true)
        let output = AudioDevices.resolve(chosen: outputChoice, mixerMatches: mixerMatches, input: false, in: devices)?.id ?? AudioDevices.defaultID(input: false)
        recordingLatency = (input.map { AudioDevices.latency(of: $0, input: true) } ?? 0)
            + (output.map { AudioDevices.latency(of: $0, input: false) } ?? 0)
        recordingURL = url
        recordingPunch = punch
        meter.startWriting(to: file)
        play(forceCountIn: start.countIn)
        guard isPlaying else {
            _ = meter.stopWriting()
            recordingURL = nil
            try? FileManager.default.removeItem(at: url)
            if message == nil { message = "Recording needs something to play along to. Load a song or switch the metronome on." }
            return
        }
        isRecording = true
        message = nil
        applyGains()
    }

    // MARK: Drum pads

    /// Plays one pad of the built-in kit (or a custom high-quality WAV assigned to that pad),
    /// and notes it down when a drum pass is recording.
    public func hitDrum(pad: Int, velocity: UInt8) {
        guard DrumKit.pads.indices.contains(pad), startEngine() else { return }
        if let buffer = padSampleBuffers[pad] {
            if !padSamplePlayerAttached {
                engine.attach(padSamplePlayer)
                engine.connect(padSamplePlayer, to: master, format: buffer.format)
                padSamplePlayerAttached = true
            }
            padSamplePlayer.volume = max(0.15, Float(min(max(velocity, 1), 127)) / 127.0)
            padSamplePlayer.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
            if !padSamplePlayer.isPlaying { padSamplePlayer.play() }
        } else {
            guard DrumKit.isAvailable else { return }
            if !drumsLoaded {
                do {
                    try DrumKit.load(into: drums, program: drumProgram)
                    drumsLoaded = true
                } catch {
                    message = "The built-in drum sounds could not be loaded: \(error.localizedDescription)"
                    return
                }
            }
            drums.startNote(DrumKit.pads[pad].note, withVelocity: min(max(velocity, 1), 127), onChannel: 0)
        }
        if isRecording && recordingDrums {
            // What is heard now left the app a moment ago; the hit belongs with what was heard.
            let time = currentPosition() - recordingLatency - shifterDelay
            if time >= 0 { drumHits.append(DrumHit(time: time, pad: pad, velocity: velocity)) }
        }
    }

    /// Chooses which built-in kit the pads play.
    public func setDrumKit(_ program: Int) {
        guard program != drumProgram else { return }
        drumProgram = program
        currentDrumKit = program
        drumsLoaded = false
    }

    /// Assigns (or clears when `url` is nil) a custom high-quality WAV/AIFF/MP3 one-shot sample to a pad.
    public func setCustomPadSample(_ url: URL?, for pad: Int) {
        guard DrumKit.pads.indices.contains(pad) else { return }
        guard let url = url else {
            padSampleBuffers[pad] = nil
            customPadSamples[pad] = nil
            return
        }
        do {
            let file = try AVAudioFile(forReading: url)
            let frames = AVAudioFrameCount(min(file.length, Int64(file.processingFormat.sampleRate * 8.0)))
            guard frames > 0,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
                message = "Could not read sample \(url.lastPathComponent)."
                return
            }
            try file.read(into: buffer, frameCount: frames)
            if padSamplePlayerAttached {
                padSamplePlayer.stop()
                engine.disconnectNodeOutput(padSamplePlayer)
                engine.connect(padSamplePlayer, to: master, format: buffer.format)
            }
            padSampleBuffers[pad] = buffer
            customPadSamples[pad] = url
        } catch {
            message = "Could not load pad sample: \(error.localizedDescription)"
        }
    }

    /// Auto-loads a folder of drum/FX one-shots (e.g. Maschine / Splice / Freesound kit) onto matching pads.
    @discardableResult
    public func loadCustomKitFolder(_ folder: URL) -> Int {
        let allowed: Set<String> = ["wav", "aiff", "aif", "mp3", "m4a", "flac"]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return 0 }
        var loaded = 0
        var usedPads = Set<Int>()
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard allowed.contains(file.pathExtension.lowercased()) else { continue }
            if let pad = DrumKit.matchPad(forFileName: file.deletingPathExtension().lastPathComponent),
               !usedPads.contains(pad) {
                setCustomPadSample(file, for: pad)
                usedPads.insert(pad)
                loaded += 1
            }
        }
        return loaded
    }

    /// Clears all custom per-pad samples so all 16 pads use the selected built-in kit.
    public func clearCustomPadSamples() {
        padSampleBuffers.removeAll()
        customPadSamples.removeAll()
    }

    /// Records pad hits while the song plays, with the same run-up as an audio recording.
    public func startDrumRecording() {
        guard !isRecording else { return }
        let punch = isPlaying ? max(0, currentPosition()) : (duration > 0 && clock.position >= duration - 0.05 ? 0 : clock.position)
        haltPlayers()
        let start = TakeMath.preRoll(punch: punch, bar: DeckMath.barDuration(bpm: bpm))
        clock.position = start.position
        let output = AudioDevices.resolve(chosen: outputChoice, mixerMatches: mixerMatches, input: false, in: devices)?.id ?? AudioDevices.defaultID(input: false)
        recordingLatency = output.map { AudioDevices.latency(of: $0, input: false) } ?? 0
        recordingPunch = punch
        recordingURL = nil
        drumHits = []
        play(forceCountIn: start.countIn)
        guard isPlaying else {
            if message == nil { message = "Recording needs something to play along to. Load a song or switch the metronome on." }
            return
        }
        recordingDrums = true
        isRecording = true
        message = nil
    }

    /// Ends the recording pass and stops the music where it is.
    public func stopRecording() {
        guard isRecording else { return }
        pause()
    }

    private func finishRecording(at endedAt: Double) {
        isRecording = false
        if recordingDrums {
            recordingDrums = false
            let hits = drumHits.filter { $0.time >= recordingPunch - 0.05 }
            drumHits = []
            guard !hits.isEmpty else {
                message = "No pads were hit, so that take was not kept."
                return
            }
            onRecordingFinished?(RecordedTake(url: nil, fileStart: 0, start: recordingPunch, end: endedAt, hits: hits))
            return
        }
        guard let url = recordingURL else { return }
        recordingURL = nil
        guard let firstHostTime = meter.stopWriting() else {
            try? FileManager.default.removeItem(at: url)
            message = "Nothing arrived from the input, so that take was not kept."
            return
        }
        let elapsed = firstHostTime >= startHostTime
            ? AVAudioTime.seconds(forHostTime: firstHostTime - startHostTime)
            : -AVAudioTime.seconds(forHostTime: startHostTime - firstHostTime)
        let fileStart = TakeMath.fileStart(startPosition: startPosition, elapsed: elapsed, latency: recordingLatency + shifterDelay)
        guard endedAt - recordingPunch > 0.3 else {
            try? FileManager.default.removeItem(at: url)
            message = "That take was too short to keep."
            return
        }
        onRecordingFinished?(RecordedTake(url: url, fileStart: fileStart, start: recordingPunch, end: endedAt, hits: []))
    }

    // MARK: Metronome

    private func scheduleClicks(from position: Double, withCountIn: Bool) {
        let bar = DeckMath.clickBar(bpm: bpm, sampleRate: clickFormat.sampleRate)
        guard !bar.isEmpty, let whole = clickBuffer(bar[...]) else { return }
        let player = players[AudioHub.metronomeSlot]
        if withCountIn {
            player.scheduleBuffer(whole, at: nil, options: [], completionHandler: nil)
        }
        // Starting mid-song: play the rest of the current bar first so the clicks stay on the beat.
        let offset = Int((position * clickFormat.sampleRate).rounded()) % bar.count
        if offset > 0, let rest = clickBuffer(bar[offset...]) {
            player.scheduleBuffer(rest, at: nil, options: [], completionHandler: nil)
        }
        player.scheduleBuffer(whole, at: nil, options: .loops, completionHandler: nil)
    }

    private func clickBuffer(_ samples: ArraySlice<Float>) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: clickFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for channel in 0..<Int(clickFormat.channelCount) {
                channels[channel].assign(from: base, count: samples.count)
            }
        }
        return buffer
    }

    // MARK: Mic meter

    public func setMeter(on: Bool) {
        if !on {
            if isRecording { pause() }
            meter.stop()
            meterTimer?.invalidate()
            meterTimer = nil
            meterOn = false
            levels.left = 0
            levels.right = 0
            levels.clipLeft = false
            levels.clipRight = false
            levels.tuner = nil
            settingsChanged()
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard granted else {
                    self.message = "Microphone access is off for StudioBridge AI. Turn it on under Privacy, Microphone in System Settings."
                    self.meterOn = false
                    return
                }
                self.startMeter()
            }
        }
    }

    public func setInputDevice(_ name: String) {
        guard name != inputChoice else { return }
        inputChoice = name
        settingsChanged()
        if meterOn { startMeter() }
    }

    private func startMeter() {
        let device = AudioDevices.resolve(chosen: inputChoice, mixerMatches: mixerMatches, input: true, in: devices)
        do {
            try meter.start(deviceID: device?.id)
        } catch {
            message = "The mic meter could not start: \(error.localizedDescription)"
            meterOn = false
            return
        }
        meterOn = true
        settingsChanged()
        meterTimer?.invalidate()
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in   // 25 times a second
            self?.updateLevels()
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func updateLevels() {
        let peaks = meter.takePeaks()
        let now = Date()
        // Fall back smoothly so short peaks stay readable.
        let left = max(peaks.left, levels.left * 0.82)
        let right = max(peaks.right, levels.right * 0.82)
        if abs(left - levels.left) > 0.0005 { levels.left = left < 0.001 ? 0 : left }
        if abs(right - levels.right) > 0.0005 { levels.right = right < 0.001 ? 0 : right }
        if peaks.left > DeckMath.clipThreshold { clipLeftUntil = now.addingTimeInterval(1.5) }
        if peaks.right > DeckMath.clipThreshold { clipRightUntil = now.addingTimeInterval(1.5) }
        let clipLeft = now < clipLeftUntil
        let clipRight = now < clipRightUntil
        if clipLeft != levels.clipLeft { levels.clipLeft = clipLeft }
        if clipRight != levels.clipRight { levels.clipRight = clipRight }

        // Live guitar & vocal pitch tracking (~12.5 Hz)
        meterTickCount += 1
        if meterTickCount % 2 == 0 {
            if max(left, right) > 0.003, let window = meter.latestWindow(),
               let freq = VoiceToStem.detectTunerPitch(samples: window.samples, sampleRate: window.sampleRate),
               let reading = TunerReading.from(frequency: freq) {
                levels.tuner = reading
                tunerHoldUntil = now.addingTimeInterval(1.4)
            } else if now > tunerHoldUntil && levels.tuner != nil {
                levels.tuner = nil
            }
        }
    }

    public func shutDown() {
        haltPlayers()
        setGuitarMonitor(on: false)
        setLiveVoiceFX(on: false)
        meter.stop()
        meterTimer?.invalidate()
        engine.stop()
        pendingSave?.cancel()
        onSettingsChanged?(settings)
    }
}
