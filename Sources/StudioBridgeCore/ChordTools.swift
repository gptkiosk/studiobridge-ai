import Combine
import Foundation

/// Writes a chord progression as a standard MIDI file that Ableton Live accepts by drag and drop.
public enum MIDIFileWriter {
    static let ticksPerBeat = 480

    public static func data(chords: [VibeBlueprint.Chord], bpm: Int, channel: UInt8 = 1, velocity: UInt8 = 88) -> Data {
        var track: [UInt8] = []
        // Tempo, in microseconds per beat.
        let tempo = 60_000_000 / max(bpm, 1)
        track += [0x00, 0xFF, 0x51, 0x03, UInt8((tempo >> 16) & 0xFF), UInt8((tempo >> 8) & 0xFF), UInt8(tempo & 0xFF)]

        let status = channel - 1
        for chord in chords {
            for note in chord.notes {
                track += [0x00, 0x90 | status, note, velocity]
            }
            let length = Int((chord.beats * Double(ticksPerBeat)).rounded())
            for (index, note) in chord.notes.enumerated() {
                track += variableLength(index == 0 ? length : 0) + [0x80 | status, note, 0]
            }
        }
        track += [0x00, 0xFF, 0x2F, 0x00]   // end of track

        var file: [UInt8] = Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, UInt8(ticksPerBeat >> 8), UInt8(ticksPerBeat & 0xFF)]
        file += Array("MTrk".utf8) + bigEndian(UInt32(track.count)) + track
        return Data(file)
    }

    static func variableLength(_ value: Int) -> [UInt8] {
        var remaining = max(value, 0)
        var bytes = [UInt8(remaining & 0x7F)]
        remaining >>= 7
        while remaining > 0 {
            bytes.insert(UInt8(remaining & 0x7F) | 0x80, at: 0)
            remaining >>= 7
        }
        return bytes
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        return [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }
}

/// Plays a chord progression in time, either on the piano's own speakers or into Live.
/// Main thread only.
public final class ChordPlayer: ObservableObject {
    public enum Target {
        case piano, live
    }

    /// The chord sounding now, for highlighting; nil when stopped.
    @Published public private(set) var playingIndex: Int?

    private let midi: MIDIManager
    private var sounding: [UInt8] = []
    private var target = Target.piano
    private var channel: UInt8 = 1
    private var run = 0

    public init(midi: MIDIManager) {
        self.midi = midi
    }

    /// Plays a single-note melody, one note per half beat. Uses the piano when it is connected
    /// and Live otherwise.
    public func play(melody notes: [UInt8], bpm: Int) {
        let steps = notes.map { VibeBlueprint.Chord(symbol: "", notes: [$0], beats: 0.5) }
        play(steps, bpm: bpm, target: midi.pianoName == nil ? .live : .piano)
    }

    /// Returns false if the piano was asked for but is not connected.
    @discardableResult
    public func play(_ chords: [VibeBlueprint.Chord], bpm: Int, target: Target, channel: UInt8 = 1) -> Bool {
        stop()
        guard !chords.isEmpty else { return true }
        if target == .piano && midi.pianoName == nil { return false }
        self.target = target
        self.channel = channel
        run += 1
        step(0, of: chords, secondsPerBeat: 60.0 / Double(max(bpm, 1)), run: run)
        return true
    }

    public func stop() {
        run += 1
        release()
        playingIndex = nil
    }

    private func step(_ index: Int, of chords: [VibeBlueprint.Chord], secondsPerBeat: Double, run: Int) {
        guard run == self.run else { return }
        release()
        guard index < chords.count else {
            playingIndex = nil
            return
        }
        let chord = chords[index]
        playingIndex = index
        sounding = chord.notes
        send(chord.notes.map { .noteOn(channel: channel, note: $0, velocity: 84) })
        DispatchQueue.main.asyncAfter(deadline: .now() + chord.beats * secondsPerBeat) { [weak self] in
            self?.step(index + 1, of: chords, secondsPerBeat: secondsPerBeat, run: run)
        }
    }

    private func release() {
        guard !sounding.isEmpty else { return }
        send(sounding.map { .noteOff(channel: channel, note: $0, velocity: 0) })
        sounding = []
    }

    private func send(_ messages: [MIDIMessage]) {
        switch target {
        case .piano: messages.forEach { midi.sendToPiano($0) }
        case .live: midi.sendToKeysPort(messages)
        }
    }
}

/// Song folders under ~/Music/StudioBridge/Projects.
public enum ProjectStore {
    public static var defaultRoot: URL {
        let music = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
        return music.appendingPathComponent("StudioBridge/Projects", isDirectory: true)
    }

    /// A title made safe to use as a folder or file name.
    public static func safeName(_ title: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t").union(.controlCharacters)
        let cleaned = title.components(separatedBy: banned).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? "Untitled" : String(cleaned.prefix(60))
    }

    public static func chordsFile(in folder: URL) -> URL {
        return folder.appendingPathComponent("Chords.mid")
    }

    /// Writes blueprint.json, Chords.mid and Lyrics.txt, and returns the song's folder.
    @discardableResult
    public static func save(_ blueprint: VibeBlueprint, lyrics: String, root: URL = ProjectStore.defaultRoot) throws -> URL {
        let folder = root.appendingPathComponent(safeName(blueprint.title), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(blueprint).write(to: folder.appendingPathComponent("blueprint.json"), options: .atomic)
        try MIDIFileWriter.data(chords: blueprint.chords, bpm: blueprint.bpm).write(to: chordsFile(in: folder), options: .atomic)
        try saveLyrics(lyrics, in: folder)
        return folder
    }

    public static func saveGuide(_ guide: SingingGuide, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(guide).write(to: folder.appendingPathComponent("Singing guide.json"), options: .atomic)
    }

    public static func loadGuide(in folder: URL) -> SingingGuide? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Singing guide.json")) else { return nil }
        return try? JSONDecoder().decode(SingingGuide.self, from: data)
    }

    public static func saveLyrics(_ lyrics: String, in folder: URL) throws {
        try Data(lyrics.utf8).write(to: folder.appendingPathComponent("Lyrics.txt"), options: .atomic)
    }

    public static func load(_ folder: URL) -> (blueprint: VibeBlueprint, lyrics: String)? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("blueprint.json")),
              let blueprint = try? JSONDecoder().decode(VibeBlueprint.self, from: data) else { return nil }
        let lyrics = (try? String(contentsOf: folder.appendingPathComponent("Lyrics.txt"), encoding: .utf8)) ?? blueprint.lyricsText
        return (blueprint, lyrics)
    }
}
