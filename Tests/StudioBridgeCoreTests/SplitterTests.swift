import XCTest
@testable import StudioBridgeCore

/// Stands in for the splitter service.
private final class FakeSplitter: HTTPClient {
    var splitStatus = 200
    var splitBody = #"{"id":"0123456789abcdef","stems":["backing","rhythm","vocals"],"parts":["vocals","drums","bass","other"],"seconds":12.5}"#
    var missing: Set<String> = []
    private(set) var requests: [URLRequest] = []

    func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        requests.append(request)
        let path = request.url!.path
        var status = 200
        var body = Data()
        if path.hasSuffix("/split") {
            status = splitStatus
            body = Data(splitBody.utf8)
        } else if missing.contains(where: { path.hasSuffix($0) }) {
            status = 404
        } else {
            body = Data(path.utf8) + Data(repeating: 1, count: 64)      // distinct, long enough to count as audio
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        DispatchQueue.main.async { completion(.success((body, response))) }
    }
}

final class SplitterTests: XCTestCase {
    private var root: URL!
    private var source: URL!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Paper Lanterns")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        source = folder.appendingPathComponent("Full song.mp3")
        try? Data(repeating: 7, count: 100).write(to: source)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeSession(_ client: FakeSplitter, everyInstrument: Bool = false) -> SplitterSession {
        var settings = SplitterSettings()
        settings.address = "my-mac.local:8765/"
        settings.everyInstrument = everyInstrument
        let secrets = MemorySecretStore()
        secrets.save("shared-secret", for: StemSplitter.secretAccount)
        return SplitterSession(settings: settings, client: client, secrets: secrets, root: root)
    }

    func testRequests() throws {
        let request = try XCTUnwrap(StemSplitter.splitRequest(address: " my-mac.local:8765/ ", secret: "s", fileName: "My Song.mp3", audio: Data([1]), everyInstrument: true))
        XCTAssertEqual(request.url?.absoluteString, "http://my-mac.local:8765/split?name=My%20Song.mp3&detail=6")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-StudioBridge-Token"), "s")
        XCTAssertEqual(StemSplitter.fileRequest(address: "http://h:1", secret: "s", job: "abc", path: "parts/drums.wav")?.url?.absoluteString, "http://h:1/jobs/abc/parts/drums.wav")
        XCTAssertNil(StemSplitter.splitRequest(address: "  ", secret: "s", fileName: "a", audio: Data(), everyInstrument: false))
        XCTAssertThrowsError(try StemSplitter.job(from: Data(#"{"error":"Another song is being split. Try again in a minute."}"#.utf8), status: 429)) {
            XCTAssertEqual($0.localizedDescription, "Another song is being split. Try again in a minute.")
        }
    }

    func testSplitSavesThreePartsBesideTheSongAndHandsThemToTheDeck() throws {
        let client = FakeSplitter()
        let session = makeSession(client)
        var stems: [URL] = []
        session.onStems = { stems = $0 }
        XCTAssertTrue(session.isConfigured)

        session.split(source)
        XCTAssertTrue(session.isWorking)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        XCTAssertEqual(stems.map { $0.lastPathComponent }, ["Backing.wav", "Rhythm.wav", "Vocals.wav"])
        XCTAssertEqual(stems.first?.deletingLastPathComponent().path, root.appendingPathComponent("Paper Lanterns/Full song parts").path)
        XCTAssertTrue(stems.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertEqual(session.parts, [])
        XCTAssertEqual(session.status, .done("Split into backing, rhythm and vocals."))
        XCTAssertEqual(client.requests.count, 4)
        XCTAssertEqual(client.requests[0].httpBody, Data(repeating: 7, count: 100))
        XCTAssertTrue(client.requests.allSatisfy { $0.value(forHTTPHeaderField: "X-StudioBridge-Token") == "shared-secret" })
    }

    func testEveryInstrumentAlsoSavesTheSeparateFiles() {
        let client = FakeSplitter()
        let session = makeSession(client, everyInstrument: true)
        session.split(source)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(session.parts.map { $0.lastPathComponent }, ["Vocals.wav", "Drums.wav", "Bass.wav", "Other.wav"])
        XCTAssertTrue(session.parts.allSatisfy { $0.deletingLastPathComponent().lastPathComponent == "Instruments" })
        XCTAssertTrue(client.requests[0].url!.absoluteString.contains("detail=6"))
        XCTAssertEqual(session.status, .done("Split into three deck parts and 4 instruments."))
    }

    func testFailuresLeaveTheDeckAlone() {
        let client = FakeSplitter()
        let session = makeSession(client)
        var handed = false
        session.onStems = { _ in handed = true }

        client.splitStatus = 401
        client.splitBody = #"{"error":"The splitter secret is missing or wrong."}"#
        session.split(source)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(session.status, .failed("The splitter secret is missing or wrong."))

        client.splitStatus = 200
        client.splitBody = #"{"id":"0123456789abcdef","stems":["backing","rhythm","vocals"],"parts":[]}"#
        client.missing = ["rhythm.wav"]
        session.split(source)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(session.status, .failed("The splitter did not send back the Rhythm part (code 404)."))
        XCTAssertFalse(handed)
    }

    func testASongOutsideTheProjectsFolderGoesUnderSplits() {
        let session = makeSession(FakeSplitter())
        let elsewhere = URL(fileURLWithPath: "/Users/someone/Downloads/My: Song?.mp3")
        XCTAssertEqual(session.folder(for: elsewhere).path, root.appendingPathComponent("Splits/My Song parts").path)
    }

    func testSetupFileIsImportedOnceAndDeleted() throws {
        let file = root.appendingPathComponent("splitter-setup.json")
        try Data(#"{"address":"http://my-mac.local:8765","secret":"handed-over"}"#.utf8).write(to: file)
        let secrets = MemorySecretStore()
        let session = SplitterSession(client: FakeSplitter(), secrets: secrets, root: root)
        var saved: SplitterSettings?
        session.onSettingsChanged = { saved = $0 }
        XCTAssertFalse(session.isConfigured)

        session.importSetup(from: file)
        XCTAssertTrue(session.isConfigured)
        XCTAssertEqual(secrets.read(StemSplitter.secretAccount), "handed-over")
        XCTAssertEqual(saved?.address, "http://my-mac.local:8765")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        // The secret is never part of the saved settings.
        XCTAssertFalse(String(data: try JSONEncoder().encode(saved), encoding: .utf8)!.contains("handed-over"))
    }

    /// The one-button flow: generate a song with vocals, then split it and fill the deck.
    func testGeneratedSongGoesStraightToTheSplitter() throws {
        let blueprint = VibeBlueprint(title: "Paper Lanterns", bpm: 94, key: MusicalKey(root: 9, scale: .minor), groove: "",
                                      chords: [.init(symbol: "Am7", notes: [57, 60, 64], beats: 4)],
                                      sections: [.init(name: "Verse 1", lines: ["one", "two"])], musicPrompt: "warm keys")
        let folder = try ProjectStore.save(blueprint, lyrics: blueprint.lyricsText, root: root)
        var songSettings = SongSettings()
        songSettings.lastProject = folder.path

        // The music service answers with a tiny WAV as an event stream.
        final class MusicClient: HTTPClient {
            func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
                let wav = MusicGenerator.wav(pcm16: Data(repeating: 0, count: 400), sampleRate: 48_000, channels: 2)
                let body = "data: {\"choices\":[{\"delta\":{\"audio\":{\"data\":\"\(wav.base64EncodedString())\"}}}]}\n\ndata: [DONE]"
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                DispatchQueue.main.async { completion(.success((Data(body.utf8), response))) }
            }
        }
        let keys = MemorySecretStore()
        keys.save("k", for: KeychainStore.openRouterAccount)
        let song = SongSession(settings: songSettings, client: MusicClient(), secrets: keys, root: root)
        let splitterClient = FakeSplitter()
        let splitter = makeSession(splitterClient)
        let bridge = BridgeController(config: .default, configURL: nil)
        let hub = AudioHub(settings: DeckSettings())
        bridge.link(session: song, teleprompter: Teleprompter(), hub: hub)
        bridge.link(splitter: splitter, hub: hub)
        song.restore()

        song.generateMusic(.song, thenSplit: true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertEqual(song.status, .done("Full song with AI vocals saved. Now splitting it into parts…"))
        XCTAssertEqual(splitterClient.requests.first?.url?.query, "name=Full%20song.wav&detail=4")
        XCTAssertEqual(splitter.status, .done("Split into backing, rhythm and vocals."))
        let parts = folder.appendingPathComponent("Full song parts")
        for name in ["Backing.wav", "Rhythm.wav", "Vocals.wav"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: parts.appendingPathComponent(name).path), name)
        }

        // Without the flag, nothing is sent to the splitter.
        song.generateMusic(.instrumental)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(splitterClient.requests.count, 4)
    }

    func testDeckIsFilledThroughTheBridgeLink() {
        let bridge = BridgeController(config: .default, configURL: nil)
        let hub = AudioHub(settings: DeckSettings())
        let session = makeSession(FakeSplitter())
        bridge.link(splitter: session, hub: hub)
        session.setEveryInstrument(true)
        XCTAssertTrue(bridge.config.splitter.everyInstrument)
        XCTAssertEqual(bridge.config.splitter.address, "my-mac.local:8765/")
    }
}
