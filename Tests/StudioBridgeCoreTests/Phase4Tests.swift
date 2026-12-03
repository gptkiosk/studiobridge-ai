import XCTest
@testable import StudioBridgeCore

/// Answers requests from a queue of canned responses, on the next main-loop turn.
private final class FakeClient: HTTPClient {
    var responses: [(status: Int, body: String)] = []
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        requests.append(request)
        let next = responses.isEmpty ? (status: 500, body: "") : responses.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: next.status, httpVersion: nil, headerFields: nil)!
        DispatchQueue.main.async { completion(.success((Data(next.body.utf8), response))) }
    }
}

private let blueprintJSON = """
{"title": "Paper Lanterns", "bpm": "94", "keyRoot": "Bb", "scale": "Minor pentatonic",
 "groove": "Laid-back swing with warm electric piano.",
 "chords": [{"symbol": "Bbm7", "notes": [58, 61, 65, 68], "beats": 4},
            {"symbol": "bad", "notes": [], "beats": 4},
            {"symbol": "Gb", "notes": [54, 58, 61, 300], "beats": 2}],
 "sections": [{"name": "Verse 1", "lines": ["Streetlights hum a quiet tune", "  "]},
              {"name": "Chorus", "lines": ["Hold the night a little longer"]}],
 "musicPrompt": "94 BPM laid-back groove, warm keys, deep bass."}
"""

private func chatBody(_ content: String) -> String {
    let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": content]]]])
    return String(data: data, encoding: .utf8)!
}

private func spin(_ seconds: Double = 0.05) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

final class SongLookupTests: XCTestCase {
    func testRequestIsTheKeylessSearchEndpoint() throws {
        let url = try XCTUnwrap(SongLookup.request(for: "  Dreams Fleetwood Mac ")?.url)
        XCTAssertEqual(url.host, "itunes.apple.com")
        XCTAssertEqual(url.path, "/search")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertTrue(items.contains(URLQueryItem(name: "term", value: "Dreams Fleetwood Mac")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "entity", value: "song")))
        XCTAssertNil(SongLookup.request(for: "   "))
    }

    func testParseKeepsUsableResults() throws {
        let json = #"{"resultCount":2,"results":[{"trackId":7,"trackName":"Dreams","artistName":"Fleetwood Mac","collectionName":"Rumours","primaryGenreName":"Rock","releaseDate":"1977-02-04T08:00:00Z"},{"trackName":"No id"}]}"#
        let matches = try SongLookup.parse(Data(json.utf8))
        XCTAssertEqual(matches, [SongMatch(id: 7, title: "Dreams", artist: "Fleetwood Mac", album: "Rumours", genre: "Rock", year: "1977")])
        XCTAssertEqual(matches[0].summary, "Fleetwood Mac · Rock · 1977")
        XCTAssertThrowsError(try SongLookup.parse(Data("<html>".utf8)))
    }
}

final class SongRankingTests: XCTestCase {
    func testOriginalArtistBeatsKaraokeVersions() {
        let found = [
            SongMatch(id: 1, title: "Redbone (Originally Performed by Childish Gambino) [Karaoke Version]", artist: "Starstruck Backing Tracks", genre: "Karaoke"),
            SongMatch(id: 2, title: "Me and Your Mama", artist: "Childish Gambino"),
            SongMatch(id: 3, title: "Redbone", artist: "Lofi Fruits Music"),
            SongMatch(id: 4, title: "Redbone", artist: "Childish Gambino"),
        ]
        XCTAssertEqual(SongLookup.rank(found, for: "Redbone Childish Gambino").map { $0.id }, [4, 2, 3, 1])
        // With no artist typed, exact titles lead in the search's own order and covers go last.
        XCTAssertEqual(SongLookup.rank(found, for: "redbone").map { $0.id }, [3, 4, 2, 1])
        XCTAssertEqual(SongLookup.rank((1...9).map { SongMatch(id: $0, title: "t", artist: "a") }, for: "t").count, 5)
    }
}

final class BlueprintTests: XCTestCase {
    func testParsesAndCleansAModelReply() throws {
        let blueprint = try VibeBlueprint.parse(reply: "Sure! Here it is:\n```json\n" + blueprintJSON + "\n```\nEnjoy.")
        XCTAssertEqual(blueprint.title, "Paper Lanterns")
        XCTAssertEqual(blueprint.bpm, 94)                                   // given as a string
        XCTAssertEqual(blueprint.key, MusicalKey(root: 10, scale: .minorPentatonic))
        XCTAssertEqual(blueprint.chords.map { $0.symbol }, ["Bbm7", "Gb"])  // the empty chord is dropped
        XCTAssertEqual(blueprint.chords[1].notes, [54, 58, 61])             // 300 is not a MIDI note
        XCTAssertEqual(blueprint.sections[0].lines, ["Streetlights hum a quiet tune"])
        XCTAssertEqual(blueprint.totalBeats, 6)
        XCTAssertEqual(blueprint.lyricsText, "[Verse 1]\nStreetlights hum a quiet tune\n\n[Chorus]\nHold the night a little longer")
    }

    func testOutOfRangeTempoIsClampedAndGarbageIsRejected() throws {
        let fast = try VibeBlueprint.parse(reply: #"{"bpm": 900, "chords": [{"notes": [60], "beats": 99}]}"#)
        XCTAssertEqual(fast.bpm, 240)
        XCTAssertEqual(fast.chords[0].beats, 16)
        XCTAssertEqual(fast.title, "Untitled")
        XCTAssertThrowsError(try VibeBlueprint.parse(reply: "I cannot help with that."))
        XCTAssertThrowsError(try VibeBlueprint.parse(reply: #"{"title": "Empty"}"#))
    }

    func testKeyNames() {
        XCTAssertEqual(VibeBlueprint.root("F#"), 6)
        XCTAssertEqual(VibeBlueprint.root("Eb"), 3)
        XCTAssertEqual(VibeBlueprint.root("c"), 0)
        XCTAssertEqual(VibeBlueprint.root("Cb"), 11)
        XCTAssertEqual(VibeBlueprint.root("???"), 0)
        XCTAssertEqual(VibeBlueprint.scale("Natural Minor"), .minor)
        XCTAssertEqual(VibeBlueprint.scale("mixolydian"), .mixolydian)
        XCTAssertEqual(VibeBlueprint.scale("major pentatonic"), .majorPentatonic)
        XCTAssertEqual(VibeBlueprint.scale("whatever"), .major)
    }

    func testPromptForbidsCopyingAndNamesTheReferenceOnlyInTheUserTurn() {
        XCTAssertTrue(Songwriter.system.contains("Never quote"))
        XCTAssertFalse(Songwriter.system.contains("Fleetwood"))
        let prompt = Songwriter.userPrompt(title: "Dreams", artist: "Fleetwood Mac", genre: "Rock", year: "1977")
        XCTAssertTrue(prompt.contains("\"Dreams\" by Fleetwood Mac"))
    }
}

final class OpenRouterTests: XCTestCase {
    func testRequestCarriesKeyAndModel() throws {
        let request = OpenRouter.request(model: "openrouter/free", system: "s", user: "u", apiKey: "test-key")
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "openrouter/free")
        XCTAssertEqual((body["messages"] as? [[String: String]])?.map { $0["role"] ?? "" }, ["system", "user"])
    }

    func testReplyAndErrors() throws {
        XCTAssertEqual(try OpenRouter.reply(from: Data(chatBody("hello").utf8), status: 200), "hello")
        let error = Data(#"{"error": {"message": "No auth credentials found", "code": 401}}"#.utf8)
        XCTAssertThrowsError(try OpenRouter.reply(from: error, status: 401)) { thrown in
            XCTAssertTrue(thrown.localizedDescription.contains("did not accept the key"))
        }
        XCTAssertThrowsError(try OpenRouter.reply(from: Data(chatBody("  ").utf8), status: 200))
        XCTAssertThrowsError(try OpenRouter.reply(from: Data("gateway timeout".utf8), status: 504))
    }
}

final class MIDIFileTests: XCTestCase {
    func testVariableLengthNumbers() {
        XCTAssertEqual(MIDIFileWriter.variableLength(0), [0x00])
        XCTAssertEqual(MIDIFileWriter.variableLength(127), [0x7F])
        XCTAssertEqual(MIDIFileWriter.variableLength(128), [0x81, 0x00])
        XCTAssertEqual(MIDIFileWriter.variableLength(1920), [0x8F, 0x00])
    }

    func testFileLayout() {
        let chords = [VibeBlueprint.Chord(symbol: "C", notes: [60, 64], beats: 4)]
        let bytes = [UInt8](MIDIFileWriter.data(chords: chords, bpm: 120))
        XCTAssertEqual(Array(bytes[0..<14]), Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0])   // format 0, 480 ticks
        XCTAssertEqual(Array(bytes[14..<18]), Array("MTrk".utf8))
        let track = Array(bytes[22...])
        XCTAssertEqual(Int(bytes[18]) << 24 | Int(bytes[19]) << 16 | Int(bytes[20]) << 8 | Int(bytes[21]), track.count)
        XCTAssertEqual(track, [
            0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,        // 500000 microseconds per beat = 120 BPM
            0x00, 0x90, 60, 88, 0x00, 0x90, 64, 88,          // both notes on together
            0x8F, 0x00, 0x80, 60, 0, 0x00, 0x80, 64, 0,      // four beats later, both off
            0x00, 0xFF, 0x2F, 0x00,
        ])
    }
}

final class LyricSheetTests: XCTestCase {
    func testSectionsAndLines() {
        let sheet = LyricSheet(text: "intro line\n\n[Verse 1]\nline a\nline b\n[Empty]\n[ Chorus ]\nline c\n")
        XCTAssertEqual(sheet.sections.map { $0.name }, ["Lyrics", "Verse 1", "Empty", "Chorus"])
        XCTAssertEqual(sheet.sections.map { $0.firstLine }, [0, 1, nil, 3])
        XCTAssertEqual(sheet.lines.map { $0.text }, ["intro line", "line a", "line b", "line c"])
        XCTAssertEqual(sheet.lines.map { $0.section }, [0, 1, 1, 3])
        XCTAssertTrue(LyricSheet(text: "  \n").lines.isEmpty)
    }
}

final class SongSessionTests: XCTestCase {
    private var root: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testLookupThenBlueprintIsSavedAndApplied() throws {
        let client = FakeClient()
        client.responses = [
            (200, #"{"results":[{"trackId":7,"trackName":"Dreams","artistName":"Fleetwood Mac","primaryGenreName":"Rock","releaseDate":"1977-02-04T08:00:00Z"}]}"#),
            (200, chatBody(blueprintJSON)),
        ]
        let secrets = MemorySecretStore()
        let session = SongSession(client: client, secrets: secrets, root: root)
        var applied: VibeBlueprint?
        var savedSettings: SongSettings?
        session.onBlueprint = { applied = $0 }
        session.onSettingsChanged = { savedSettings = $0 }

        XCTAssertFalse(session.hasKey)
        session.query = "dreams fleetwood mac"
        session.search()
        XCTAssertTrue(session.isWorking)
        spin()
        XCTAssertEqual(session.selected?.title, "Dreams")

        session.createBlueprint()                       // no key yet: nothing is sent
        XCTAssertEqual(session.status, .failed("Add your OpenRouter key first."))
        XCTAssertEqual(client.requests.count, 1)

        session.saveKey("  test-key\n")
        XCTAssertTrue(session.hasKey)
        XCTAssertEqual(secrets.read(KeychainStore.openRouterAccount), "test-key")
        session.createBlueprint()
        spin()

        XCTAssertEqual(client.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(applied?.title, "Paper Lanterns")
        XCTAssertEqual(session.status, .done("Saved to Paper Lanterns."))
        let folder = try XCTUnwrap(session.projectFolder)
        XCTAssertEqual(savedSettings?.lastProject, folder.path)
        for name in ["blueprint.json", "Chords.mid", "Lyrics.txt"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), name)
        }
        XCTAssertEqual(session.chordsFile?.lastPathComponent, "Chords.mid")

        // The key is not written into the project.
        for name in ["blueprint.json", "Lyrics.txt"] {
            XCTAssertFalse(try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8).contains("test-key"))
        }

        // Edited lyrics survive a restart.
        session.setLyrics("[Verse 1]\nnew words")
        session.flush()
        var settings = SongSettings()
        settings.lastProject = folder.path
        let reopened = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        reopened.restore()
        XCTAssertEqual(reopened.blueprint?.bpm, 94)
        XCTAssertEqual(reopened.lyrics, "[Verse 1]\nnew words")

        // Saved projects can be listed and switched between cleanly.
        let second = VibeBlueprint(
            title: "Midnight Porch", bpm: 88, key: MusicalKey(root: 7, scale: .major),
            groove: "Warm acoustic guitar strum", chords: [], sections: [.init(name: "Verse 1", lines: ["Porch light humming"])],
            musicPrompt: "Acoustic folk"
        )
        let secondFolder = try ProjectStore.save(second, lyrics: second.lyricsText, root: root)
        let listed = reopened.savedProjects()
        XCTAssertEqual(listed.count, 2)
        XCTAssertTrue(reopened.openProject(at: secondFolder))
        XCTAssertEqual(reopened.blueprint?.title, "Midnight Porch")
        XCTAssertEqual(reopened.projectFolder?.standardizedFileURL, secondFolder.standardizedFileURL)
    }

    func testFailuresAreReportedInPlainWords() {
        let client = FakeClient()
        client.responses = [(200, #"{"results":[]}"#), (401, #"{"error":{"message":"No auth"}}"#)]
        let secrets = MemorySecretStore()
        secrets.save("bad", for: KeychainStore.openRouterAccount)
        let session = SongSession(client: client, secrets: secrets, root: root)
        session.query = "something obscure"
        session.search()
        spin()
        XCTAssertNil(session.selected)
        XCTAssertEqual(session.reference?.title, "something obscure")   // can still write from typed text
        session.createBlueprint()
        spin()
        XCTAssertEqual(session.status, .failed("OpenRouter did not accept the key. Check it and save it again."))
        XCTAssertNil(session.blueprint)
    }

    func testEmptyAndGarbledAnswersAreRetriedThenExplained() {
        let client = FakeClient()
        let secrets = MemorySecretStore()
        secrets.save("k", for: KeychainStore.openRouterAccount)
        let session = SongSession(client: client, secrets: secrets, root: root)
        session.query = "some song"

        // Empty, then prose, then a good answer: the user only sees the success.
        client.responses = [(200, #"{"model":"tiny/model:free","choices":[{"message":{"content":null,"reasoning":"hmm"}}]}"#),
                            (200, chatBody("I would love to help!")), (200, chatBody(blueprintJSON))]
        session.createBlueprint()
        spin(0.2)
        XCTAssertEqual(session.blueprint?.title, "Paper Lanterns")
        XCTAssertEqual(client.requests.count, 3)

        // Three empty answers in a row: give up and name the model.
        let empty = #"{"model":"tiny/model:free","choices":[{"message":{"content":""}}]}"#
        client.responses = [(200, empty), (200, empty), (200, empty), (200, chatBody(blueprintJSON))]
        session.createBlueprint()
        spin(0.2)
        XCTAssertEqual(session.status, .failed("The model tiny/model:free sent back an empty answer. Try again, or choose a different model."))
        XCTAssertEqual(client.requests.count, 6)

        // A rejected key is not retried.
        client.responses = [(401, #"{"error":{"message":"No auth"}}"#), (200, chatBody(blueprintJSON))]
        session.createBlueprint()
        spin(0.2)
        XCTAssertEqual(client.requests.count, 7)
    }

    func testProjectNamesAreSafe() {
        XCTAssertEqual(ProjectStore.safeName("  My/Song: Part 2?  "), "My Song Part 2")
        XCTAssertEqual(ProjectStore.safeName("../.."), "Untitled")
        XCTAssertEqual(ProjectStore.safeName(""), "Untitled")
    }
}

final class TeleprompterTests: XCTestCase {
    func testStepsThroughLinesAtTheTempoAndStopsAtTheEnd() {
        let prompter = Teleprompter(beatsPerLine: 1)
        prompter.tempo = { 2400 }                       // one beat = 25 ms, to keep the test quick
        var reported: [Bool] = []
        prompter.onScrollingChanged = { reported.append($0) }
        prompter.setText("[Verse]\none\ntwo\nthree")

        prompter.setScrolling(true)
        XCTAssertEqual(prompter.currentLine, 0)
        spin(0.2)
        XCTAssertEqual(prompter.currentLine, 2)
        XCTAssertFalse(prompter.isScrolling)
        XCTAssertEqual(reported, [true, false])
    }

    func testPadStartDoesNotEchoAndEmptyLyricsSwitchThePadBackOff() {
        let prompter = Teleprompter()
        var reported: [Bool] = []
        prompter.onScrollingChanged = { reported.append($0) }

        prompter.setScrolling(true, notify: false)      // pad pressed with no lyrics
        XCTAssertFalse(prompter.isScrolling)
        XCTAssertEqual(reported, [false])

        prompter.setText("a\nb")
        prompter.setScrolling(true, notify: false)
        XCTAssertTrue(prompter.isScrolling)
        XCTAssertEqual(reported, [false])
        prompter.setScrolling(false, notify: false)
    }

    func testSectionJump() {
        let prompter = Teleprompter()
        prompter.setText("[Verse]\na\nb\n[Chorus]\nc")
        prompter.jump(toSection: 1)
        XCTAssertEqual(prompter.currentLine, 2)
        prompter.jump(toSection: 9)
        XCTAssertEqual(prompter.currentLine, 2)
    }

    func testLinesFollowTheMusicEvenlyUntilTimingsAreTappedIn() {
        let prompter = Teleprompter(beatsPerLine: 4)
        prompter.tempo = { 120 }                        // 4 beats = 2 seconds a line
        prompter.setText("[Verse]\na\nb\nc")

        prompter.setStartOffset(10)
        prompter.follow(position: 3)
        XCTAssertNil(prompter.currentLine)              // the singing has not started
        prompter.follow(position: 10.5)
        XCTAssertEqual(prompter.currentLine, 0)
        prompter.follow(position: 14.1)
        XCTAssertEqual(prompter.currentLine, 2)
        prompter.follow(position: 999)
        XCTAssertEqual(prompter.currentLine, 2)         // stays on the last line
        prompter.follow(position: 11)                   // rewinding the song rewinds the words
        XCTAssertEqual(prompter.currentLine, 0)
        XCTAssertEqual(prompter.startTime(ofLine: 2), 14)

        // Tap in real timings while the song plays.
        var saved: ([String], [Double])?
        prompter.onTimingsChanged = { saved = ($0, $1) }
        prompter.beginTapping()
        XCTAssertNil(prompter.currentLine)
        prompter.follow(position: 50)                   // ignored while tapping
        XCTAssertNil(prompter.currentLine)
        prompter.tap(at: 12.0)
        prompter.tap(at: 20.5)
        XCTAssertTrue(prompter.isTapping)
        XCTAssertEqual(prompter.tappedCount, 2)
        prompter.tap(at: 31.0)
        XCTAssertFalse(prompter.isTapping)
        XCTAssertTrue(prompter.hasTimings)
        XCTAssertEqual(saved?.0, ["a", "b", "c"])
        XCTAssertEqual(saved?.1, [12.0, 20.5, 31.0])

        prompter.follow(position: 5)
        XCTAssertNil(prompter.currentLine)
        prompter.follow(position: 20.4)                 // lit a moment before it is sung
        XCTAssertEqual(prompter.currentLine, 1)
        prompter.follow(position: 25)
        XCTAssertEqual(prompter.currentLine, 1)
        XCTAssertEqual(prompter.startTime(ofLine: 2), 31.0)

        // Changing the words drops the timings; a cosmetic re-set of the same text keeps them.
        prompter.setText("[Verse 1]\na\nb\nc")
        XCTAssertTrue(prompter.hasTimings)
        prompter.setText("[Verse 1]\na\nb\nchanged")
        XCTAssertFalse(prompter.hasTimings)
        prompter.setTimings([3, 2, 1])                  // out of order: refused
        XCTAssertFalse(prompter.hasTimings)
    }

    func testTimingsAreSavedWithTheSongAndOnlyForMatchingLines() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let blueprint = VibeBlueprint(title: "Timed", bpm: 100, key: MusicalKey(), groove: "", chords: [],
                                      sections: [.init(name: "Verse", lines: ["a", "b"])], musicPrompt: "")
        let folder = try ProjectStore.save(blueprint, lyrics: blueprint.lyricsText, root: root)
        var settings = SongSettings()
        settings.lastProject = folder.path
        let session = SongSession(settings: settings, client: FakeClient(), secrets: MemorySecretStore(), root: root)
        session.restore()
        XCTAssertNil(session.storedTimings(for: ["a", "b"]))
        session.storeTimings([1.5, 4], for: ["a", "b"])
        XCTAssertEqual(session.storedTimings(for: ["a", "b"]), [1.5, 4])
        XCTAssertNil(session.storedTimings(for: ["a", "different"]))
        session.storeTimings([], for: ["a", "b"])
        XCTAssertNil(session.storedTimings(for: ["a", "b"]))
    }

    func testPad4AndScreenStayInStep() {
        let bridge = BridgeController(config: .default, configURL: nil)
        let hub = AudioHub(settings: DeckSettings())
        let session = SongSession(client: FakeClient(), secrets: MemorySecretStore(), root: FileManager.default.temporaryDirectory)
        let prompter = Teleprompter()
        bridge.link(session: session, teleprompter: prompter, hub: hub)
        prompter.setText("a\nb\nc")

        bridge.tapPad(3)                                // pad 4
        XCTAssertTrue(prompter.isScrolling)
        XCTAssertTrue(bridge.lyricsScrolling)
        prompter.setScrolling(false)                    // stop button on screen
        XCTAssertFalse(bridge.lyricsScrolling)
        prompter.setScrolling(true)
        XCTAssertTrue(bridge.lyricsScrolling)
        bridge.tapPad(3)
        XCTAssertFalse(prompter.isScrolling)
    }
}
