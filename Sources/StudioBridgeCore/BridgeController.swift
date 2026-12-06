import AVFoundation
import Combine
import Foundation

/// The app's state for the hardware bridge: settings, what is currently held or pressed, and the
/// pad actions. Everything published here changes on the main thread only.
public final class BridgeController: ObservableObject {
    public let midi: MIDIManager

    @Published public private(set) var config: AppConfig
    /// Keys currently held on the piano (as played, before any octave shift).
    @Published public private(set) var heldKeys: Set<UInt8> = []
    /// 0-based indexes of pads currently held.
    @Published public private(set) var pressedPads: Set<Int> = []
    /// The input last armed from the pads. Live is the authority on what is really armed;
    /// this only mirrors the pad presses.
    @Published public private(set) var armed: PadAction?
    /// Karaoke vocal mute. The audio deck (Phase 3) will follow this.
    @Published public private(set) var vocalMuted = false
    /// Lyrics auto-scroll. The teleprompter (Phase 4) will follow this.
    @Published public private(set) var lyricsScrolling = false
    /// While learning: the 0-based index of the pad waiting to be pressed.
    @Published public private(set) var learningPad: Int?

    /// When on, the pads play the built-in drum kit and nothing is sent to Live.
    @Published public private(set) var drumMode = false

    /// Called with a 0-based pad index and velocity for every hit while `drumMode` is on.
    public var onDrumHit: ((Int, UInt8) -> Void)?

    /// Optional observer for piano note-on events (used by the Create screen's Hook Recorder).
    public var onPianoNoteOn: ((UInt8, UInt8) -> Void)?

    /// Optional observer for drum pad hits (used by the Create screen's Hook Recorder).
    public var onHookPadHit: ((Int, UInt8) -> Void)?

    /// Called when a freshly generated song should go straight to the stem splitter.
    public var onSplitRequested: ((URL) -> Void)?

    /// Called after a pad (hardware or on screen) has toggled the lyrics scroll.
    public var onLyricsScrollToggled: ((Bool) -> Void)?

    /// Called after a pad (hardware or on screen) has toggled the vocal mute.
    public var onVocalMuteToggled: ((Bool) -> Void)?

    private let splitter: KeyboardSplitter
    private let mapper: PadMapper
    private let configURL: URL?
    private var learned: [UInt8] = []
    private weak var linkedSession: SongSession?

    /// - Parameter configURL: where changes are saved; nil keeps them in memory (used by tests).
    public init(config: AppConfig, configURL: URL? = AppConfig.defaultURL) {
        self.config = config
        self.configURL = configURL
        midi = MIDIManager(config: config)
        splitter = KeyboardSplitter(settings: config.split)
        mapper = PadMapper(notes: config.padNotes, actions: config.padActions)
    }

    public func start() {
        let splitter = self.splitter
        let mapper = self.mapper
        midi.route = { role, messages in
            switch role {
            case .piano: return messages.flatMap { splitter.process($0) }
            case .pads: return messages.flatMap { mapper.process($0) }
            }
        }
        midi.onMessage = { [weak self] role, message in
            self?.handle(message, from: role)
        }
        midi.onDisconnect = { [weak self] role in
            self?.deviceLost(role)
        }
        midi.start()
    }

    public func stop() {
        midi.sendToKeysPort(splitter.releaseAll())
        midi.stop()
    }

    // MARK: Settings

    public func setSplit(_ split: SplitSettings) {
        var cleaned = split
        cleaned.sanitize()
        guard cleaned != config.split else { return }
        config.split = cleaned
        splitter.settings = cleaned
        save()
    }

    public func setKey(_ key: MusicalKey) {
        guard key != config.key else { return }
        config.key = key
        save()
    }

    public func setDeck(_ deck: DeckSettings) {
        guard deck != config.deck else { return }
        config.deck = deck
        save()
    }

    private var litPads: Set<Int> = []

    /// Asks the pad controller to light exactly these pads (0-based), by sending it the notes
    /// its pads use. Whether the lights respond depends on the controller's MIDI template.
    public func lightPads(_ pads: Set<Int>) {
        guard pads != litPads else { return }
        for pad in litPads.subtracting(pads) where config.padNotes.indices.contains(pad) {
            midi.sendToPads(.noteOff(channel: 1, note: config.padNotes[pad], velocity: 0))
        }
        for pad in pads.subtracting(litPads) where config.padNotes.indices.contains(pad) {
            midi.sendToPads(.noteOn(channel: 1, note: config.padNotes[pad], velocity: 127))
        }
        litPads = pads
    }

    public func setDrumMode(_ on: Bool) {
        guard on != drumMode else { return }
        drumMode = on
        if learningPad == nil { mapper.setSilent(on) }
    }

    /// Lets the karaoke deck keep pad 8's light in step when the mode is changed on screen.
    public func setVocalMuted(_ muted: Bool) {
        if vocalMuted != muted { vocalMuted = muted }
    }

    public func setSong(_ song: SongSettings) {
        guard song != config.song else { return }
        config.song = song
        save()
    }

    /// Connects the stem splitter: finished parts fill the deck's three rows.
    /// - Parameter teleprompter: when given, lyrics are timed to the vocal automatically after a
    ///   split, unless they already have timings.
    public func link(splitter: SplitterSession, hub: AudioHub, teleprompter: Teleprompter? = nil) {
        splitter.onTimings = { [weak teleprompter, weak hub] times in
            guard let teleprompter = teleprompter else { return }
            teleprompter.applyTimings(times)
            if let hub = hub { teleprompter.follow(position: hub.clock.position) }
        }
        onSplitRequested = { [weak splitter] file in
            splitter?.split(file)
        }
        splitter.onStems = { [weak self, weak hub, weak splitter, weak teleprompter] files in
            guard let hub = hub else { return }
            defer {
                // The vocal is now on its own, which is what the timing service needs.
                if let teleprompter = teleprompter, !teleprompter.sheet.lines.isEmpty, !teleprompter.hasTimings,
                   files.count >= AudioHub.audioSlots {
                    splitter?.timeLyrics(vocals: files[StemKind.vocals.rawValue], lines: teleprompter.sheet.lines.map { $0.text })
                }
            }
            for (slot, file) in files.prefix(AudioHub.audioSlots).enumerated() {
                hub.load(file, into: slot)
            }
            // With every instrument saved, the rows get them as switchable layers.
            let parts = splitter?.parts ?? []
            func pick(_ names: [String]) -> [URL] {
                return names.compactMap { name in parts.first { $0.deletingPathExtension().lastPathComponent.lowercased() == name } }
            }
            if !parts.isEmpty {
                hub.setLayers(pick(["other", "guitar", "piano"]), slot: StemKind.backing.rawValue)
                hub.setLayers(pick(["drums", "bass"]), slot: StemKind.rhythm.rawValue)
            }
            self?.layerActualHookIfPresent(into: hub, referenceTrack: files.first)
        }
        splitter.onSettingsChanged = { [weak self] settings in
            guard let self = self, settings != self.config.splitter else { return }
            self.config.splitter = settings
            self.save()
        }
    }

    /// Connects the stem library: imported stem packs fill the three Mix rows with switchable
    /// instrument layers and apply any BPM/key detected from filenames.
    public func link(stemLibrary: StemLibrarySession, hub: AudioHub) {
        stemLibrary.onSettingsChanged = { [weak self] settings in
            guard let self = self, settings != self.config.stemLibrary else { return }
            self.config.stemLibrary = settings
            self.save()
        }
        stemLibrary.onSingleLoaded = { [weak hub] file, slot in
            hub?.addLayer(file, into: slot, muteExisting: true)
        }
        stemLibrary.onPackImported = { [weak self, weak hub] pack in
            guard let hub = hub else { return }
            if let first = pack.backing.first {
                hub.load(first, into: StemKind.backing.rawValue)
                if pack.backing.count > 1 {
                    hub.setLayers(pack.backing, slot: StemKind.backing.rawValue)
                }
            } else {
                hub.clear(slot: StemKind.backing.rawValue)
            }
            if let first = pack.rhythm.first {
                hub.load(first, into: StemKind.rhythm.rawValue)
                if pack.rhythm.count > 1 {
                    hub.setLayers(pack.rhythm, slot: StemKind.rhythm.rawValue)
                }
            } else {
                hub.clear(slot: StemKind.rhythm.rawValue)
            }
            if let first = pack.vocals.first {
                hub.load(first, into: StemKind.vocals.rawValue)
                if pack.vocals.count > 1 {
                    hub.setLayers(pack.vocals, slot: StemKind.vocals.rawValue)
                }
            } else {
                hub.clear(slot: StemKind.vocals.rawValue)
            }
            if let bpm = pack.bpm { hub.setBPM(bpm) }
            if let key = pack.key { self?.setKey(key) }
        }
    }

    /// Lets the teleprompter keep pad 4's light in step.
    public func setLyricsScrolling(_ on: Bool) {
        if lyricsScrolling != on { lyricsScrolling = on }
    }

    /// Connects the songwriting screens: a new blueprint sets the tempo and key, pad 4 runs the
    /// teleprompter, and their settings are saved. Callbacks, not Combine, for the reason below.
    public func link(session: SongSession, teleprompter: Teleprompter, hub: AudioHub) {
        linkedSession = session
        session.onBlueprint = { [weak self, weak hub] blueprint in
            hub?.setBPM(blueprint.bpm)
            self?.setKey(blueprint.key)
            hub?.setDrumKit(DrumKit.recommendedKit(for: blueprint).program)
        }
        session.onAudioGenerated = { [weak self, weak hub] file, _, thenSplit in
            if let hub = hub {
                hub.load(file, into: StemKind.backing.rawValue)
                if !thenSplit {
                    self?.layerActualHookIfPresent(into: hub, referenceTrack: file)
                }
            }
            if thenSplit { self?.onSplitRequested?(file) }
        }
        session.onSettingsChanged = { [weak self] settings in
            guard let self = self else { return }
            var song = settings
            song.beatsPerLine = self.config.song.beatsPerLine
            self.setSong(song)
        }
        teleprompter.tempo = { [weak hub] in hub?.bpm ?? 100 }
        teleprompter.onScrollingChanged = { [weak self] on in
            self?.setLyricsScrolling(on)
        }
        teleprompter.onTimingsChanged = { [weak session] lines, times in
            session?.storeTimings(times, for: lines)
        }
        teleprompter.onBeatsPerLineChanged = { [weak self] beats in
            guard let self = self else { return }
            var song = self.config.song
            song.beatsPerLine = beats
            self.setSong(song)
        }
        onLyricsScrollToggled = { [weak teleprompter] on in
            teleprompter?.setScrolling(on, notify: false)
        }
    }

    /// Makes pad 8 and the deck's mode switch drive the same thing, and saves the deck's settings.
    ///
    /// Plain callbacks are used on purpose. Observing the two `@Published` values from each other
    /// loops forever, because `@Published` announces a change before the new value is stored.
    public func link(to hub: AudioHub) {
        onVocalMuteToggled = { [weak hub] muted in
            hub?.setVocalMuted(muted)
        }
        hub.onModeChanged = { [weak self] mode in
            self?.setVocalMuted(mode == .karaoke)
        }
        hub.onSettingsChanged = { [weak self] settings in
            self?.setDeck(settings)
        }
    }

    /// If the current song includes an actual recorded hook (Actual Hook or Both mode),
    /// loops it cleanly to match the song length and layers it non-destructively into the stem deck.
    public func layerActualHookIfPresent(into hub: AudioHub, referenceTrack: URL? = nil) {
        guard let active = linkedSession?.activeHookLayer else { return }
        var targetDur: Double = 0
        if let ref = referenceTrack, let file = try? AVAudioFile(forReading: ref) {
            targetDur = Double(file.length) / max(1, file.processingFormat.sampleRate)
        } else {
            targetDur = hub.duration
        }
        let destName = active.url.deletingPathExtension().lastPathComponent + " (Loop).wav"
        let loopURL = active.url.deletingLastPathComponent().appendingPathComponent(destName)
        if targetDur > 4.0, HookAnalyzer.renderLoopedHook(sourceURL: active.url, targetDuration: targetDur, to: loopURL) {
            hub.addLayer(loopURL, into: active.slot, muteExisting: false)
        } else {
            hub.addLayer(active.url, into: active.slot, muteExisting: false)
        }
    }

    private func save() {
        guard let url = configURL else { return }
        try? config.save(to: url)
    }

    // MARK: Hardware input (main thread)

    public func handle(_ message: MIDIMessage, from role: DeviceRole) {
        switch (role, message) {
        case let (.piano, .noteOn(_, note, velocity)):
            heldKeys.insert(note)
            onPianoNoteOn?(note, velocity)
        case let (.piano, .noteOff(_, note, _)):
            heldKeys.remove(note)
        case let (.pads, .noteOn(_, note, velocity)):
            if learningPad != nil {
                learn(note)
            } else if drumMode || onHookPadHit != nil {
                // Fall back to modulo-16 bank mapping so Maschine pads on any group/octave (C-2, C1, C3, etc.)
                // always trigger and get captured even if not explicitly learned.
                let index = mapper.padIndex(forNote: note) ?? ((((Int(note) - 36) % 16) + 16) % 16)
                pressedPads.insert(index)
                onDrumHit?(index, velocity)
                onHookPadHit?(index, velocity)
            } else if let index = mapper.padIndex(forNote: note) {
                pressedPads.insert(index)
                applyState(for: config.padActions[index])
            }
        case let (.pads, .noteOff(_, note, _)):
            let index = mapper.padIndex(forNote: note) ?? ((((Int(note) - 36) % 16) + 16) % 16)
            pressedPads.remove(index)
        default:
            break
        }
    }

    private func deviceLost(_ role: DeviceRole) {
        switch role {
        case .piano:
            heldKeys.removeAll()
            midi.sendToKeysPort(splitter.releaseAll())
        case .pads:
            pressedPads.removeAll()
            cancelLearning()
        }
    }

    // MARK: Pad actions

    /// A click on an on-screen pad: does what pressing the hardware pad does.
    public func tapPad(_ index: Int) {
        guard learningPad == nil, config.padActions.indices.contains(index) else { return }
        if drumMode {
            onDrumHit?(index, 100)
            onHookPadHit?(index, 100)
            return
        }
        let action = config.padActions[index]
        if !action.isLocal {
            let note = PadMapper.outputNote(forPad: index)
            midi.sendToControlPort(.noteOn(channel: PadMapper.outputChannel, note: note, velocity: 127))
            midi.sendToControlPort(.noteOff(channel: PadMapper.outputChannel, note: note, velocity: 0))
        }
        applyState(for: action)
    }

    private func applyState(for action: PadAction) {
        switch action {
        case .karaokeMute:
            vocalMuted.toggle()
            onVocalMuteToggled?(vocalMuted)
        case .teleprompterScroll:
            lyricsScrolling.toggle()
            onLyricsScrollToggled?(lyricsScrolling)
        case .armMic1, .armMic2, .armKeys:
            armed = armed == action ? nil : action
        default:
            break
        }
    }

    // MARK: Learning the pad layout

    /// Asks for pads 1 to 16 in turn and records the note each one sends.
    public func startLearning() {
        learned = []
        learningPad = 0
        pressedPads.removeAll()
        mapper.setSilent(true)
    }

    public func cancelLearning() {
        guard learningPad != nil else { return }
        learned = []
        learningPad = nil
        mapper.setSilent(drumMode)
    }

    private func learn(_ note: UInt8) {
        // A second hit on a pad already learned would give two pads the same note.
        guard !learned.contains(note) else { return }
        learned.append(note)
        if learned.count < PadMapper.padCount {
            learningPad = learned.count
            return
        }
        config.padNotes = learned
        mapper.update(notes: learned, actions: config.padActions)
        learned = []
        learningPad = nil
        mapper.setSilent(drumMode)
        save()
    }
}
