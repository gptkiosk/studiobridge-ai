import Foundation
import StudioBridgeCore
import XCTest

final class LineTrainerTests: XCTestCase {
    func testPitchScorerMastersInKeyVocalAndRejectsOffKeyOrSilence() {
        let cMajor = MusicalKey(root: 0, scale: .major)
        let guide: [UInt8] = [60, 64, 67] // C, E, G

        // 1. Silent / too few samples -> never mastered
        var silent = LinePitchScorer(masteryThreshold: 78)
        XCTAssertFalse(silent.hasEnoughVoice)
        XCTAssertEqual(silent.score, 0)
        XCTAssertFalse(silent.isMastered)

        // 2. Accurate singing on C4, E4, G4 (within ±15 cents) -> mastered
        var good = LinePitchScorer(masteryThreshold: 78)
        let goodReadings = [
            TunerReading(noteName: "C4", pitchClass: "C", midiNote: 60, frequency: 261.6, cents: 4),
            TunerReading(noteName: "C4", pitchClass: "C", midiNote: 60, frequency: 262.0, cents: 8),
            TunerReading(noteName: "E4", pitchClass: "E", midiNote: 64, frequency: 329.6, cents: -5),
            TunerReading(noteName: "G4", pitchClass: "G", midiNote: 67, frequency: 392.0, cents: 10),
            TunerReading(noteName: "G4", pitchClass: "G", midiNote: 67, frequency: 391.0, cents: -6),
        ]
        for r in goodReadings { good.record(r, targetNotes: guide, activeKey: cMajor) }
        XCTAssertTrue(good.hasEnoughVoice)
        XCTAssertGreaterThanOrEqual(good.score, 95)
        XCTAssertTrue(good.isMastered)

        // 3. Off-key singing (C#, F#, G#) -> low score, not mastered
        var offKey = LinePitchScorer(masteryThreshold: 78)
        let badReadings = [
            TunerReading(noteName: "C#4", pitchClass: "C#", midiNote: 61, frequency: 277.2, cents: 0),
            TunerReading(noteName: "F#4", pitchClass: "F#", midiNote: 66, frequency: 370.0, cents: 0),
            TunerReading(noteName: "G#4", pitchClass: "G#", midiNote: 68, frequency: 415.3, cents: 0),
            TunerReading(noteName: "D#4", pitchClass: "D#", midiNote: 63, frequency: 311.1, cents: 0),
            TunerReading(noteName: "A#4", pitchClass: "A#", midiNote: 70, frequency: 466.2, cents: 0),
        ]
        for r in badReadings { offKey.record(r, targetNotes: guide, activeKey: cMajor) }
        XCTAssertTrue(offKey.hasEnoughVoice)
        XCTAssertLessThan(offKey.score, 30)
        XCTAssertFalse(offKey.isMastered)
    }

    func testTrainerProgressAdvancesOnlyWhenMasteredAndCompletesSong() {
        var progress = LineTrainerProgress()
        // Failed attempt on line 0: does NOT mark mastered
        progress.recordAttempt(line: 0, score: 62, mastered: false)
        XCTAssertFalse(progress.masteredLines.contains(0))
        XCTAssertEqual(progress.bestScores[0], 62)

        // Mastered line 0 -> next line is 1
        progress.recordAttempt(line: 0, score: 88, mastered: true)
        XCTAssertTrue(progress.masteredLines.contains(0))
        XCTAssertEqual(progress.bestScores[0], 88)
        XCTAssertEqual(progress.nextLine(after: 0, totalLines: 3), 1)

        // Master lines 1 and 2 -> all mastered (nil)
        progress.recordAttempt(line: 1, score: 84, mastered: true)
        progress.recordAttempt(line: 2, score: 91, mastered: true)
        XCTAssertNil(progress.nextLine(after: 2, totalLines: 3))
    }
}
