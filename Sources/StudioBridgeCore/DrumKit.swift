import AVFoundation
import Foundation

/// One pad hit, placed in the song.
public struct DrumHit: Codable, Equatable {
    /// Seconds from the start of the song.
    public var time: Double
    /// 0-based pad index.
    public var pad: Int
    public var velocity: UInt8

    public init(time: Double, pad: Int, velocity: UInt8) {
        self.time = time
        self.pad = pad
        self.velocity = velocity
    }
}

/// The built-in drum kit the pads play. The sounds come from the General MIDI set that ships
/// with macOS, so nothing has to be installed or downloaded.
public enum DrumKit {
    /// Pad 1 (bottom left) to pad 16 (top right): name and General MIDI drum note.
    public static let pads: [(name: String, note: UInt8)] = [
        ("Kick", 36), ("Snare", 38), ("Closed hat", 42), ("Open hat", 46),
        ("Low tom", 41), ("Mid tom", 45), ("High tom", 48), ("Crash", 49),
        ("Clap", 39), ("Rim", 37), ("Ride", 51), ("Cowbell", 56),
        ("Tambourine", 54), ("Shaker", 70), ("Claves", 75), ("Deep kick", 35),
    ]

    /// The kits in the macOS sound set that really differ from each other, by program number.
    public static let kits: [(name: String, program: Int, feel: String)] = [
        ("Standard", 0, "an all-round acoustic kit"),
        ("Power", 16, "a big, hard-hitting rock kit"),
        ("Electronic", 24, "punchy electronic drums for pop and dance"),
        ("808", 25, "deep, soft analogue drum machine sounds for hip-hop, R&B and trap"),
        ("Brush", 40, "quiet brushed drums for ballads and jazz"),
        ("Orchestral", 48, "concert percussion"),
    ]

    public static func kitName(_ program: Int) -> String {
        return kits.first { $0.program == program }?.name ?? "Standard"
    }

    /// Picks the built-in kit that best matches a song's vibe, genre, and tempo.
    public static func recommendedKit(for blueprint: VibeBlueprint) -> (program: Int, reason: String) {
        let text = [blueprint.title, blueprint.groove, blueprint.musicPrompt, blueprint.styleNotes ?? ""]
            .joined(separator: " ")
            .lowercased()

        if text.contains("808") || text.contains("trap") || text.contains("hip-hop") || text.contains("hip hop")
            || text.contains("r&b") || text.contains("rnb") || text.contains("neo-soul") || text.contains("lo-fi") || text.contains("lofi") {
            return (25, "808 kit matches the hip-hop / R&B / soul vibe")
        }
        if text.contains("synth") || text.contains("edm") || text.contains("house") || text.contains("dance")
            || text.contains("electronic") || text.contains("techno") || text.contains("disco") || text.contains("pop") {
            return (24, "Electronic kit matches the pop / synth / dance vibe")
        }
        if text.contains("rock") || text.contains("punk") || text.contains("metal") || text.contains("grunge")
            || text.contains("hard") || text.contains("heavy") || text.contains("anthem") {
            return (16, "Power kit matches the rock / driving vibe")
        }
        if text.contains("jazz") || text.contains("ballad") || text.contains("acoustic") || text.contains("folk")
            || text.contains("brush") || text.contains("soft") || text.contains("intimate") || blueprint.bpm <= 76 {
            return (40, "Brush kit matches the acoustic / ballad / jazz vibe")
        }
        if text.contains("orchestr") || text.contains("cinematic") || text.contains("epic") || text.contains("soundtrack") {
            return (48, "Orchestral kit matches the cinematic vibe")
        }
        return (0, "Standard acoustic kit fits this groove")
    }

    /// Maps a drum one-shot filename (from Maschine, Splice, Freesound, etc.) to a 0-based pad index.
    public static func matchPad(forFileName name: String) -> Int? {
        let lower = name.lowercased()
        if lower.contains("deep") && lower.contains("kick") || lower.contains("sub") && lower.contains("kick") || lower.contains("808") { return 15 }
        if lower.contains("kick") || lower.contains("bd_") || lower.hasPrefix("bd ") || lower == "bd" { return 0 }
        if lower.contains("snare") || lower.contains("sd_") || lower.hasPrefix("sd ") || lower == "sd" { return 1 }
        if lower.contains("open") && (lower.contains("hat") || lower.contains("hh")) || lower.contains("oh_") { return 3 }
        if lower.contains("hat") || lower.contains("hh") || lower.contains("ch_") { return 2 }
        if lower.contains("clap") || lower.contains("cp_") { return 8 }
        if lower.contains("rim") || lower.contains("sidestick") { return 9 }
        if lower.contains("crash") { return 7 }
        if lower.contains("ride") { return 10 }
        if lower.contains("low") && lower.contains("tom") || lower.contains("floor") { return 4 }
        if lower.contains("high") && lower.contains("tom") || lower.contains("hi") && lower.contains("tom") { return 6 }
        if lower.contains("tom") { return 5 }
        if lower.contains("cowbell") { return 11 }
        if lower.contains("tamb") { return 12 }
        if lower.contains("shaker") || lower.contains("cabasa") { return 13 }
        if lower.contains("clave") || lower.contains("woodblock") { return 14 }
        return nil
    }

    public static let soundBank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")

    public static var isAvailable: Bool {
        return FileManager.default.fileExists(atPath: soundBank.path)
    }

    static func load(into sampler: AVAudioUnitSampler, program: Int = 0) throws {
        let known = kits.contains { $0.program == program } ? program : 0
        try sampler.loadSoundBankInstrument(at: soundBank, program: UInt8(known),
                                            bankMSB: UInt8(kAUSampler_DefaultPercussionBankMSB),
                                            bankLSB: UInt8(kAUSampler_DefaultBankLSB))
    }

    /// Moves each hit to the nearest step of the beat grid. `division` is steps per beat
    /// (2 = eighth notes, 4 = sixteenths); 0 leaves the hits as played.
    public static func snap(_ hits: [DrumHit], bpm: Int, division: Int) -> [DrumHit] {
        guard division > 0, bpm > 0 else { return hits }
        let step = 60.0 / Double(bpm) / Double(division)
        return hits.map { hit in
            var moved = hit
            moved.time = max(0, (hit.time / step).rounded() * step)
            return moved
        }
    }

    /// A one-bar pattern repeated for `seconds`, as hits. Steps are sixteenth notes, 0...15.
    public static func repeated(_ lanes: [(pad: Int, steps: [Int])], bpm: Int, seconds: Double) -> [DrumHit] {
        let step = 60.0 / Double(max(bpm, 1)) / 4
        let bar = step * 16
        guard bar > 0, seconds > 0 else { return [] }
        var hits: [DrumHit] = []
        var start = 0.0
        while start < seconds - 0.01 {
            for lane in lanes {
                for index in lane.steps where index >= 0 && index < 16 && start + Double(index) * step < seconds {
                    // The first beat of each bar is played a little harder, as a drummer would.
                    hits.append(DrumHit(time: start + Double(index) * step, pad: lane.pad, velocity: index % 4 == 0 ? 110 : 88))
                }
            }
            start += bar
        }
        return hits.sorted { $0.time < $1.time }
    }

    /// Joins passes in order: a later pass replaces the earlier hits inside the stretch it covers.
    public static func join(_ passes: [(start: Double, end: Double, hits: [DrumHit])]) -> [DrumHit] {
        var result: [DrumHit] = []
        for pass in passes {
            result.removeAll { $0.time >= pass.start && $0.time < pass.end }
            result.append(contentsOf: pass.hits)
        }
        return result.sorted { $0.time < $1.time }
    }

    /// Plays the hits through the kit into a WAV file, faster than real time.
    /// When `exactDuration` is provided, the file ends on that exact length for seamless bar-aligned looping.
    public static func render(_ hits: [DrumHit], to url: URL, kit: Int = 0, exactDuration: Double? = nil) throws {
        guard isAvailable else { throw ServiceError("This Mac's built-in drum sounds could not be found.") }
        let ordered = hits.filter { $0.pad >= 0 && $0.pad < pads.count && $0.time >= 0 }.sorted { $0.time < $1.time }
        guard let last = ordered.last else { throw ServiceError("There are no drum hits to play.") }
        let rate = Mixdown.sampleRate
        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        engine.attach(sampler)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 256)
        engine.connect(sampler, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { engine.stop() }
        try load(into: sampler, program: kit)

        let temporary = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".wav")
        do {
            let file = try AVAudioFile(forWriting: temporary, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 256) else {
                throw ServiceError("The drums could not get memory to work in.")
            }
            let durationSeconds = exactDuration.map { max($0, 0.25) } ?? (last.time + 3)
            let total = AVAudioFramePosition(durationSeconds * rate)
            var next = 0
            while engine.manualRenderingSampleTime < total {
                let blockEnd = Double(engine.manualRenderingSampleTime + 256) / rate
                while next < ordered.count, ordered[next].time < blockEnd {
                    sampler.startNote(pads[ordered[next].pad].note, withVelocity: min(max(ordered[next].velocity, 1), 127), onChannel: 0)
                    next += 1
                }
                let wanted = AVAudioFrameCount(min(256, total - engine.manualRenderingSampleTime))
                if try engine.renderOffline(wanted, to: buffer) == .success {
                    try file.write(from: buffer)
                } else {
                    throw ServiceError("The drums could not be played into a file.")
                }
            }
        }
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }
}
