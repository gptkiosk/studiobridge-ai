import XCTest
@testable import StudioBridgeCore

final class LyricAlignerTests: XCTestCase {
    private func heard(_ text: String, start: Double, step: Double = 0.5) -> [LyricAligner.Word] {
        return text.split(separator: " ").enumerated().map { LyricAligner.Word(text: String($0.element), time: start + Double($0.offset) * step) }
    }

    func testLinesGetTheTimeOfTheirFirstWord() throws {
        let lines = ["Mud on my laces", "Flashlight going yellow", "Your coat is hanging"]
        let words = heard("Mud on my laces", start: 10) + heard("flashlight going yellow", start: 14) + heard("your coat is hanging", start: 19)
        let outcome = try XCTUnwrap(LyricAligner.align(lines: lines, words: words))
        XCTAssertEqual(outcome.times, [10, 14, 19])
        XCTAssertEqual(outcome.matched, 1, accuracy: 0.001)
    }

    func testMishearingsAdLibsAndPunctuationAreTolerated() throws {
        let lines = ["Mud on my laces, from the ditch", "Flashlight goin' yellow", "Paper lanterns burning"]
        // An invented opening phrase, a misheard word, an ad-lib, and a plural mismatch.
        let words = heard("I'm not sure", start: 0) + heard("Mud on my faces from the ditch", start: 10)
            + heard("oh yeah", start: 13.5) + heard("Flashlight going yellow", start: 15) + heard("Paper lantern burning", start: 20)
        let outcome = try XCTUnwrap(LyricAligner.align(lines: lines, words: words))
        XCTAssertEqual(outcome.times, [10, 15, 20])
        XCTAssertGreaterThan(outcome.matched, 0.85)
    }

    func testAMissedOpeningWordBacksTheLineUpALittle() throws {
        let lines = ["Hold the night a little longer"]
        let words = [LyricAligner.Word(text: "night", time: 8.6), .init(text: "a", time: 9), .init(text: "little", time: 9.3), .init(text: "longer", time: 9.8)]
        let outcome = try XCTUnwrap(LyricAligner.align(lines: lines, words: words))
        XCTAssertEqual(outcome.times[0], 8.0, accuracy: 0.001)      // two words earlier, 0.3 s each
    }

    func testUnheardLinesAreSpacedBetweenTheirNeighbours() throws {
        let lines = ["first line here", "completely missed words", "another unheard phrase", "final line there"]
        let words = heard("first line here", start: 4) + heard("final line there", start: 16)
        let outcome = try XCTUnwrap(LyricAligner.align(lines: lines, words: words))
        XCTAssertEqual(outcome.times, [4, 8, 12, 16])
    }

    func testTimesNeverRunBackwardsAndARepeatedChorusUsesItsFirstPass() throws {
        let lines = ["verse opens softly now", "chorus rises higher up"]
        let words = heard("verse opens softly now", start: 5) + heard("chorus rises higher up", start: 12) + heard("chorus rises higher up", start: 40)
        let outcome = try XCTUnwrap(LyricAligner.align(lines: lines, words: words))
        XCTAssertEqual(outcome.times, [5, 12])
        XCTAssertEqual(outcome.times, outcome.times.sorted())
    }

    func testUnrelatedRecordingIsRefused() {
        let lines = ["Mud on my laces from the ditch", "Flashlight going yellow"]
        XCTAssertNil(LyricAligner.align(lines: lines, words: heard("completely different words about something else entirely", start: 1)))
        XCTAssertNil(LyricAligner.align(lines: lines, words: []))
        XCTAssertNil(LyricAligner.align(lines: [], words: heard("mud on my laces", start: 1)))
    }

    func testSimilarWords() {
        XCTAssertTrue(LyricAligner.similar("going", "goin"))
        XCTAssertTrue(LyricAligner.similar("lanterns", "lantern"))
        XCTAssertTrue(LyricAligner.similar("laces", "faces"))
        XCTAssertFalse(LyricAligner.similar("the", "she"))          // short words must match exactly
        XCTAssertFalse(LyricAligner.similar("night", "light house".replacingOccurrences(of: " ", with: "")))
        XCTAssertFalse(LyricAligner.similar("yellow", "window"))
    }

    func testServiceAnswer() throws {
        let words = try LyricAligner.words(from: Data(#"{"words":[{"w":"Mud","t":15.64},{"w":"on","t":16}],"seconds":164.8}"#.utf8), status: 200)
        XCTAssertEqual(words, [.init(text: "Mud", time: 15.64), .init(text: "on", time: 16)])
        XCTAssertThrowsError(try LyricAligner.words(from: Data(#"{"error":"Another song is being worked on. Try again in a minute."}"#.utf8), status: 429))
    }

    func testTeleprompterTakesAutomaticTimingsAndSavesThem() {
        let prompter = Teleprompter()
        prompter.setText("a\nb\nc")
        var saved: [Double]?
        prompter.onTimingsChanged = { saved = $1 }
        prompter.applyTimings([1, 2])                   // wrong count: ignored
        XCTAssertFalse(prompter.hasTimings)
        prompter.applyTimings([1, 2, 3])
        XCTAssertTrue(prompter.hasTimings)
        XCTAssertEqual(saved, [1, 2, 3])
    }
}
