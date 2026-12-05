import Foundation
import StudioBridgeCore
import XCTest

final class InstrumentHookTests: XCTestCase {
    func testPianoChordHookDetectsChordsKeyAndBPM() {
        // Am (A3 C4 E4) -> F (F3 A3 C4) -> C (C4 E4 G4) -> G (G3 B3 D4) at 100 BPM (0.6s per beat)
        let events: [(time: Double, note: UInt8)] = [
            (0.00, 57), (0.01, 60), (0.02, 64),
            (0.60, 53), (0.61, 57), (0.62, 60),
            (1.20, 60), (1.21, 64), (1.22, 67),
            (1.80, 55), (1.81, 59), (1.82, 62),
        ]
        let hook = HookAnalyzer.analyzePiano(events: events, fallbackBPM: 100)
        XCTAssertNotNil(hook)
        XCTAssertEqual(hook?.instrument, .piano)
        XCTAssertEqual(hook?.tokens, ["Am", "F", "C", "G"])
        XCTAssertEqual(hook?.bpm, 100)
        XCTAssertTrue(hook?.promptDescription.contains("Am -> F -> C -> G") ?? false)
    }

    func testDrumGrooveHookQuantizes16Steps() {
        // 120 BPM => 16th note = 0.125s. Kick on 1 & 9, Snare on 5 & 13.
        let events: [(time: Double, pad: Int)] = [
            (0.000, 0), // Kick step 1
            (0.500, 1), // Snare step 5
            (1.000, 0), // Kick step 9
            (1.500, 1), // Snare step 13
        ]
        let hook = HookAnalyzer.analyzeDrums(events: events, fallbackBPM: 120)
        XCTAssertNotNil(hook)
        XCTAssertEqual(hook?.instrument, .drums)
        XCTAssertEqual(hook?.bpm, 120)
        XCTAssertTrue(hook?.summary.contains("Kick") ?? false)
        XCTAssertTrue(hook?.summary.contains("Snare") ?? false)
        XCTAssertTrue(hook?.promptDescription.contains("Kick on 1,9") ?? false)
        XCTAssertTrue(hook?.promptDescription.contains("Snare on 5,13") ?? false)
    }

    func testGuitarAudioHookDetectsPluckedNotes() {
        let sr = 48000.0
        var samples: [Float] = []
        // Pluck A2 (110 Hz), C3 (130.81 Hz), E3 (164.81 Hz) for 0.35s each
        for freq in [110.0, 130.81, 164.81] {
            let count = Int(sr * 0.35)
            for i in 0..<count {
                let t = Double(i) / sr
                let env = Float(exp(-t * 3.0))
                let s = env * Float(0.7 * sin(2 * .pi * freq * t) + 0.25 * sin(4 * .pi * freq * t))
                samples.append(s)
            }
            // Brief gap
            samples.append(contentsOf: [Float](repeating: 0, count: Int(sr * 0.08)))
        }
        let hook = HookAnalyzer.analyzeGuitar(samples: samples, sampleRate: sr, fallbackBPM: 96)
        XCTAssertNotNil(hook)
        XCTAssertEqual(hook?.instrument, .guitar)
        XCTAssertTrue(hook?.tokens.contains("A2") ?? false)
        XCTAssertTrue(hook?.tokens.contains("C3") ?? false)
        XCTAssertTrue(hook?.tokens.contains("E3") ?? false)
    }

    func testSongwriterAndMusicGeneratorIncludeHookAndTypedReference() {
        let hook = RecordedHook(
            instrument: .piano,
            bpm: 94,
            key: MusicalKey(root: 9, scale: .minor),
            tokens: ["Am7", "Fmaj7"],
            durationSeconds: 4.0,
            summary: "Piano hook · ~94 BPM · A Minor · Am7 → Fmaj7",
            promptDescription: "Exact musician-recorded Piano hook (approx. 94 BPM, A Minor): Am7 -> Fmaj7."
        )

        // Both typed reference AND hook
        let combined = Songwriter.userPrompt(title: "Redbone", artist: "Childish Gambino", genre: "Funk", year: "2016", theme: "midnight drive", hook: hook)
        XCTAssertTrue(combined.contains("Redbone"))
        XCTAssertTrue(combined.contains("Am7 -> Fmaj7"))
        XCTAssertTrue(combined.contains("94 BPM"))

        // Hook-only (no typed reference song)
        let hookOnly = Songwriter.userPrompt(title: "", artist: "", genre: "", year: "", theme: "", hook: hook)
        XCTAssertTrue(hookOnly.contains("No reference song was given"))
        XCTAssertTrue(hookOnly.contains("Am7 -> Fmaj7"))

        // MusicGenerator prompt embeds hookDescription
        var bp = VibeBlueprint(
            title: "Night Shift",
            bpm: 94,
            key: MusicalKey(root: 9, scale: .minor),
            groove: "Warm lofi electric piano",
            chords: [VibeBlueprint.Chord(symbol: "Am7", notes: [57, 60, 64, 67], beats: 4)],
            sections: [],
            musicPrompt: "Warm lofi soul track"
        )
        bp.hookDescription = hook.promptDescription
        let musicPrompt = MusicGenerator.prompt(for: .instrumental, blueprint: bp, lyrics: "")
        XCTAssertTrue(musicPrompt.contains("Anchor the arrangement around this exact hook:"))
        XCTAssertTrue(musicPrompt.contains("Am7 -> Fmaj7"))
    }

    func testActualHookRendersPlayableWAVAndLoopsToSongDuration() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hook-test-\(UUID().uuidString.prefix(6))")
        let pianoURL = dir.appendingPathComponent("piano.wav")
        let drumURL = dir.appendingPathComponent("drums.wav")
        let loopURL = dir.appendingPathComponent("piano-loop.wav")
        defer { try? FileManager.default.removeItem(at: dir) }

        let pianoEvents: [(time: Double, note: UInt8, velocity: UInt8)] = [
            (0.0, 57, 100), (0.01, 60, 96), (0.02, 64, 92),
            (0.6, 53, 100), (0.61, 57, 96), (0.62, 60, 92),
        ]
        XCTAssertTrue(HookAnalyzer.renderPianoHook(events: pianoEvents, bpm: 100, to: pianoURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pianoURL.path))

        let drumEvents: [(time: Double, pad: Int, velocity: UInt8)] = [
            (0.0, 0, 110), (0.5, 1, 105), (1.0, 0, 110), (1.5, 1, 105),
        ]
        XCTAssertTrue(HookAnalyzer.renderDrumHook(events: drumEvents, bpm: 120, to: drumURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: drumURL.path))

        XCTAssertTrue(HookAnalyzer.renderLoopedHook(sourceURL: pianoURL, targetDuration: 12.0, to: loopURL))
        XCTAssertTrue(FileManager.default.fileExists(atPath: loopURL.path))
    }
}
