import AVFoundation
import Foundation

/// One recording pass. The file holds everything from when playback started; only the stretch
/// from `start` (where Record was pressed) to `end` is used.
public struct Take: Codable, Identifiable, Equatable {
    public let id: Int
    /// File name inside the song's Takes folder.
    public var file: String
    /// Where in the song the file's first sample belongs, in seconds. Can be negative.
    public var fileStart: Double
    public var start: Double
    public var end: Double
    /// Whether this take is part of the song. Where included takes overlap, the newer one wins.
    public var included: Bool

    public init(id: Int, file: String, fileStart: Double, start: Double, end: Double, included: Bool = true) {
        self.id = id
        self.file = file
        self.fileStart = fileStart
        self.start = start
        self.end = end
        self.included = included
    }
}

/// Something the user adds to the song: their vocal, or an instrument they play or bring in.
public struct Part: Codable, Identifiable, Equatable {
    public let id: Int
    public var name: String
    /// Vocal parts get the vocal polish; instruments are left as played.
    public var isVocal: Bool
    /// Played on the pads with the built-in drum kit; its takes are lists of hits, not audio.
    public var isDrums: Bool
    /// True for acoustic/electric guitar parts so the Guitar Tone amp chain applies automatically.
    public var isGuitar: Bool {
        return !isVocal && !isDrums && name.lowercased().contains("guitar")
    }
    public var level: Float
    public var muted: Bool
    public var takes: [Take]
    /// A ready-made audio file used in place of takes, as a name inside the Takes folder.
    public var imported: String?

    public init(id: Int, name: String, isVocal: Bool, isDrums: Bool = false, level: Float = 0.85, muted: Bool = false, takes: [Take] = [], imported: String? = nil) {
        self.id = id
        self.name = name
        self.isVocal = isVocal
        self.isDrums = isDrums
        self.level = level
        self.muted = muted
        self.takes = takes
        self.imported = imported
    }

    public var hasAudio: Bool {
        return imported != nil || takes.contains { $0.included }
    }
}

public enum PolishPreset: String, Codable, CaseIterable {
    case off, natural, warm, bright

    public var title: String {
        switch self {
        case .off: return "Off"
        case .natural: return "Natural"
        case .warm: return "Warm"
        case .bright: return "Bright"
        }
    }
}

/// Inline & playback electric guitar amp/FX tone presets designed for an acoustic piezo transducer.
public enum GuitarTonePreset: String, Codable, CaseIterable, Identifiable {
    case acoustic, cleanElectric, bluesCrunch, rockDrive, ambient

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .acoustic: return "Acoustic"
        case .cleanElectric: return "Clean Electric"
        case .bluesCrunch: return "Blues Crunch"
        case .rockDrive: return "Rock Drive"
        case .ambient: return "Dreamy"
        }
    }
}

/// Key-matched vocal pitch-correction (Auto-Tune) intensity presets.
public enum VocalTuneStyle: String, Codable, CaseIterable, Identifiable {
    case off, subtle, pop, hard

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .subtle: return "Natural"
        case .pop: return "Pop"
        case .hard: return "Hard Tune"
        }
    }

    /// Fraction of the pitch error corrected (0...1).
    public var strength: Double {
        switch self {
        case .off: return 0
        case .subtle: return 0.48
        case .pop: return 0.82
        case .hard: return 1.0
        }
    }

    /// Frame-to-frame smoothing factor (higher = gentler retune preserving vibrato; lower = instant snap).
    public var smoothing: Double {
        switch self {
        case .off: return 0.9
        case .subtle: return 0.72
        case .pop: return 0.42
        case .hard: return 0.12
        }
    }

    /// Picks a voice enhancement & polish style that matches a song's mood/genre.
    public static func recommended(for blueprint: VibeBlueprint) -> (tune: VocalTuneStyle, polish: PolishPreset, reverb: Float) {
        let text = [blueprint.title, blueprint.groove, blueprint.musicPrompt, blueprint.styleNotes ?? ""]
            .joined(separator: " ")
            .lowercased()
        if text.contains("trap") || text.contains("hyperpop") || text.contains("808") || text.contains("edm") || text.contains("electronic") {
            return (.hard, .bright, 0.35)
        }
        if text.contains("pop") || text.contains("r&b") || text.contains("rnb") || text.contains("neo-soul") || text.contains("dance") {
            return (.pop, .natural, 0.32)
        }
        if text.contains("acoustic") || text.contains("folk") || text.contains("ballad") || text.contains("jazz") || text.contains("intimate") {
            return (.subtle, .warm, 0.38)
        }
        return (.subtle, .natural, 0.28)
    }
}

/// How the recorded vocal is finished: tone and evenness from the preset, plus room sound.
public struct VocalPolish: Codable, Equatable {
    public var preset = PolishPreset.natural
    /// Room sound, 0 (dry) to 1 (a lot).
    public var reverb: Float = 0.3
    /// Key-matched pitch correction (Auto-Tune) style.
    public var tune: VocalTuneStyle = .off

    public init(preset: PolishPreset = .natural, reverb: Float = 0.3, tune: VocalTuneStyle = .off) {
        self.preset = preset
        self.reverb = min(max(reverb, 0), 1)
        self.tune = tune
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        preset = try values.decodeIfPresent(PolishPreset.self, forKey: .preset) ?? .natural
        reverb = min(max(try values.decodeIfPresent(Float.self, forKey: .reverb) ?? 0.3, 0), 1)
        tune = try values.decodeIfPresent(VocalTuneStyle.self, forKey: .tune) ?? .off
    }
}

public enum ExportFormat: String, Codable, CaseIterable {
    case wav, m4a

    public var title: String {
        return self == .wav ? "WAV (full quality)" : "M4A (small, for sharing)"
    }
}

/// Everything recorded for one song, saved as Takes/takes.json in the song's folder.
public struct SongRecording: Codable, Equatable {
    public var parts: [Part] = [Part(id: 0, name: "My vocal", isVocal: true)]
    /// Moves every recording earlier (negative) or later, in milliseconds, for fine timing.
    public var nudgeMs = 0
    public var polish = VocalPolish()
    public var format = ExportFormat.wav
    public var nextID = 1
    /// Pulls drum hits onto the beat: steps per beat (0 = as played, 2 = eighths, 4 = sixteenths).
    public var drumSnap = 4
    /// Which built-in kit the pads play in this song (a program number from `DrumKit.kits`).
    public var drumKit = 0
    /// Electric guitar amp/FX tone applied to guitar parts in this song.
    public var guitarTone = GuitarTonePreset.acoustic

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SongRecording()
        parts = try values.decodeIfPresent([Part].self, forKey: .parts) ?? fallback.parts
        nudgeMs = min(max(try values.decodeIfPresent(Int.self, forKey: .nudgeMs) ?? 0, -500), 500)
        polish = try values.decodeIfPresent(VocalPolish.self, forKey: .polish) ?? fallback.polish
        format = try values.decodeIfPresent(ExportFormat.self, forKey: .format) ?? fallback.format
        let highest = parts.flatMap { [$0.id] + $0.takes.map { $0.id } }.max() ?? 0
        nextID = max(try values.decodeIfPresent(Int.self, forKey: .nextID) ?? 0, highest + 1)
        drumSnap = try values.decodeIfPresent(Int.self, forKey: .drumSnap) ?? fallback.drumSnap
        drumKit = try values.decodeIfPresent(Int.self, forKey: .drumKit) ?? fallback.drumKit
        guitarTone = try values.decodeIfPresent(GuitarTonePreset.self, forKey: .guitarTone) ?? fallback.guitarTone
        if parts.isEmpty { parts = fallback.parts }
    }

    public mutating func takeID() -> Int {
        nextID += 1
        return nextID - 1
    }

    /// A name not already used by another part: "Guitar", then "Guitar 2", and so on.
    public func freeName(_ wanted: String) -> String {
        let base = ProjectStore.safeName(wanted)
        let used = Set(parts.map { $0.name.lowercased() })
        if !used.contains(base.lowercased()) { return base }
        var number = 2
        while used.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }
}

public enum TakeStore {
    public static func folder(in song: URL) -> URL {
        return song.appendingPathComponent("Takes", isDirectory: true)
    }

    public static func load(song: URL) -> SongRecording {
        guard let data = try? Data(contentsOf: folder(in: song).appendingPathComponent("takes.json")),
              let saved = try? JSONDecoder().decode(SongRecording.self, from: data) else { return SongRecording() }
        return saved
    }

    public static func save(_ recording: SongRecording, song: URL) throws {
        let directory = folder(in: song)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(recording).write(to: directory.appendingPathComponent("takes.json"), options: .atomic)
    }

    /// The file a part plays from once its takes have been joined, lined up with the song's start.
    public static func mixFile(for part: Part, song: URL) -> URL {
        return folder(in: song).appendingPathComponent(part.name + ".wav")
    }

    /// A file name in `directory` that is not taken yet: "name.ext", then "name 2.ext".
    public static func freeFile(named name: String, ext: String, in directory: URL) -> URL {
        var candidate = directory.appendingPathComponent(name + "." + ext)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(name) \(number).\(ext)")
            number += 1
        }
        return candidate
    }
}

/// The arithmetic of recording, kept free of audio hardware so it can be tested.
public enum TakeMath {
    /// Where in the song a recording's first sample belongs.
    ///
    /// - Parameters:
    ///   - startPosition: the song position playback started from.
    ///   - elapsed: seconds from the moment that position was played to the first recorded
    ///     sample (negative when recording began during the count-in).
    ///   - latency: the delays of the output and input devices and the key shifter, which make
    ///     the performer hear the music late and the recording arrive later still.
    public static func fileStart(startPosition: Double, elapsed: Double, latency: Double) -> Double {
        return startPosition + elapsed - latency
    }

    /// Where playback should start so the performer gets a run-up before `punch`.
    public static func preRoll(punch: Double, bar: Double) -> (position: Double, countIn: Bool) {
        if punch < 0.05 { return (0, true) }
        return (max(0, punch - bar), false)
    }

    public struct Piece: Equatable {
        /// First frame in the song this piece covers.
        public var start: Int
        public var samples: [Float]

        public init(start: Int, samples: [Float]) {
            self.start = start
            self.samples = samples
        }
    }

    /// Lays pieces over each other in order. A later piece replaces what is under it, fading in
    /// and out over `fade` frames so the joins do not click.
    public static func assemble(_ pieces: [Piece], fade: Int) -> [Float] {
        let length = pieces.map { max(0, $0.start) + $0.samples.count }.max() ?? 0
        var result = [Float](repeating: 0, count: length)
        for piece in pieces where !piece.samples.isEmpty {
            let count = piece.samples.count
            let ramp = max(1, min(fade, count / 2))
            let origin = max(0, piece.start)
            for index in 0..<count {
                let edge = min(index, count - 1 - index)
                let weight = edge >= ramp ? 1 : Float(edge + 1) / Float(ramp + 1)
                result[origin + index] = result[origin + index] * (1 - weight) + piece.samples[index] * weight
            }
        }
        return result
    }

    /// The part of a take's file that is used, placed in the song.
    public static func piece(for take: Take, samples: [Float], rate: Double, nudge: Double) -> Piece? {
        let first = max(0, Int(((take.start - take.fileStart) * rate).rounded()))
        let last = min(samples.count, Int(((take.end - take.fileStart) * rate).rounded()))
        guard last > first else { return nil }
        var used = Array(samples[first..<last])
        var start = Int(((take.start + nudge) * rate).rounded())
        if start < 0 {
            // Nudged to before the song begins: the overhang is dropped.
            guard -start < used.count else { return nil }
            used.removeFirst(-start)
            start = 0
        }
        return Piece(start: start, samples: used)
    }

    /// The gain that brings the loudest sample to `target` (linear), never more than `limit`.
    /// Silence is left alone.
    public static func normalisingGain(peak: Float, target: Float = 0.708, limit: Float = 30) -> Float {
        guard peak > 0.0005 else { return 1 }
        return min(target / peak, limit)
    }

    /// Changes sample rate by straight-line interpolation: plain, and good enough for the rare
    /// take that was recorded at a different rate from the others.
    public static func resample(_ samples: [Float], from: Double, to: Double) -> [Float] {
        guard from > 0, to > 0, from != to, samples.count > 1 else { return samples }
        let count = Int((Double(samples.count) * to / from).rounded())
        var result = [Float](repeating: 0, count: count)
        let step = from / to
        for index in 0..<count {
            let position = Double(index) * step
            let low = min(Int(position), samples.count - 1)
            let high = min(low + 1, samples.count - 1)
            let fraction = Float(position - Double(low))
            result[index] = samples[low] * (1 - fraction) + samples[high] * fraction
        }
        return result
    }
}

/// Reading and writing whole audio files as plain numbers.
public enum AudioData {
    /// The file as one channel (the channels averaged) with its sample rate.
    public static func readMono(_ url: URL) throws -> (samples: [Float], rate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
            return ([], format.sampleRate)
        }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { return ([], format.sampleRate) }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            let source = channels[channel]
            for frame in 0..<frames { mono[frame] += source[frame] }
        }
        if channelCount > 1 {
            let scale = 1 / Float(channelCount)
            for frame in 0..<frames { mono[frame] *= scale }
        }
        return (mono, format.sampleRate)
    }

    /// Writes one channel to both sides of a 24-bit stereo WAV, replacing any file already there.
    public static func writeStereo(_ samples: [Float], rate: Double, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".wav")
        try write(samples, rate: rate, to: temporary)
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    private static func write(_ samples: [Float], rate: Double, to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        let chunk = 65_536
        var offset = 0
        while offset < samples.count {
            let count = min(chunk, samples.count - offset)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let channels = buffer.floatChannelData else { break }
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                for channel in 0..<Int(format.channelCount) {
                    channels[channel].assign(from: base + offset, count: count)
                }
            }
            try file.write(from: buffer)
            offset += count
        }
    }
}

/// Joins a part's included takes into the one file the deck and the export play.
public enum PartRenderer {
    /// Returns the file to play for this part, or nil when it has nothing to play.
    public static func render(
        _ part: Part,
        song: URL,
        nudgeMs: Int,
        bpm: Int = 100,
        drumSnap: Int = 0,
        drumKit: Int = 0,
        vocalTune: VocalTuneStyle = .off,
        songKey: MusicalKey = MusicalKey()
    ) throws -> URL? {
        let directory = TakeStore.folder(in: song)
        if let imported = part.imported {
            let url = directory.appendingPathComponent(imported)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if part.isDrums {
            var passes: [(start: Double, end: Double, hits: [DrumHit])] = []
            for take in part.takes where take.included {
                guard let data = try? Data(contentsOf: directory.appendingPathComponent(take.file)),
                      let hits = try? JSONDecoder().decode([DrumHit].self, from: data) else { continue }
                passes.append((take.start, take.end, hits))
            }
            let nudge = Double(nudgeMs) / 1000
            let joined = DrumKit.join(passes).map { DrumHit(time: $0.time + nudge, pad: $0.pad, velocity: $0.velocity) }
            let hits = DrumKit.snap(joined, bpm: bpm, division: drumSnap).filter { $0.time >= 0 }
            guard !hits.isEmpty else { return nil }
            let url = TakeStore.mixFile(for: part, song: song)
            try DrumKit.render(hits, to: url, kit: drumKit)
            return url
        }
        var rate = 0.0
        var pieces: [TakeMath.Piece] = []
        for take in part.takes where take.included {
            guard var audio = try? AudioData.readMono(directory.appendingPathComponent(take.file)), !audio.samples.isEmpty else { continue }
            if rate == 0 { rate = audio.rate }
            if audio.rate != rate {
                audio = (TakeMath.resample(audio.samples, from: audio.rate, to: rate), rate)
            }
            // Positions inside the file are still in the file's own (now converted) rate.
            if let piece = TakeMath.piece(for: take, samples: audio.samples, rate: rate, nudge: Double(nudgeMs) / 1000) {
                pieces.append(piece)
            }
        }
        guard !pieces.isEmpty else { return nil }
        var joined = TakeMath.assemble(pieces, fade: Int(rate * 0.03))
        let peak = joined.reduce(Float(0)) { max($0, abs($1)) }
        let gain = TakeMath.normalisingGain(peak: peak)
        if gain != 1 { for index in joined.indices { joined[index] *= gain } }
        let url = TakeStore.mixFile(for: part, song: song)
        try AudioData.writeStereo(joined, rate: rate, to: url)
        if part.isVocal && vocalTune != .off {
            try VocalAutoTuner.processFile(at: url, key: songKey, style: vocalTune)
        }
        return url
    }
}
