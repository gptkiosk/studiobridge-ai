import AVFoundation
import Combine
import CoreAudio

/// Playback position, published on its own so that only the transport redraws as it moves.
public final class PlaybackClock: ObservableObject {
    @Published public fileprivate(set) var position: Double = 0
    @Published public fileprivate(set) var countingIn = false
}

/// Mic levels, published on their own for the same reason.
public final class MicLevels: ObservableObject {
    /// Linear peaks, 1.0 is full scale.
    @Published public fileprivate(set) var left: Float = 0
    @Published public fileprivate(set) var right: Float = 0
    @Published public fileprivate(set) var clipLeft = false
    @Published public fileprivate(set) var clipRight = false
}

/// One instrument inside a deck row, playable and mutable on its own.
public struct StemLayer: Identifiable, Equatable {
    public let id: Int
    public let name: String
    public let url: URL
    public var muted: Bool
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
    @Published public private(set) var isPlaying = false
    /// Length of the longest loaded file, in seconds.
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var devices: [AudioDevice] = []
    @Published public private(set) var outputChoice: String
    @Published public private(set) var inputChoice: String
    @Published public private(set) var meterOn = false
    /// A problem worth showing to the user; nil when there is none.
    @Published public var message: String?

    /// Called after the vocal mode has changed.
    public var onModeChanged: ((KaraokeMode) -> Void)?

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
    private var graphBuilt = false

    private var startHostTime: UInt64 = 0     // when position `startPosition` is (or was) heard
    private var startPosition: Double = 0
    private var playToken = 0
    private var clockTimer: Timer?

    private let meter = MicMeter()
    private var meterTimer: Timer?
    private var clipLeftUntil = Date.distantPast
    private var clipRightUntil = Date.distantPast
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
        duration = audioFiles.compactMap { $0 }.map { Double($0.length) / $0.processingFormat.sampleRate }.max() ?? 0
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
            player.volume = gains[index]
        }
        for slot in 0..<AudioHub.audioSlots {
            for (index, player) in layerPlayers[slot].enumerated() {
                player.volume = layers[slot][index].muted ? 0 : gains[slot]
            }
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
        applyPitch()
        applyGains()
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
        guard !isPlaying, canPlay, startEngine() else { return }
        var position = clock.position
        if duration > 0 && position >= duration - 0.05 { position = 0 }

        let barLength = DeckMath.barDuration(bpm: bpm)
        let countInLength = (countIn && position == 0) ? barLength : 0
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
        if graphBuilt {
            for player in players { player.stop() }
            for player in layerPlayers.joined() { player.stop() }
        }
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
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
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
            meter.stop()
            meterTimer?.invalidate()
            meterTimer = nil
            meterOn = false
            levels.left = 0
            levels.right = 0
            levels.clipLeft = false
            levels.clipRight = false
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
    }

    public func shutDown() {
        haltPlayers()
        meter.stop()
        meterTimer?.invalidate()
        engine.stop()
        pendingSave?.cancel()
        onSettingsChanged?(settings)
    }
}
