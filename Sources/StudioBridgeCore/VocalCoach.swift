import Foundation

/// The singer's comfortable range, so guide melodies sit where they can actually be sung.
public enum VoiceRange: String, Codable, CaseIterable {
    case low, medium, high

    public var title: String {
        switch self {
        case .low: return "Low voice"
        case .medium: return "Medium voice"
        case .high: return "High voice"
        }
    }

    /// Lowest and highest MIDI notes for guide melodies (60 = middle C).
    public var notes: ClosedRange<UInt8> {
        switch self {
        case .low: return 43...62       // G below the bass staff up to D above middle C
        case .medium: return 48...67    // C below middle C up to G above it
        case .high: return 55...76      // G below middle C up to E an octave above
        }
    }
}

/// Per-line singing directions written by the AI: how to deliver each line and a simple guide
/// melody in the song's key.
public struct SingingGuide: Codable, Equatable {
    public struct Line: Codable, Equatable {
        public var text: String
        /// A short direction, for example "soft and breathy, hold the last word".
        public var cue: String
        /// A guide melody as MIDI notes, roughly one per syllable.
        public var notes: [UInt8]

        public init(text: String, cue: String, notes: [UInt8]) {
            self.text = text
            self.cue = cue
            self.notes = notes
        }

        /// Note names without octaves, for reading along.
        public var noteNames: String {
            return notes.map { MusicalKey.rootNames[Int($0) % 12] }.joined(separator: " ")
        }
    }

    /// General advice on style, range and whether to shift the key.
    public var overall: String
    public var lines: [Line]

    public init(overall: String, lines: [Line]) {
        self.overall = overall
        self.lines = lines
    }

    /// The guidance for a lyric line. Matching ignores case, spacing and punctuation, so small
    /// edits keep their guidance; a rewritten line has none until the guide is made again.
    public func entry(for lyric: String) -> Line? {
        let wanted = SingingGuide.normalize(lyric)
        guard !wanted.isEmpty else { return nil }
        return lines.first { SingingGuide.normalize($0.text) == wanted }
    }

    static func normalize(_ text: String) -> String {
        return String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    public static func parse(reply: String, range: ClosedRange<UInt8>) throws -> SingingGuide {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let json = (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [String: Any] else {
            throw ServiceError("The AI's singing guide was not in the expected format. Try again, or choose a different model.", retryable: true)
        }
        let lines: [Line] = (json["lines"] as? [[String: Any]] ?? []).compactMap { item in
            guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            let notes = (item["notes"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                .map { fold($0, into: range) }
            return Line(text: text, cue: (item["cue"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), notes: Array(notes.prefix(24)))
        }
        guard !lines.isEmpty else {
            throw ServiceError("The AI's singing guide had no lines in it. Try again, or choose a different model.", retryable: true)
        }
        return SingingGuide(overall: (json["overall"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines), lines: lines)
    }

    /// Moves a note by whole octaves until it sits in the singer's range.
    static func fold(_ note: Int, into range: ClosedRange<UInt8>) -> UInt8 {
        var value = min(max(note, 0), 127)
        while value < Int(range.lowerBound) { value += 12 }
        while value > Int(range.upperBound) { value -= 12 }
        return UInt8(min(max(value, Int(range.lowerBound)), 127))
    }
}

/// The AI requests behind the Lyrics tab: singing guidance and line rewrites.
public enum VocalCoach {
    public enum Rewrite: String, CaseIterable {
        case fresh, rhyme, simpler

        public var title: String {
            switch self {
            case .fresh: return "Rewrite this line"
            case .rhyme: return "Make it rhyme with the line above"
            case .simpler: return "Use simpler words"
            }
        }

        var instruction: String {
            switch self {
            case .fresh: return "Write a fresh alternative that says something similar in a new way."
            case .rhyme: return "Rewrite it so its last word rhymes with the last word of the previous line."
            case .simpler: return "Rewrite it with shorter, simpler, easier-to-sing words."
            }
        }
    }

    static let guideSystem = """
    You are a patient vocal coach for a beginner singer. You are given a song's key, tempo, chords \
    and lyrics. For every lyric line, give a short singing direction and a simple, singable guide \
    melody.

    Answer with one JSON object and nothing else, in exactly this shape:
    {
      "overall": "two or three sentences: the vocal style, where to breathe, and whether this singer should move the key up or down",
      "lines": [{"text": "the lyric line exactly as given", "cue": "soft and breathy, lift on the last word", "notes": [57, 60, 62, 60]}]
    }

    Rules:
    - Include every lyric line once, in order, with its text copied exactly. Skip section labels.
    - "cue" is at most twelve words of plain advice: volume, mood, which word to stress or hold, where to breathe.
    - "notes" are MIDI note numbers (60 is middle C), about one per syllable, using only notes of the song's scale, \
    moving mostly by step, and staying inside the singer's range that you are given.
    - Give the chorus a higher, stronger melody than the verses.
    - Write an original melody. Do not reproduce the melody of any existing song.
    """

    public static func guidePrompt(blueprint: VibeBlueprint, lyrics: String, voice: VoiceRange) -> String {
        return [
            "Key: \(blueprint.key.title). Tempo: \(blueprint.bpm) BPM.",
            "Chords: " + blueprint.chords.map { $0.symbol }.joined(separator: " - ") + ".",
            "Singer: \(voice.title.lowercased()). Keep every note between MIDI \(voice.notes.lowerBound) and \(voice.notes.upperBound).",
            "Lyrics:",
            lyrics.trimmingCharacters(in: .whitespacesAndNewlines),
        ].joined(separator: "\n")
    }

    static let rewriteSystem = """
    You help a beginner songwriter improve one line of their own original lyrics. Answer with the \
    new line only: one line, no quotation marks, no explanation, no section label. Keep roughly the \
    same number of syllables so it still fits the melody. Never quote or imitate existing songs.
    """

    public static func rewritePrompt(line: String, previous: String?, section: String, style: Rewrite) -> String {
        var parts = ["Section: \(section)."]
        if let previous = previous, !previous.isEmpty { parts.append("Previous line: \(previous)") }
        parts.append("Line to change: \(line)")
        parts.append(style.instruction)
        return parts.joined(separator: "\n")
    }

    /// The first real line of the model's reply, without wrapping quotes or list markers.
    public static func cleanLine(_ reply: String) throws -> String {
        for raw in reply.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'`*"))
            if line.hasPrefix("- ") { line = String(line.dropFirst(2)) }
            line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || (line.hasPrefix("[") && line.hasSuffix("]")) { continue }
            return String(line.prefix(200))
        }
        throw ServiceError("The AI did not send a new line. Try again, or choose a different model.", retryable: true)
    }
}
