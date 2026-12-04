import Foundation
import StudioBridgeCore
import XCTest

final class StemLibraryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("studiobridge-stemlib-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: nil)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testClassifiesCommonStemNames() {
        XCTAssertEqual(StemLibrary.classify("Lead_Vocal_Dry"), .vocals)
        XCTAssertEqual(StemLibrary.classify("BGV_Harmony"), .vocals)
        XCTAssertEqual(StemLibrary.classify("808_Sub_Bass"), .rhythm)
        XCTAssertEqual(StemLibrary.classify("Acoustic_Drum_Loop_94bpm"), .rhythm)
        XCTAssertEqual(StemLibrary.classify("Acoustic_Guitar_Strum"), .backing)
        XCTAssertEqual(StemLibrary.classify("Yamaha_Electric_Piano"), .backing)
    }

    func testDetectsBPMAndKeyHints() {
        XCTAssertEqual(StemLibrary.detectBPM(in: "Soul_Groove_94bpm_Am"), 94)
        XCTAssertEqual(StemLibrary.detectBPM(in: "Acoustic_BPM_118_Gmaj"), 118)
        XCTAssertNil(StemLibrary.detectBPM(in: "Track_01_Guitar"))

        XCTAssertEqual(StemLibrary.detectKey(in: "Soul_Groove_94bpm_Am"), MusicalKey(root: 9, scale: .minor))
        XCTAssertEqual(StemLibrary.detectKey(in: "Acoustic_118_Gmaj"), MusicalKey(root: 7, scale: .major))
        XCTAssertEqual(StemLibrary.detectKey(in: "Midnight_F#m_Loop"), MusicalKey(root: 6, scale: .minor))
        XCTAssertNil(StemLibrary.detectKey(in: "Drums_Only_100bpm"))
    }

    func testImportsStemFolderAndScansLocalLibrary() throws {
        let pack = root.appendingPathComponent("Autumn_Soul_96bpm_Dm", isDirectory: true)
        try FileManager.default.createDirectory(at: pack, withIntermediateDirectories: true, attributes: nil)
        let silence = MusicGenerator.wav(pcm16: Data(count: 8_000 * 2), sampleRate: 8_000, channels: 1)
        for name in ["Lead_Vocals.wav", "Drums.wav", "Bass.wav", "Acoustic_Guitar.wav", "Piano.wav"] {
            try silence.write(to: pack.appendingPathComponent(name))
        }
        try silence.write(to: root.appendingPathComponent("Shaker_Loop.wav"))

        let entries = StemLibrary.scanLocalLibrary(at: root)
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.contains { if case .pack(5) = $0.kind { return true }; return false })
        XCTAssertTrue(entries.contains { if case .audioFile(.rhythm) = $0.kind { return true }; return false })

        let dest = root.appendingPathComponent("Imported", isDirectory: true)
        let imported = try StemLibrary.importPack(from: pack, into: dest)
        XCTAssertEqual(imported.totalFiles, 5)
        XCTAssertEqual(imported.vocals.count, 1)
        XCTAssertEqual(imported.rhythm.count, 2)
        XCTAssertEqual(imported.backing.count, 2)
        XCTAssertEqual(imported.bpm, 96)
        XCTAssertEqual(imported.key, MusicalKey(root: 2, scale: .minor))
    }

    func testFreesoundSearchAndParsing() throws {
        let request = try XCTUnwrap(StemLibrary.freesoundSearchRequest(query: "acoustic guitar loop", apiKey: "test-token"))
        XCTAssertTrue(request.url?.absoluteString.contains("freesound.org/apiv2/search/text/") == true)
        XCTAssertTrue(request.url?.absoluteString.contains("token=test-token") == true)

        let json = Data(#"""
        {"results":[
          {"id":42,"name":"Warm Acoustic Strum 92bpm","duration":14.5,"username":"folkmaker",
           "license":"https://creativecommons.org/publicdomain/zero/1.0/",
           "previews":{"preview-hq-mp3":"https://cdn.freesound.org/previews/0/42-hq.mp3"}}
        ]}
        """#.utf8)
        let items = try StemLibrary.parseFreesoundResults(json, status: 200)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].name, "Warm Acoustic Strum 92bpm")
        XCTAssertEqual(items[0].shortLicense, "CC0 (Public Domain)")
        XCTAssertEqual(items[0].previewURL?.absoluteString, "https://cdn.freesound.org/previews/0/42-hq.mp3")

        XCTAssertThrowsError(try StemLibrary.parseFreesoundResults(Data(), status: 401))
    }
}
