import Foundation
import StudioBridgeCore
import XCTest

final class SongMaintenanceTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SongMaintenanceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeFixture() throws -> (projects: URL, stems: URL, songDir: URL, relatedStem1: URL, relatedStem2: URL, otherStem: URL) {
        let root = try makeTempDir()
        let projects = root.appendingPathComponent("Projects", isDirectory: true)
        let stems = root.appendingPathComponent("Stems", isDirectory: true)
        let songDir = projects.appendingPathComponent("Keep the Lamp Low", isDirectory: true)
        let takesDir = songDir.appendingPathComponent("Takes", isDirectory: true)
        try FileManager.default.createDirectory(at: takesDir, withIntermediateDirectories: true)
        try "Verse 1\nHello world".write(to: songDir.appendingPathComponent("Lyrics.txt"), atomically: true, encoding: .utf8)
        try Data(repeating: 0x11, count: 4096).write(to: songDir.appendingPathComponent("Full song.wav"))
        try Data(repeating: 0x22, count: 2048).write(to: takesDir.appendingPathComponent("take1.wav"))

        let relatedStem1 = stems.appendingPathComponent("keep-the-lamp-low-a1b2c3", isDirectory: true)
        let relatedStem2 = stems.appendingPathComponent("keep-the-lamp-low-voice-d4e5f6", isDirectory: true)
        let otherStem = stems.appendingPathComponent("paper-lanterns-999999", isDirectory: true)
        for dir in [relatedStem1, relatedStem2, otherStem] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 0x33, count: 1024).write(to: dir.appendingPathComponent("Drums.wav"))
        }

        return (projects, stems, songDir, relatedStem1, relatedStem2, otherStem)
    }

    func testScanMatchesRelatedStemsAndComputesMetadata() throws {
        let fx = try makeFixture()
        let items = SongMaintenance.scan(projectsRoot: fx.projects, stemsRoot: fx.stems)
        XCTAssertEqual(items.count, 1)
        let item = items[0]
        XCTAssertEqual(item.name, "Keep the Lamp Low")
        XCTAssertTrue(item.hasLyrics)
        XCTAssertTrue(item.hasRecordings)
        XCTAssertTrue(item.hasAudio)
        XCTAssertGreaterThanOrEqual(item.projectBytes, 4096 + 2048)
        XCTAssertEqual(item.relatedStemFolders.count, 2)
        XCTAssertEqual(item.relatedStemsBytes, 2048)
    }

    func testCleanupDefaultPreservesCustomStems() throws {
        let fx = try makeFixture()
        let items = SongMaintenance.scan(projectsRoot: fx.projects, stemsRoot: fx.stems)
        let report = try SongMaintenance.cleanup(item: items[0]) // removeRelatedStems defaults to false

        XCTAssertTrue(report.trashedProject)
        XCTAssertEqual(report.trashedStemFolders, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.songDir.path), "Song project folder should be cleaned up")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fx.relatedStem1.path), "Custom stems should be preserved by default")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fx.relatedStem2.path), "Voice stems should be preserved by default")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fx.otherStem.path), "Other songs' stems must stay untouched")
    }

    func testCleanupWithOptInAlsoRemovesRelatedStemsOnly() throws {
        let fx = try makeFixture()
        let items = SongMaintenance.scan(projectsRoot: fx.projects, stemsRoot: fx.stems)
        let report = try SongMaintenance.cleanup(item: items[0], removeRelatedStems: true)

        XCTAssertTrue(report.trashedProject)
        XCTAssertEqual(report.trashedStemFolders, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.songDir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.relatedStem1.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fx.relatedStem2.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fx.otherStem.path), "Unrelated song's stems must stay untouched")
    }

    func testBackupCreatesValidZipArchive() throws {
        let fx = try makeFixture()
        let items = SongMaintenance.scan(projectsRoot: fx.projects, stemsRoot: fx.stems)
        let zipURL = fx.projects.deletingLastPathComponent().appendingPathComponent("Keep the Lamp Low Backup.zip")
        try SongMaintenance.backup(item: items[0], includeRelatedStems: true, to: zipURL)

        let data = try Data(contentsOf: zipURL)
        XCTAssertGreaterThan(data.count, 100)
        // ZIP magic bytes: PK\x03\x04
        XCTAssertEqual(Array(data.prefix(2)), [0x50, 0x4B])
    }
}
