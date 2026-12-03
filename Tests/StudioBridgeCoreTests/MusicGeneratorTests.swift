import XCTest
@testable import StudioBridgeCore

private final class OneShotClient: HTTPClient {
    var status = 200
    var body = Data()
    private(set) var requests: [URLRequest] = []
    func send(_ request: URLRequest, completion: @escaping (Result<(Data, HTTPURLResponse), Error>) -> Void) {
        requests.append(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        let body = self.body
        DispatchQueue.main.async { completion(.success((body, response))) }
    }
}

/// An event stream that delivers `audio` as base64 split across several chunks.
private func stream(_ audio: Data, pieces: Int = 3, text: String = "") -> Data {
    let encoded = audio.base64EncodedString()
    let size = max(4, (encoded.count / pieces / 4) * 4)
    var lines = [": OPENROUTER PROCESSING", ""]
    var index = encoded.startIndex
    while index < encoded.endIndex {
        let end = encoded.index(index, offsetBy: size, limitedBy: encoded.endIndex) ?? encoded.endIndex
        lines.append("data: {\"choices\":[{\"delta\":{\"audio\":{\"data\":\"\(encoded[index..<end])\"}}}]}")
        lines.append("")
        index = end
    }
    if !text.isEmpty { lines.append("data: {\"choices\":[{\"delta\":{\"content\":\"\(text)\"}}]}") }
    lines.append("data: [DONE]")
    return Data(lines.joined(separator: "\n").utf8)
}

final class MusicGeneratorTests: XCTestCase {
    private let example = VibeBlueprint(
        title: "Paper Lanterns", bpm: 94, key: MusicalKey(root: 9, scale: .minor), groove: "Laid back.",
        chords: [.init(symbol: "Am7", notes: [57, 60, 64, 67], beats: 4), .init(symbol: "Fmaj7", notes: [53, 57, 60, 64], beats: 4)],
        sections: [.init(name: "Verse 1", lines: ["Streetlights hum"])], musicPrompt: "Warm keys, deep bass.")

    func testRequestAsksForStreamedAudio() throws {
        let request = MusicGenerator.request(for: .clip, prompt: "p", apiKey: "test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "google/lyria-3-clip-preview")
        XCTAssertEqual(body["modalities"] as? [String], ["text", "audio"])
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(MusicGenerator.Kind.song.model, "google/lyria-3-pro-preview")
    }

    func testPrompts() {
        let clip = MusicGenerator.prompt(for: .clip, blueprint: example, lyrics: "la")
        XCTAssertTrue(clip.contains("Warm keys, deep bass."))
        XCTAssertTrue(clip.contains("Tempo: 94 BPM. Key: A Minor."))
        XCTAssertTrue(clip.contains("Am7 - Fmaj7"))
        XCTAssertTrue(clip.contains("no vocals"))
        XCTAssertFalse(clip.contains("la\n") || clip.hasSuffix("la"))
        let song = MusicGenerator.prompt(for: .song, blueprint: example, lyrics: "[Verse 1]\nStreetlights hum\n")
        XCTAssertTrue(song.hasSuffix("[Verse 1]\nStreetlights hum"))
    }

    func testChunkedStreamIsReassembledAndFormatsAreRecognised() throws {
        let wav = MusicGenerator.wav(pcm16: Data((0..<4000).map { UInt8($0 % 251) }), sampleRate: 44_100, channels: 2)
        let output = try MusicGenerator.parse(body: stream(wav, text: "sung words"), status: 200)
        XCTAssertEqual(output.audio, wav)
        XCTAssertEqual(output.fileExtension, "wav")
        XCTAssertFalse(output.guessedFormat)
        XCTAssertEqual(output.text, "sung words")

        let mp3 = Data([0xFF, 0xFB, 0x90, 0x00] + [UInt8](repeating: 7, count: 500))
        XCTAssertEqual(try MusicGenerator.parse(body: stream(mp3), status: 200).fileExtension, "mp3")
        let tagged = Data(Array("ID3".utf8) + [UInt8](repeating: 0, count: 100))
        XCTAssertEqual(try MusicGenerator.parse(body: stream(tagged), status: 200).fileExtension, "mp3")
    }

    func testUnknownAudioIsWrappedAsAWavAndFlagged() throws {
        let raw = Data((0..<960).map { UInt8($0 % 200) })
        let output = try MusicGenerator.parse(body: stream(raw), status: 200)
        XCTAssertTrue(output.guessedFormat)
        XCTAssertEqual(output.fileExtension, "wav")
        XCTAssertEqual(output.audio.count, raw.count + 44)
        XCTAssertEqual(Array(output.audio.prefix(4)), Array("RIFF".utf8))
        XCTAssertEqual(output.audio.suffix(raw.count), raw)
    }

    func testSeparatelyPaddedFragmentsAndWholeJSONAnswers() throws {
        let first = Data([1, 2, 3, 4]), second = Data([5, 6, 7, 8, 9])       // each pads with "="
        XCTAssertEqual(MusicGenerator.decode([first.base64EncodedString(), second.base64EncodedString()]), first + second)
        let whole = #"{"choices":[{"message":{"content":"hi","audio":{"data":"\#(Data(Array("RIFFxxxxWAVE".utf8)).base64EncodedString())"}}}]}"#
        let output = try MusicGenerator.parse(body: Data(whole.utf8), status: 200)
        XCTAssertEqual(output.fileExtension, "wav")
        XCTAssertEqual(output.text, "hi")
    }

    func testErrors() {
        func message(_ body: String, _ status: Int) -> String {
            do { _ = try MusicGenerator.parse(body: Data(body.utf8), status: status); return "no error" } catch { return error.localizedDescription }
        }
        XCTAssertTrue(message(#"{"error":{"code":402,"message":"Insufficient credits"}}"#, 402).contains("no credit"))
        XCTAssertTrue(message("data: {\"error\":{\"code\":502,\"message\":\"Upstream failed\"}}\n\ndata: [DONE]", 200).contains("Upstream failed"))
        XCTAssertTrue(message("data: {\"choices\":[{\"delta\":{\"content\":\"sorry\"}}]}\n\ndata: [DONE]", 200).contains("without any audio"))
        XCTAssertTrue(message("", 503).contains("503"))
    }

    func testGeneratedAudioIsSavedLoggedAndHandedToTheDeck() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try ProjectStore.save(example, lyrics: example.lyricsText, root: root)
        var settings = SongSettings()
        settings.lastProject = folder.path
        let client = OneShotClient()
        let secrets = MemorySecretStore()
        secrets.save("secret-key-value", for: KeychainStore.openRouterAccount)
        let session = SongSession(settings: settings, client: client, secrets: secrets, root: root)
        session.restore()
        var handed: (URL, MusicGenerator.Kind, Bool)?
        session.onAudioGenerated = { handed = ($0, $1, $2) }

        let wav = MusicGenerator.wav(pcm16: Data(repeating: 0, count: 2000), sampleRate: 48_000, channels: 2)
        client.body = stream(wav)
        session.generateMusic(.instrumental)
        XCTAssertTrue(session.isWorking)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertEqual(handed?.0.lastPathComponent, "Instrumental.wav")
        XCTAssertEqual(handed?.2, false)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Instrumental.wav")), wav)
        XCTAssertEqual(session.status, .done("Full instrumental saved and loaded on the Karaoke tab."))
        let log = try String(contentsOf: folder.appendingPathComponent("Generation log.txt"), encoding: .utf8)
        XCTAssertTrue(log.contains("model: google/lyria-3-pro-preview"))
        XCTAssertTrue(log.contains("audio start (hex): 52 49 46 46"))
        XCTAssertFalse(log.contains("secret-key-value"))

        // No credit: nothing is handed over, and the reason is recorded.
        handed = nil
        client.status = 402
        client.body = Data(#"{"error":{"code":402,"message":"Insufficient credits"}}"#.utf8)
        session.generateMusic(.clip)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(handed)
        XCTAssertEqual(client.requests.count, 2)
        if case let .failed(text) = session.status { XCTAssertTrue(text.contains("no credit")) } else { XCTFail("expected a failure") }
    }
}
