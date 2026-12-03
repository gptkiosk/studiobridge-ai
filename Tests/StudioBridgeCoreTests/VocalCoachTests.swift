import XCTest
@testable import StudioBridgeCore

private final class QueueClient: HTTPClient {
    var replies: [String] = []
    private(set) var prompts: [String] = []
    func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
        prompts.append(((body?["messages"] as? [[String: String]])?.last?["content"]) ?? "")
        let content = replies.isEmpty ? "" : replies.removeFirst()
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        DispatchQueue.main.async { completion(.success((data, response))) }
    }
}

final class SingingGuideTests: XCTestCase {
    func testParseFoldsNotesIntoTheVoiceRangeAndMatchesLinesLoosely() throws {
        let reply = #"""
        Here you go: {"overall": "Sing it gently.", "lines": [
          {"text": "Streetlights hum a quiet tune", "cue": "soft, hold 'tune'", "notes": [57, 60, 84, 30, "x"]},
          {"text": "  ", "cue": "ignored", "notes": [60]}]}
        """#
        let guide = try SingingGuide.parse(reply: reply, range: VoiceRange.medium.notes)   // 48...67
        XCTAssertEqual(guide.overall, "Sing it gently.")
        XCTAssertEqual(guide.lines.count, 1)
        XCTAssertEqual(guide.lines[0].notes, [57, 60, 60, 54])     // 84 down two octaves, 30 up two
        XCTAssertEqual(guide.lines[0].noteNames, "A C C F#")
        XCTAssertEqual(guide.entry(for: "streetlights hum, a quiet tune!")?.cue, "soft, hold 'tune'")
        XCTAssertNil(guide.entry(for: "A completely different line"))
        XCTAssertNil(guide.entry(for: "?!"))
        XCTAssertThrowsError(try SingingGuide.parse(reply: "no json here", range: 48...67))
        XCTAssertThrowsError(try SingingGuide.parse(reply: #"{"lines": []}"#, range: 48...67))
    }

    func testVoiceRangesAreOrderedAndFoldStaysInside() {
        XCTAssertLessThan(VoiceRange.low.notes.lowerBound, VoiceRange.high.notes.lowerBound)
        for range in VoiceRange.allCases {
            for note in stride(from: 0, through: 127, by: 7) {
                XCTAssertTrue(range.notes.contains(SingingGuide.fold(note, into: range.notes)), "\(range) \(note)")
            }
        }
    }

    func testCleanLine() throws {
        XCTAssertEqual(try VocalCoach.cleanLine("\n  \"Hold the night a little tighter\"\nBecause..."), "Hold the night a little tighter")
        XCTAssertEqual(try VocalCoach.cleanLine("[Chorus]\n- Let the lanterns glow"), "Let the lanterns glow")
        XCTAssertThrowsError(try VocalCoach.cleanLine("  \n"))
    }

    func testReplacingALyricLineLeavesLabelsAndBlankLinesAlone() {
        let text = "[Verse 1]\none\n\ntwo\n[Chorus]\nthree"
        XCTAssertEqual(LyricSheet.replacing(line: 1, with: "TWO", in: text), "[Verse 1]\none\n\nTWO\n[Chorus]\nthree")
        XCTAssertEqual(LyricSheet.replacing(line: 2, with: "3", in: text), "[Verse 1]\none\n\ntwo\n[Chorus]\n3")
        XCTAssertEqual(LyricSheet.replacing(line: 9, with: "x", in: text), text)
    }

    func testSongwritingPromptsCarryCraftRulesSubjectAndStyleNotes() throws {
        XCTAssertTrue(Songwriter.system.contains("styleNotes"))
        XCTAssertTrue(Songwriter.system.contains("Write in pictures"))
        XCTAssertTrue(Songwriter.system.contains("Do not narrate or explain"))
        XCTAssertTrue(Songwriter.lyricsSystem.contains("Lead with feeling, not plot"))
        XCTAssertTrue(Songwriter.system.contains("Never quote"))
        XCTAssertTrue(Songwriter.lyricsSystem.contains("Never quote"))
        let prompt = Songwriter.userPrompt(title: "Dreams", artist: "Fleetwood Mac", genre: "Rock", year: "1977", theme: "  a night shift drive home ")
        XCTAssertTrue(prompt.contains("What the new song should be about: a night shift drive home"))
        XCTAssertFalse(Songwriter.userPrompt(title: "Dreams", artist: "", genre: "", year: "").contains("about:"))

        let parsed = try VibeBlueprint.parse(reply: #"{"styleNotes": "Sparse, conversational verses.", "title": "T", "chords": [{"notes": [60]}]}"#)
        XCTAssertEqual(parsed.styleNotes, "Sparse, conversational verses.")
        // A song saved before style notes existed still opens.
        let old = #"{"title":"Old","bpm":90,"key":{"root":0,"scale":"major"},"groove":"","chords":[],"sections":[],"musicPrompt":""}"#
        XCTAssertNil(try JSONDecoder().decode(VibeBlueprint.self, from: Data(old.utf8)).styleNotes)

        XCTAssertEqual(try VibeBlueprint.parseLyrics(reply: #"ok {"sections":[{"name":"Verse 1","lines":["a","b"]},{"name":"Chorus","lines":["c","d"]}]}"#),
                       "[Verse 1]\na\nb\n\n[Chorus]\nc\nd")
        XCTAssertThrowsError(try VibeBlueprint.parseLyrics(reply: #"{"sections":[{"name":"Verse 1","lines":["only one"]}]}"#))
    }

    func testWriteNewLyricsKeepsTheMusicAndTheOldWords() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var blueprint = VibeBlueprint(title: "Paper Lanterns", bpm: 94, key: MusicalKey(root: 9, scale: .minor), groove: "Laid back.",
                                      chords: [.init(symbol: "Am7", notes: [57, 60, 64], beats: 4)],
                                      sections: [.init(name: "Verse 1", lines: ["old one", "old two"])], musicPrompt: "")
        blueprint.reference = "\"Dreams\" by Fleetwood Mac (Rock, 1977)"
        blueprint.styleNotes = "Sparse, conversational verses."
        let folder = try ProjectStore.save(blueprint, lyrics: blueprint.lyricsText, root: root)
        var settings = SongSettings()
        settings.lastProject = folder.path
        let client = QueueClient()
        let secrets = MemorySecretStore()
        secrets.save("k", for: KeychainStore.openRouterAccount)
        let session = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        session.restore()
        session.theme = "missing the last bus"

        client.replies = [#"{"sections":[{"name":"Verse 1","lines":["new one","new two"]},{"name":"Chorus","lines":["hook","hook again"]}]}"#]
        session.writeNewLyrics()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertTrue(client.prompts[0].contains("Reference song (style only): \"Dreams\" by Fleetwood Mac (Rock, 1977)."))
        XCTAssertTrue(client.prompts[0].contains("Style notes: Sparse, conversational verses."))
        XCTAssertTrue(client.prompts[0].contains("What the song should be about: missing the last bus"))
        XCTAssertEqual(session.lyrics, "[Verse 1]\nnew one\nnew two\n\n[Chorus]\nhook\nhook again")
        XCTAssertEqual(session.blueprint?.chords.first?.symbol, "Am7")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Lyrics (previous).txt"), encoding: .utf8), "[Verse 1]\nold one\nold two")
        session.flush()
        let reopened = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        reopened.restore()
        XCTAssertEqual(reopened.lyrics, session.lyrics)
        XCTAssertEqual(reopened.theme, "missing the last bus")
    }

    func testGuideAndRewriteThroughTheSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let blueprint = VibeBlueprint(title: "Paper Lanterns", bpm: 94, key: MusicalKey(root: 9, scale: .minor), groove: "",
                                      chords: [.init(symbol: "Am7", notes: [57, 60, 64], beats: 4)],
                                      sections: [.init(name: "Verse 1", lines: ["one line", "two line"]), .init(name: "Chorus", lines: ["three line"])],
                                      musicPrompt: "")
        let folder = try ProjectStore.save(blueprint, lyrics: blueprint.lyricsText, root: root)
        var settings = SongSettings()
        settings.lastProject = folder.path
        let client = QueueClient()
        let secrets = MemorySecretStore()
        secrets.save("k", for: KeychainStore.openRouterAccount)
        let session = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        session.restore()
        session.setVoice(.high)

        client.replies = [#"{"overall":"Keep it light.","lines":[{"text":"one line","cue":"gentle","notes":[57,59]},{"text":"two line","cue":"build","notes":[60]},{"text":"three line","cue":"strong","notes":[69]}]}"#]
        session.createSingingGuide()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(session.guide?.lines.count, 3)
        XCTAssertTrue(client.prompts[0].contains("Singer: high voice. Keep every note between MIDI 55 and 76."))
        XCTAssertTrue(client.prompts[0].contains("Key: A Minor. Tempo: 94 BPM."))
        XCTAssertNotNil(ProjectStore.loadGuide(in: folder))

        // Rhyme needs a line above in the same section; the chorus's first line has none.
        session.rewriteLine(2, style: .rhyme)
        XCTAssertEqual(client.prompts.count, 1)
        if case .failed = session.status {} else { XCTFail("expected a refusal") }

        client.replies = ["\"two shine\""]
        session.rewriteLine(1, style: .rhyme)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(client.prompts[1].contains("Previous line: one line"))
        XCTAssertEqual(session.lyrics, "[Verse 1]\none line\ntwo shine\n\n[Chorus]\nthree line")
        XCTAssertEqual(session.status, .done("Line rewritten. It was: two line"))
        // The untouched lines keep their guidance; the rewritten one has none until it is redone.
        XCTAssertNotNil(session.guide?.entry(for: "one line"))
        XCTAssertNil(session.guide?.entry(for: "two shine"))

        // A reopened session gets the saved guide and voice back.
        settings.voice = .high
        let reopened = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        reopened.restore()
        XCTAssertEqual(reopened.guide?.overall, "Keep it light.")
        XCTAssertEqual(reopened.voice, .high)
    }
}
