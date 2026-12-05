import Foundation

/// An original song starting point written by the AI: tempo, key, a playable chord progression,
/// starter lyrics and a prompt for the backing-track generator. It borrows a reference song's
/// general feel only; the prompt forbids reusing its lyrics, melody or exact chords.
public struct VibeBlueprint: Codable, Equatable {
    public struct Chord: Codable, Equatable {
        public var symbol: String
        /// MIDI note numbers, 60 = middle C.
        public var notes: [UInt8]
        public var beats: Double

        public init(symbol: String, notes: [UInt8], beats: Double) {
            self.symbol = symbol
            self.notes = notes
            self.beats = beats
        }
    }

    public struct Section: Codable, Equatable {
        public var name: String
        public var lines: [String]

        public init(name: String, lines: [String]) {
            self.name = name
            self.lines = lines
        }
    }

    public var title: String
    public var bpm: Int
    public var key: MusicalKey
    public var groove: String
    public var chords: [Chord]
    public var sections: [Section]
    public var musicPrompt: String
    /// The model's description of how songs like the reference are written. Optional so that
    /// songs saved by earlier builds still open.
    public var styleNotes: String?
    /// "Title by Artist (genre, year)" of the style reference, kept for later rewrites.
    public var reference: String?
    /// What the user said the song should be about.
    public var theme: String?
    /// Exact musical description of a musician-recorded instrument hook (piano, drums, or guitar), if provided.
    public var hookDescription: String?
    /// Filename of the saved actual recorded hook WAV inside the song project folder, if kept.
    public var hookAudioFile: String?
    /// Instrument used to record the hook, if any.
    public var hookInstrument: HookInstrument?
    /// Whether to use hook notes as a prompt hint, layer the actual hook audio, or both.
    public var hookUsageMode: HookUsageMode?

    public init(title: String, bpm: Int, key: MusicalKey, groove: String, chords: [Chord], sections: [Section], musicPrompt: String) {
        self.title = title
        self.bpm = bpm
        self.key = key
        self.groove = groove
        self.chords = chords
        self.sections = sections
        self.musicPrompt = musicPrompt
    }

    /// The lyrics as editable text, with `[Section]` headers.
    public var lyricsText: String {
        return sections.map { "[\($0.name)]\n" + $0.lines.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    public var totalBeats: Double {
        return chords.reduce(0) { $0 + $1.beats }
    }

    // MARK: Reading the model's reply

    /// Turns the model's reply into a blueprint. Models often wrap JSON in prose or code fences
    /// and are loose with types, so this takes the outermost `{...}` and cleans every field.
    public static func parse(reply: String) throws -> VibeBlueprint {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)),
              let json = object as? [String: Any] else {
            throw ServiceError("The AI's answer was not in the expected format. Try again, or choose a different model.", retryable: true)
        }

        let chords: [Chord] = (json["chords"] as? [[String: Any]] ?? []).compactMap { item in
            let notes = (item["notes"] as? [Any] ?? []).compactMap { number($0) }.filter { $0 >= 0 && $0 <= 127 }.map { UInt8($0) }
            guard !notes.isEmpty else { return nil }
            let beats = min(max(number(item["beats"]) ?? 4, 0.5), 16)
            return Chord(symbol: text(item["symbol"]) ?? "?", notes: Array(notes.prefix(8)), beats: beats)
        }
        let sections: [Section] = (json["sections"] as? [[String: Any]] ?? []).compactMap { item in
            let lines = (item["lines"] as? [Any] ?? []).compactMap { text($0) }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { return nil }
            return Section(name: text(item["name"]) ?? "Verse", lines: lines)
        }
        guard !chords.isEmpty || !sections.isEmpty else {
            throw ServiceError("The AI's answer had no chords or lyrics in it. Try again, or choose a different model.", retryable: true)
        }

        var blueprint = VibeBlueprint(
            title: text(json["title"]) ?? "Untitled",
            bpm: min(max(Int((number(json["bpm"]) ?? 100).rounded()), 40), 240),
            key: MusicalKey(root: root(text(json["keyRoot"]) ?? "C"), scale: scale(text(json["scale"]) ?? "major")),
            groove: text(json["groove"]) ?? "",
            chords: Array(chords.prefix(32)),
            sections: sections,
            musicPrompt: text(json["musicPrompt"]) ?? ""
        )
        blueprint.styleNotes = text(json["styleNotes"])
        return blueprint
    }

    /// Reads a lyrics-only answer: `{"sections": [...]}`.
    public static func parseLyrics(reply: String) throws -> String {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let json = (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [String: Any] else {
            throw ServiceError("The AI's lyrics were not in the expected format. Try again, or choose a different model.", retryable: true)
        }
        let sections: [Section] = (json["sections"] as? [[String: Any]] ?? []).compactMap { item in
            let lines = (item["lines"] as? [Any] ?? []).compactMap { text($0) }
            return lines.isEmpty ? nil : Section(name: text(item["name"]) ?? "Verse", lines: lines)
        }
        guard sections.reduce(0, { $0 + $1.lines.count }) >= 4 else {
            throw ServiceError("The AI sent back too few lines. Try again, or choose a different model.", retryable: true)
        }
        return VibeBlueprint(title: "", bpm: 100, key: MusicalKey(), groove: "", chords: [], sections: sections, musicPrompt: "").lyricsText
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func text(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "A", "Bb", "F#", "a minor" ... to 0-11.
    static func root(_ name: String) -> Int {
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        let upper = name.trimmingCharacters(in: .whitespaces)
        guard let first = upper.first, let base = letters[Character(first.uppercased())] else { return 0 }
        let rest = upper.dropFirst()
        if rest.hasPrefix("#") || rest.hasPrefix("♯") { return (base + 1) % 12 }
        if rest.hasPrefix("b") || rest.hasPrefix("♭") { return (base + 11) % 12 }
        return base
    }

    static func scale(_ name: String) -> ScaleKind {
        let lowered = name.lowercased()
        if lowered.contains("blues") { return .blues }
        if lowered.contains("pent") { return lowered.contains("min") ? .minorPentatonic : .majorPentatonic }
        if lowered.contains("dorian") { return .dorian }
        if lowered.contains("mixo") { return .mixolydian }
        if lowered.contains("min") || lowered.contains("aeolian") { return .minor }
        return .major
    }
}

/// Lyrics split into sections for the teleprompter.
public struct LyricSheet: Equatable {
    private static func isLabel(_ line: String) -> Bool {
        return line.hasPrefix("[") && line.hasSuffix("]") && line.count > 2
    }

    /// The text with lyric line number `id` (as numbered by `lines`) replaced.
    public static func replacing(line id: Int, with replacement: String, in text: String) -> String {
        var rows = text.components(separatedBy: "\n")
        var count = 0
        for index in rows.indices {
            let trimmed = rows[index].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isLabel(trimmed) { continue }
            if count == id {
                rows[index] = replacement
                break
            }
            count += 1
        }
        return rows.joined(separator: "\n")
    }

    public struct Line: Identifiable, Equatable {
        public let id: Int
        public let text: String
        /// Index into `sections`.
        public let section: Int
    }

    public struct SectionMark: Identifiable, Equatable {
        public let id: Int
        public let name: String
        /// The id of the section's first line, or nil for an empty section.
        public let firstLine: Int?
    }

    public let sections: [SectionMark]
    public let lines: [Line]

    /// Reads plain text where a line like `[Chorus]` starts a new section.
    public init(text: String) {
        var names: [String] = []
        var firsts: [Int?] = []
        var lines: [Line] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if LyricSheet.isLabel(line) {
                names.append(String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces))
                firsts.append(nil)
                continue
            }
            if names.isEmpty {
                names.append("Lyrics")
                firsts.append(nil)
            }
            if firsts[names.count - 1] == nil { firsts[names.count - 1] = lines.count }
            lines.append(Line(id: lines.count, text: line, section: names.count - 1))
        }
        self.lines = lines
        self.sections = names.enumerated().map { SectionMark(id: $0.offset, name: $0.element, firstLine: firsts[$0.offset]) }
    }
}
