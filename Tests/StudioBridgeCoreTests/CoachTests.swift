import XCTest
@testable import StudioBridgeCore

/// Answers every chat request with the same text.
private final class FixedReply: HTTPClient {
    var reply: String
    private(set) var prompts: [String] = []

    init(_ reply: String) { self.reply = reply }

    func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        prompts.append(String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "")
        let body = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        DispatchQueue.main.async { completion(.success((body, response))) }
    }
}

final class CoachTests: XCTestCase {
    private let song = VibeBlueprint(
        title: "Paper Lanterns", bpm: 120, key: MusicalKey(root: 9, scale: .minor), groove: "Laid-back swing.",
        chords: [.init(symbol: "Am7", notes: [57, 60, 64, 67], beats: 4), .init(symbol: "E7", notes: [52, 56, 59, 62], beats: 2)],
        sections: [], musicPrompt: ""
    )

    private let drumReply = #"""
    Here you go:
    {"kit": "The 808 kit", "why": "Soft and deep.",
     "patterns": [{"name": "Start here", "tip": "Count out loud.", "lanes": [{"pad": 1, "steps": [1, 9, 9, 40]}, {"pad": 2, "steps": [5, 13]}, {"pad": 99, "steps": [1]}]},
                  {"name": "Empty", "lanes": [{"pad": 3, "steps": []}]}],
     "practice": ["Slowly first.", "  ", "Then faster."]}
    """#

    func testDrumPartIsReadAndTidied() throws {
        let lesson = try Coach.parseDrums(drumReply)
        XCTAssertEqual(lesson.kit, 25)
        XCTAssertEqual(lesson.patterns.count, 1)                       // the pattern with no hits is dropped
        XCTAssertEqual(lesson.patterns[0].lanes, [.init(pad: 0, steps: [0, 8]), .init(pad: 1, steps: [4, 12])])
        XCTAssertEqual(lesson.patterns[0].pads(at: 4), [1])
        XCTAssertEqual(lesson.patterns[0].usedPads, [0, 1])
        XCTAssertEqual(lesson.practice, ["Slowly first.", "Then faster."])
        XCTAssertEqual(try Coach.parseDrums(#"{"kit":"something else","patterns":[{"lanes":[{"pad":5,"steps":[1]}]}]}"#).kit, 0)
    }

    func testUnusableAnswersAskForAnotherTry() {
        for reply in ["Sorry, I cannot.", #"{"patterns": []}"#, #"{"patterns": [{"lanes": [{"pad": 40, "steps": [1]}]}]}"#] {
            XCTAssertThrowsError(try Coach.parseDrums(reply)) { XCTAssertEqual(($0 as? ServiceError)?.retryable, true) }
        }
        XCTAssertThrowsError(try Coach.parsePiano(#"{"bars": []}"#, song: song)) { XCTAssertEqual(($0 as? ServiceError)?.retryable, true) }
    }

    func testPianoPartIsReadAndGapsAreFilledFromTheSong() throws {
        let lesson = try Coach.parsePiano(#"""
        {"style": "Gentle.", "bars": [{"chord": "Am7", "left": [45, 200], "right": [64, 57, 60], "steps": [1, 7, 30]},
                                      {"left": [], "right": [], "steps": [9]}]}
        """#, song: song)
        XCTAssertEqual(lesson.bars.count, 2)
        XCTAssertEqual(lesson.bars[0], .init(chord: "Am7", left: [45], right: [57, 60, 64], steps: [0, 6], beats: 4))
        // Nothing usable for the second chord: the song's own notes, a bass note below them, and one hit.
        XCTAssertEqual(lesson.bars[1], .init(chord: "E7", left: [40], right: [52, 56, 59, 62], steps: [0], beats: 2))
        XCTAssertEqual(lesson.bars[1].stepCount, 8)
    }

    func testPromptsDescribeTheSongAndTheChoices() {
        let drums = Coach.drumPrompt(for: song)
        XCTAssertTrue(drums.contains("120 BPM") && drums.contains("Laid-back swing.") && drums.contains("1 Kick") && drums.contains("808"))
        let piano = Coach.pianoPrompt(for: song)
        XCTAssertTrue(piano.contains("Am7 (4 beats, notes 57 60 64 67)"))
    }

    func testAPatternRepeatsUnderTheWholeSong() {
        let hits = DrumKit.repeated([(0, [0, 8]), (1, [4, 12])], bpm: 120, seconds: 4.2)     // a bar is two seconds
        XCTAssertEqual(hits.map { $0.time }, [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4])
        XCTAssertEqual(hits.map { $0.pad }, [0, 1, 0, 1, 0, 1, 0, 1, 0])
        XCTAssertGreaterThan(hits[0].velocity, 100)
        XCTAssertTrue(DrumKit.repeated([(0, [0])], bpm: 120, seconds: 0).isEmpty)
    }

    // MARK: The session

    private func makeSession(reply: String) -> (CoachSession, SongSession, URL, FixedReply) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sb-coach-\(UUID().uuidString)")
        let folder = try! ProjectStore.save(song, lyrics: "", root: root)
        var settings = SongSettings()
        settings.lastProject = folder.path
        let secrets = MemorySecretStore()
        secrets.save("test-key", for: KeychainStore.openRouterAccount)
        let client = FixedReply(reply)
        let session = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        session.restore()
        let coach = CoachSession(session: session)
        coach.tempo = { 120 }
        coach.setFolder(folder)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (coach, session, folder, client)
    }

    private func wait(until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    func testASuggestedDrumPartIsKeptWithTheSong() {
        let (coach, _, folder, client) = makeSession(reply: drumReply)
        coach.suggestDrums()
        XCTAssertTrue(coach.isWorking)
        wait { !coach.isWorking }
        XCTAssertEqual(coach.status, .done("Drum part ready: 808 kit."))
        XCTAssertEqual(coach.lesson.drums?.patterns.first?.name, "Start here")
        XCTAssertTrue(client.prompts[0].contains("Paper Lanterns"))
        XCTAssertEqual(Coach.load(song: folder), coach.lesson)

        // Another song has no lesson; coming back finds the saved one.
        coach.setFolder(nil)
        XCTAssertNil(coach.lesson.drums)
        coach.setFolder(folder)
        XCTAssertNotNil(coach.lesson.drums)
    }

    func testWithoutASignInNothingIsSent() {
        let (coach, session, _, client) = makeSession(reply: drumReply)
        session.removeKey()
        coach.suggestDrums()
        wait { !coach.isWorking }
        XCTAssertEqual(coach.status, .failed("Sign in to OpenRouter on the Create tab first."))
        XCTAssertTrue(client.prompts.isEmpty)
    }

    func testThePlayerLightsPadsStepByStepAndPlaysOnlyWhenListening() throws {
        let (coach, _, _, _) = makeSession(reply: drumReply)
        coach.suggestDrums()
        wait { !coach.isWorking }
        var played: [Int] = []
        var lights: [Set<Int>] = []
        coach.onDrum = { pad, _ in played.append(pad) }
        coach.onPads = { lights.append($0) }

        coach.demonstrate = true
        coach.toggle(.drums(0))
        XCTAssertEqual(coach.litPads, [0])                              // step 1: the kick
        for _ in 0..<4 { coach.advance() }
        XCTAssertEqual(coach.step, 4)
        XCTAssertEqual(coach.litPads, [1])                              // step 5: the snare
        XCTAssertEqual(played, [0, 1])
        for _ in 0..<12 { coach.advance() }
        XCTAssertEqual(coach.step, 0)                                   // the bar loops
        XCTAssertEqual(played, [0, 1, 0, 1, 0])

        coach.toggle(.drums(0))
        XCTAssertNil(coach.playing)
        XCTAssertEqual(lights.last, [])                                 // lights out on stop

        played = []
        coach.demonstrate = false
        coach.toggle(.drums(0))
        for _ in 0..<8 { coach.advance() }
        XCTAssertEqual(played, [])                                      // "my turn": lights only
        XCTAssertEqual(coach.litPads, [0])
        coach.stop()
    }

    func testThePianoPlayerWalksTheChordsAndReleasesItsNotes() throws {
        let (coach, _, _, client) = makeSession(reply: "")
        client.reply = #"{"bars": [{"chord": "Am7", "left": [45], "right": [57, 60], "steps": [1, 9]}, {"chord": "E7", "left": [40], "right": [56, 59], "steps": [1]}]}"#
        coach.suggestPiano()
        wait { !coach.isWorking }
        var sent: [MIDIMessage] = []
        coach.onPiano = { sent.append($0) }
        coach.toggle(.piano)
        XCTAssertEqual(coach.litKeys, [45, 57, 60])
        XCTAssertEqual(sent, [.noteOn(channel: 1, note: 45, velocity: 78), .noteOn(channel: 1, note: 57, velocity: 78), .noteOn(channel: 1, note: 60, velocity: 78)])
        for _ in 0..<16 { coach.advance() }                              // a four-beat chord is sixteen steps
        XCTAssertEqual(coach.bar, 1)
        XCTAssertEqual(coach.litKeys, [40, 56, 59])
        for _ in 0..<8 { coach.advance() }                               // the two-beat chord is eight
        XCTAssertEqual(coach.bar, 0)
        coach.stop()
        // Every note that was started has been stopped.
        var held: [UInt8: Int] = [:]
        for message in sent {
            if case let .noteOn(_, note, _) = message { held[note, default: 0] += 1 }
            if case let .noteOff(_, note, _) = message { held[note, default: 0] -= 1 }
        }
        XCTAssertTrue(held.values.allSatisfy { $0 == 0 }, "\(held)")
    }

    func testAPatternGoesIntoTheSongAsADrumTakeAndPadsAreLitByNote() {
        let (_, _, folder, _) = makeSession(reply: "")
        let hub = AudioHub(settings: DeckSettings())
        hub.setBPM(120)
        let recording = RecordingSession(hub: hub)
        recording.setFolder(folder)
        XCTAssertTrue(recording.addPattern([(0, [0, 8]), (1, [4, 12])], named: "Main: groove"))
        let part = recording.recording.parts.last
        XCTAssertEqual(part?.isDrums, true)
        XCTAssertEqual(part?.takes.first?.file, "Drums Main groove.json")
        XCTAssertEqual(part?.takes.first?.end ?? 0, 16, accuracy: 0.01)       // eight bars when no song is loaded
        recording.setDrumKit(25)
        XCTAssertEqual(TakeStore.load(song: folder).drumKit, 25)

        let bridge = BridgeController(config: .default, configURL: nil)
        bridge.lightPads([0, 3])                                             // no controller connected: must simply do nothing
        bridge.lightPads([])
    }
}
