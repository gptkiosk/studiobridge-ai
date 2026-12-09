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

    func testBeatboxHookAlignsBeatOneAndRendersUsableTimedDrumWAV() {
        let sr = 44100.0
        let total = Int(sr * 2.5)
        var samples = [Float](repeating: 0, count: total)
        var rng: UInt64 = 0x1234_5678_9ABC_DEF0

        // Simulate leading silence (0.35s) followed by 120 BPM "boom - tss - kah - tss"
        let hits: [(t: Double, kind: String)] = [
            (0.35, "kick"),
            (0.60, "hat"),
            (0.85, "snare"),
            (1.10, "hat"),
            (1.35, "kick"),
            (1.60, "hat"),
            (1.85, "snare"),
        ]
        for h in hits {
            let start = Int(h.t * sr)
            let len = Int(0.06 * sr)
            for i in 0..<len where start + i < total {
                let t = Double(i) / sr
                rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
                let noise = Float(Int64(bitPattern: rng) >> 40) / Float(1 << 23)
                switch h.kind {
                case "kick":
                    samples[start + i] += Float(0.85 * sin(2 * .pi * 90.0 * t) * exp(-t * 28.0))
                case "hat":
                    // High-frequency crisp sibilance (quiet relative to kick)
                    let sign: Float = (i % 2 == 0) ? 1 : -1
                    samples[start + i] += 0.14 * (noise * 0.5 + sign * 0.5) * Float(exp(-t * 65.0))
                default:
                    samples[start + i] += Float(0.50 * sin(2 * .pi * 320.0 * t) * exp(-t * 32.0)) + 0.35 * noise * Float(exp(-t * 30.0))
                }
            }
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bb-hook-\(UUID().uuidString.prefix(6))")
        let wavURL = dir.appendingPathComponent("beatbox.wav")
        defer { try? FileManager.default.removeItem(at: dir) }

        let hook = HookAnalyzer.analyzeBeatbox(samples: samples, sampleRate: sr, fallbackBPM: 120, wavOutputURL: wavURL)
        XCTAssertNotNil(hook)
        XCTAssertEqual(hook?.instrument, .beatbox)
        XCTAssertEqual(hook?.audioURL, wavURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: wavURL.path))
    }

    func testSongwriterGenrePlaybooksAndHitStructure() {
        let countryPrompt = Songwriter.userPrompt(title: "Jolene", artist: "Dolly Parton", genre: "Country", year: "1973", theme: "leaving town", angle: .storytelling)
        XCTAssertTrue(countryPrompt.contains("Country / Americana"))
        XCTAssertTrue(countryPrompt.contains("Storytelling song"))
        XCTAssertTrue(countryPrompt.contains("hit-song structure"))

        let hiphopPrompt = Songwriter.userPrompt(title: "HUMBLE.", artist: "Kendrick Lamar", genre: "Hip-Hop", year: "2017", angle: .groove)
        XCTAssertTrue(hiphopPrompt.contains("Hip-Hop / Rap"))
        XCTAssertTrue(hiphopPrompt.contains("Smooth Groove"))
    }

    func testBridgeControllerCapturesUnmappedMaschineBankNotesForDrumHook() {
        let bridge = BridgeController(config: AppConfig(), configURL: nil)
        var captured: [Int] = []
        bridge.onHookPadHit = { pad, _ in captured.append(pad) }
        // Simulate Maschine pads on an alternate octave/bank (notes 60, 61, 12) outside default 36...51
        bridge.handle(.noteOn(channel: 1, note: 60, velocity: 100), from: .pads)
        bridge.handle(.noteOn(channel: 1, note: 61, velocity: 100), from: .pads)
        bridge.handle(.noteOn(channel: 1, note: 12, velocity: 100), from: .pads)
        XCTAssertEqual(captured.count, 3)
        XCTAssertTrue(captured.allSatisfy { $0 >= 0 && $0 < 16 })
    }

    func testQuantizeAndPolishBeatSnapsOffGridHitsAndBuildsUsableBeatboxGroove() {
        // Off-grid sloppy beatbox hits at 120 BPM (16th = 0.125s, bar = 2.0s) with NO hi-hats detected
        let sloppy: [(time: Double, pad: Int, velocity: UInt8)] = [
            (0.00, 0, 110), // Kick near step 0
            (0.47, 1, 102), // Snare slightly early near step 4 (0.50s)
            (1.04, 0, 108), // Kick slightly late near step 8 (1.00s)
            (1.48, 1, 100), // Snare near step 12 (1.50s)
        ]
        let polished = HookAnalyzer.quantizeAndPolishBeat(events: sloppy, bpm: 120, isBeatbox: true)
        XCTAssertEqual(polished.bars, 1, "1-bar beat should not pad a dead-air 2nd bar")
        // Verify Kick on 0 & 8, Snare on 4 & 12, AND automatic 8th-note closed hi-hat groove added
        let kicks = polished.events.filter { $0.pad == 0 }
        let snares = polished.events.filter { $0.pad == 1 }
        let hats = polished.events.filter { $0.pad == 2 }
        XCTAssertEqual(kicks.count, 2)
        XCTAssertEqual(snares.count, 2)
        XCTAssertEqual(hats.count, 8, "Sparse beatbox should receive a subtle 8th-note hi-hat pocket")
        // Verify snapped timing is on exact 16th-note grid (0.0, 0.5, 1.0, 1.5s)
        XCTAssertEqual(snares[0].time, 0.50, accuracy: 0.001)
        XCTAssertEqual(kicks[1].time, 1.00, accuracy: 0.001)
    }

    func testQuantizePianoEventsLocksChordClustersToGrid() {
        // Sloppy Am chord + F chord at 120 BPM (bar = 2.0s, 16th = 0.125s)
        let sloppy: [(time: Double, note: UInt8, velocity: UInt8)] = [
            (0.00, 57, 90), (0.02, 60, 88), (0.04, 64, 85),
            (0.48, 53, 92), (0.50, 57, 90), (0.52, 60, 88),
        ]
        let q = HookAnalyzer.quantizePianoEvents(events: sloppy, bpm: 120)
        XCTAssertEqual(q.bars, 1)
        // All 3 notes of the first chord snap to 0.0s, all 3 notes of the second chord snap to 0.5s
        XCTAssertEqual(q.events.filter { abs($0.time - 0.0) < 0.001 }.count, 3)
        XCTAssertEqual(q.events.filter { abs($0.time - 0.5) < 0.001 }.count, 3)
    }
}
