import Combine
import Foundation

/// A drum part to learn: which kit suits the song, a few one-bar patterns from easy to full,
/// and how to practise them.
public struct DrumLesson: Codable, Equatable {
    public struct Lane: Codable, Equatable {
        /// 0-based pad index.
        public var pad: Int
        /// Sixteenth-note steps in the bar that this pad is hit on, 0...15.
        public var steps: [Int]
    }

    public struct Pattern: Codable, Equatable {
        public var name: String
        public var tip: String
        public var lanes: [Lane]

        /// The pads hit on one step.
        public func pads(at step: Int) -> Set<Int> {
            return Set(lanes.filter { $0.steps.contains(step) }.map { $0.pad })
        }

        public var usedPads: Set<Int> {
            return Set(lanes.map { $0.pad })
        }
    }

    /// A program number from `DrumKit.kits`.
    public var kit: Int
    public var why: String
    public var patterns: [Pattern]
    public var practice: [String]
}

/// A piano part to learn: what each hand plays on every chord of the progression.
public struct PianoLesson: Codable, Equatable {
    public struct Bar: Codable, Equatable {
        public var chord: String
        public var left: [UInt8]
        public var right: [UInt8]
        /// Sixteenth-note steps on which the right hand plays, counted from the start of the chord.
        public var steps: [Int]
        /// How long the chord lasts, in beats.
        public var beats: Double

        public var stepCount: Int {
            return max(1, Int((beats * 4).rounded()))
        }
    }

    public var style: String
    public var bars: [Bar]
    public var practice: [String]
}

public struct Lesson: Codable, Equatable {
    public var drums: DrumLesson?
    public var piano: PianoLesson?

    public init(drums: DrumLesson? = nil, piano: PianoLesson? = nil) {
        self.drums = drums
        self.piano = piano
    }
}

/// The AI requests behind the Learn tab, and reading their answers.
public enum Coach {
    static let drumSystem = """
    You are a patient drum teacher writing a part for a beginner who plays sixteen pads with two \
    fingers. You write parts that suit the song and that a beginner can really learn. Reply with \
    one JSON object and nothing else.
    """

    public static func drumPrompt(for song: VibeBlueprint) -> String {
        let pads = DrumKit.pads.enumerated().map { "\($0.offset + 1) \($0.element.name)" }.joined(separator: ", ")
        let kits = DrumKit.kits.map { "\($0.name) (\($0.feel))" }.joined(separator: "; ")
        return """
        Song: "\(song.title)", \(song.bpm) BPM, \(song.key.title), 4/4.
        Feel: \(song.groove)
        \(song.styleNotes.map { "Style: " + $0 } ?? "")

        Pads (number and sound): \(pads).
        Kits to choose from: \(kits).

        Write a drum part for this song as JSON:
        {"kit": "<one kit name>", "why": "<one sentence: why this kit and feel suit the song>",
         "patterns": [{"name": "<short name>", "tip": "<one sentence on how to play it>",
                       "lanes": [{"pad": <pad number>, "steps": [<steps>]}]}],
         "practice": ["<step>", "<step>", "<step>"]}

        Rules:
        - A pattern is one bar of sixteen steps (sixteenth notes), numbered 1 to 16. Beats fall on 1, 5, 9 and 13.
        - Give three or four patterns in this order: "Start here" (kick and snare only, very easy), \
        "Main groove" (add a hat or shaker), "Chorus" (a little busier or bigger), and "Fill" (one bar \
        that leads into a new section).
        - At most five pads in a pattern. Every pattern must fit the feel described above.
        - "practice" is three to five short steps for learning the part, in plain words.
        """
    }

    public static func parseDrums(_ reply: String) throws -> DrumLesson {
        let json = try object(in: reply, what: "drum part")
        let patterns: [DrumLesson.Pattern] = (json["patterns"] as? [[String: Any]] ?? []).compactMap { item in
            var lanes: [Int: Set<Int>] = [:]
            for lane in item["lanes"] as? [[String: Any]] ?? [] {
                guard let pad = (lane["pad"] as? NSNumber)?.intValue, pad >= 1, pad <= DrumKit.pads.count else { continue }
                let steps = (lane["steps"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }.filter { $0 >= 1 && $0 <= 16 }
                lanes[pad - 1, default: []].formUnion(steps.map { $0 - 1 })
            }
            let kept = lanes.filter { !$0.value.isEmpty }.map { DrumLesson.Lane(pad: $0.key, steps: $0.value.sorted()) }.sorted { $0.pad < $1.pad }
            guard !kept.isEmpty else { return nil }
            return DrumLesson.Pattern(name: text(item["name"]).isEmpty ? "Pattern" : text(item["name"]), tip: text(item["tip"]), lanes: Array(kept.prefix(6)))
        }
        guard !patterns.isEmpty else {
            throw ServiceError("The AI's drum part had no playable patterns in it. Try again, or choose a different model.", retryable: true)
        }
        let wanted = text(json["kit"]).lowercased()
        let kit = DrumKit.kits.first { wanted.contains($0.name.lowercased()) }?.program ?? 0
        return DrumLesson(kit: kit, why: text(json["why"]), patterns: Array(patterns.prefix(6)), practice: strings(json["practice"]))
    }

    static let pianoSystem = """
    You are a patient piano teacher writing an accompaniment part for a beginner. You write parts \
    that sound good with the song and that a beginner can really learn. Reply with one JSON object \
    and nothing else.
    """

    public static func pianoPrompt(for song: VibeBlueprint) -> String {
        let chords = song.chords.map { "\($0.symbol) (\(Int($0.beats)) beats, notes \($0.notes.map { String($0) }.joined(separator: " ")))" }.joined(separator: ", ")
        return """
        Song: "\(song.title)", \(song.bpm) BPM, \(song.key.title), 4/4.
        Feel: \(song.groove)
        Chord progression, repeating: \(chords)

        Write a piano part for this progression as JSON, with one entry per chord, in order:
        {"style": "<one sentence: how the part should feel and sound>",
         "bars": [{"chord": "<symbol>", "left": [<MIDI notes>], "right": [<MIDI notes>], "steps": [<steps>]}],
         "practice": ["<step>", "<step>", "<step>"]}

        Rules:
        - MIDI note 60 is middle C. Left hand: one or two notes between 36 and 59 (the root, perhaps with a fifth). \
        Right hand: three or four notes between 55 and 84, voiced so each chord is close to the one before.
        - "steps" says when the right hand plays, in sixteenth notes counted from 1 at the start of the chord \
        (a four-beat chord has steps 1 to 16). The left hand plays once, on step 1. Choose a rhythm that fits the feel.
        - "practice" is three to five short steps for learning the part, in plain words.
        """
    }

    public static func parsePiano(_ reply: String, song: VibeBlueprint) throws -> PianoLesson {
        let json = try object(in: reply, what: "piano part")
        func notes(_ value: Any?, in range: ClosedRange<Int>, limit: Int) -> [UInt8] {
            let found = (value as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }.filter { range.contains($0) }
            return Array(Set(found)).sorted().prefix(limit).map { UInt8($0) }
        }
        var bars: [PianoLesson.Bar] = []
        for (index, item) in (json["bars"] as? [[String: Any]] ?? []).enumerated() {
            let source = song.chords.indices.contains(index) ? song.chords[index] : nil
            let beats = source?.beats ?? 4
            var right = notes(item["right"], in: 48...96, limit: 5)
            if right.isEmpty { right = source?.notes ?? [] }
            guard !right.isEmpty else { continue }
            var left = notes(item["left"], in: 24...64, limit: 2)
            if left.isEmpty, let lowest = right.first { left = [lowest >= 36 ? lowest - 12 : lowest] }
            let count = max(1, Int((beats * 4).rounded()))
            var steps = Array(Set((item["steps"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }.filter { $0 >= 1 && $0 <= count }.map { $0 - 1 })).sorted()
            if steps.isEmpty { steps = [0] }
            let symbol = text(item["chord"])
            bars.append(PianoLesson.Bar(chord: symbol.isEmpty ? (source?.symbol ?? "Chord \(index + 1)") : symbol, left: left, right: right, steps: steps, beats: beats))
        }
        guard !bars.isEmpty else {
            throw ServiceError("The AI's piano part had no playable chords in it. Try again, or choose a different model.", retryable: true)
        }
        return PianoLesson(style: text(json["style"]), bars: Array(bars.prefix(16)), practice: strings(json["practice"]))
    }

    private static func object(in reply: String, what: String) throws -> [String: Any] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let json = (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [String: Any] else {
            throw ServiceError("The AI's \(what) was not in the expected format. Try again, or choose a different model.", retryable: true)
        }
        return json
    }

    private static func text(_ value: Any?) -> String {
        return (value as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func strings(_ value: Any?) -> [String] {
        return Array((value as? [Any] ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(6))
    }

    public static func load(song: URL) -> Lesson {
        guard let data = try? Data(contentsOf: song.appendingPathComponent("Coach.json")),
              let lesson = try? JSONDecoder().decode(Lesson.self, from: data) else { return Lesson() }
        return lesson
    }

    public static func save(_ lesson: Lesson, song: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(lesson).write(to: song.appendingPathComponent("Coach.json"), options: .atomic)
    }
}

/// The Learn screen's state: the lesson for the open song, and a step player that shows (and,
/// when asked, plays) a pattern in time so it can be followed on the pads or the keys.
public final class CoachSession: ObservableObject {
    public enum Status: Equatable {
        case idle
        case working(String)
        case failed(String)
        case done(String)
    }

    public enum Playing: Equatable {
        case drums(Int)
        case piano
    }

    @Published public private(set) var lesson = Lesson()
    @Published public private(set) var status = Status.idle
    @Published public private(set) var playing: Playing?
    /// The step being played now, within the bar (drums) or the chord (piano).
    @Published public private(set) var step = 0
    /// Which chord of the piano part is current.
    @Published public private(set) var bar = 0
    /// Pads to hit on this step.
    @Published public private(set) var litPads: Set<Int> = []
    /// Keys of the current chord.
    @Published public private(set) var litKeys: Set<UInt8> = []
    /// Whether the app plays the part (listen) or only shows it (play along).
    @Published public var demonstrate = true
    /// Practice speed as a percentage of the song's tempo.
    @Published public private(set) var speed = 100

    /// Plays a pad of the drum kit: 0-based pad index and velocity.
    public var onDrum: ((Int, UInt8) -> Void)?
    /// Sends a note to the piano.
    public var onPiano: ((MIDIMessage) -> Void)?
    /// Called with the pads to light whenever they change.
    public var onPads: ((Set<Int>) -> Void)?
    /// The song's tempo.
    public var tempo: () -> Int = { 100 }

    private let session: SongSession
    private var folder: URL?
    private var timer: Timer?
    private var sounding: [UInt8] = []
    private var request = 0

    public init(session: SongSession) {
        self.session = session
    }

    public var isWorking: Bool {
        if case .working = status { return true }
        return false
    }

    public func setFolder(_ url: URL?) {
        guard url != folder else { return }
        stop()
        folder = url
        request += 1
        status = .idle
        lesson = url.map { Coach.load(song: $0) } ?? Lesson()
    }

    private func store() {
        guard let folder = folder else { return }
        try? Coach.save(lesson, song: folder)
    }

    // MARK: Asking the AI

    public func suggestDrums() {
        guard let song = session.blueprint else {
            status = .failed("Create a song idea first.")
            return
        }
        request += 1
        let current = request
        stop()
        status = .working("Working out a drum part for this song…")
        session.ask(system: Coach.drumSystem, user: Coach.drumPrompt(for: song), read: Coach.parseDrums) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case let .success(drums):
                self.lesson.drums = drums
                self.store()
                self.status = .done("Drum part ready: \(DrumKit.kitName(drums.kit)) kit.")
            }
        }
    }

    public func suggestPiano() {
        guard let song = session.blueprint, !song.chords.isEmpty else {
            status = .failed("Create a song idea first.")
            return
        }
        request += 1
        let current = request
        stop()
        status = .working("Working out a piano part for this song…")
        session.ask(system: Coach.pianoSystem, user: Coach.pianoPrompt(for: song), read: { try Coach.parsePiano($0, song: song) }) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case let .success(piano):
                self.lesson.piano = piano
                self.store()
                self.status = .done("Piano part ready.")
            }
        }
    }

    // MARK: The step player

    public func setSpeed(_ percent: Int) {
        speed = min(max(percent, 40), 100)
        if let current = playing {
            let (keepStep, keepBar) = (step, bar)
            start(current, at: keepStep, bar: keepBar)
        }
    }

    public func toggle(_ what: Playing) {
        if playing == what { stop() } else { start(what, at: 0, bar: 0) }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        release()
        if playing != nil { playing = nil }
        step = 0
        bar = 0
        if !litPads.isEmpty { litPads = [] }
        if !litKeys.isEmpty { litKeys = [] }
        onPads?([])
    }

    private func start(_ what: Playing, at firstStep: Int, bar firstBar: Int) {
        timer?.invalidate()
        release()
        playing = what
        step = firstStep
        bar = firstBar
        let interval = 60.0 / Double(max(tempo(), 1)) / 4 / (Double(speed) / 100)
        perform()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.advance()
        }
        timer.tolerance = 0
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// One step forward. Public so that tests can drive the player without waiting on a timer.
    public func advance() {
        guard let what = playing else { return }
        switch what {
        case let .drums(index):
            guard lesson.drums?.patterns.indices.contains(index) == true else { return stop() }
            step = (step + 1) % 16
        case .piano:
            guard let bars = lesson.piano?.bars, !bars.isEmpty else { return stop() }
            step += 1
            if step >= bars[bar % bars.count].stepCount {
                step = 0
                bar = (bar + 1) % bars.count
            }
        }
        perform()
    }

    /// Shows, and when demonstrating plays, whatever belongs on the current step.
    private func perform() {
        guard let what = playing else { return }
        switch what {
        case let .drums(index):
            guard let pattern = lesson.drums?.patterns[safe: index] else { return }
            let pads = pattern.pads(at: step)
            if pads != litPads { litPads = pads }
            onPads?(pads)
            if demonstrate {
                for pad in pads.sorted() { onDrum?(pad, step % 4 == 0 ? 110 : 88) }
            }
        case .piano:
            guard let bars = lesson.piano?.bars, !bars.isEmpty else { return }
            let current = bars[bar % bars.count]
            let keys = Set(current.left + current.right)
            if keys != litKeys { litKeys = keys }
            guard demonstrate else { return }
            if step == 0 {
                release()
                play(current.left)
            }
            if current.steps.contains(step) {
                let held = Set(current.left)
                let again = sounding.filter { !held.contains($0) }
                again.forEach { onPiano?(.noteOff(channel: 1, note: $0, velocity: 0)) }
                sounding.removeAll { !held.contains($0) }
                play(current.right)
            }
        }
    }

    private func play(_ notes: [UInt8]) {
        for note in notes {
            onPiano?(.noteOn(channel: 1, note: note, velocity: 78))
            sounding.append(note)
        }
    }

    private func release() {
        sounding.forEach { onPiano?(.noteOff(channel: 1, note: $0, velocity: 0)) }
        sounding = []
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        return indices.contains(index) ? self[index] : nil
    }
}
