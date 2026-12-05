import AVFoundation
import StudioBridgeCore
import XCTest

final class VoiceToStemTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceToStemTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testBeatboxDetectsAndClassifiesKickSnareAndHiHat() {
        let rate = 44_100.0
        let totalSamples = Int(rate * 2.0)
        var samples = [Float](repeating: 0, count: totalSamples)

        // 1. Kick ("boom") at 0.05s: 90 Hz sine burst with fast exponential decay
        let kickStart = Int(0.05 * rate)
        for i in 0..<Int(0.12 * rate) {
            let t = Double(i) / rate
            let env = Float(exp(-t * 25.0))
            samples[kickStart + i] += env * 0.9 * Float(sin(2.0 * Double.pi * 90.0 * t))
        }

        // 2. Hi-hat ("tss") at 0.55s: high-frequency alternating noise burst (high ZCR + >3kHz energy)
        let hatStart = Int(0.55 * rate)
        for i in 0..<Int(0.06 * rate) {
            let t = Double(i) / rate
            let env = Float(exp(-t * 45.0))
            let highTone = Float(sin(2.0 * Double.pi * 6800.0 * t) + 0.6 * sin(2.0 * Double.pi * 9200.0 * t))
            samples[hatStart + i] += env * 0.5 * highTone
        }

        // 3. Snare ("kah") at 1.05s: mid-band 650 Hz + 1100 Hz punch
        let snareStart = Int(1.05 * rate)
        for i in 0..<Int(0.10 * rate) {
            let t = Double(i) / rate
            let env = Float(exp(-t * 28.0))
            let midTone = Float(sin(2.0 * Double.pi * 650.0 * t) + 0.5 * sin(2.0 * Double.pi * 1150.0 * t))
            samples[snareStart + i] += env * 0.7 * midTone
        }

        let result = VoiceToStem.analyzeBeatbox(samples: samples, sampleRate: rate, bpm: 120, quantize: .off, sensitivity: 0.6)
        XCTAssertEqual(result.drumHits.count, 3, "Expected 3 distinct drum hits")
        XCTAssertEqual(result.drumHits[0].pad, 0, "Low 90Hz thump should classify as Kick (pad 0)")
        XCTAssertTrue(result.drumHits[1].pad == 2 || result.drumHits[1].pad == 3, "High-frequency burst should classify as Hi-Hat (pad 2 or 3)")
        XCTAssertEqual(result.drumHits[2].pad, 1, "Mid-band transient should classify as Snare (pad 1)")
    }

    func testMelodyTracksHummedNotesAndSnapsToKey() {
        let rate = 44_100.0
        // 4 notes, 0.5s each at 120 BPM (quarter notes):
        // C4 (261.63 Hz), slightly sharp E4 (335 Hz -> snaps to E4=64), G4 (392.00 Hz), C5 (523.25 Hz)
        let freqs: [Double] = [261.63, 335.0, 392.00, 523.25]
        let noteDur = 0.50
        var samples = [Float](repeating: 0, count: Int(Double(freqs.count) * noteDur * rate))

        for (idx, freq) in freqs.enumerated() {
            let start = Int(Double(idx) * noteDur * rate)
            let len = Int((noteDur - 0.04) * rate) // small breath gap between notes
            for i in 0..<len {
                let t = Double(i) / rate
                // Smooth attack/release envelope + fundamental + 2nd harmonic (voice-like)
                let attack = min(1.0, t / 0.02)
                let release = min(1.0, (Double(len - i) / rate) / 0.02)
                let env = Float(attack * release)
                let wave = Float(sin(2.0 * Double.pi * freq * t) + 0.35 * sin(2.0 * Double.pi * freq * 2.0 * t))
                samples[start + i] = env * 0.55 * wave
            }
        }

        let cMajor = MusicalKey(root: 0, scale: .major)
        let result = VoiceToStem.analyzeMelody(
            samples: samples,
            sampleRate: rate,
            bpm: 120,
            key: cMajor,
            snapToKey: true,
            quantize: .eighth,
            octaveShift: 0,
            addChords: true
        )

        XCTAssertEqual(result.melodyNotes.count, 4, "Expected 4 hummed notes")
        let pitches = result.melodyNotes.map { $0.midiNote }
        XCTAssertEqual(pitches, [60, 64, 67, 72], "Expected C4, E4, G4, C5 in C Major")
        XCTAssertFalse(result.chordNotes.isEmpty, "Auto-harmonize should generate backing chords")
        for chordNote in result.chordNotes {
            XCTAssertTrue(cMajor.contains(chordNote.midiNote), "Chord note \(chordNote.midiNote) should be in C Major")
        }
    }

    func testOfflineMelodyRenderAndMIDIExport() throws {
        try XCTSkipUnless(DrumKit.isAvailable, "macOS gs_instruments.dls not available on this host")
        let dir = try makeTempDir()
        let wavURL = dir.appendingPathComponent("melody.wav")
        let midiURL = dir.appendingPathComponent("melody.mid")

        let notes = [
            MelodyNote(id: 0, start: 0.0, duration: 0.45, midiNote: 60, velocity: 100),
            MelodyNote(id: 1, start: 0.5, duration: 0.45, midiNote: 64, velocity: 96),
            MelodyNote(id: 2, start: 1.0, duration: 0.45, midiNote: 67, velocity: 104),
        ]

        try VoiceToStem.renderMelody(notes: notes, instrument: .grandPiano, to: wavURL)
        let rendered = try AVAudioFile(forReading: wavURL)
        XCTAssertGreaterThan(rendered.length, 44_100, "Rendered WAV should contain audio frames")

        try VoiceToStem.writeMIDI(melodyNotes: notes, instrument: .grandPiano, bpm: 120, to: midiURL)
        let midiData = try Data(contentsOf: midiURL)
        XCTAssertGreaterThan(midiData.count, 30)
        // Verify MThd header
        XCTAssertEqual(Array(midiData.prefix(4)), [0x4D, 0x54, 0x68, 0x64])
    }

    func testLoopDrumsAndMelodyMultiplyBarsCleanly() {
        let hits = [DrumHit(time: 0.0, pad: 0, velocity: 100), DrumHit(time: 0.5, pad: 1, velocity: 95)]
        let looped = VoiceToStem.loopDrums(hits, barCount: 1, bpm: 120, times: 2)
        XCTAssertEqual(looped.count, 4)
        XCTAssertEqual(looped[2].time, 2.0, accuracy: 0.001)
        XCTAssertEqual(looped[3].time, 2.5, accuracy: 0.001)
    }

    func testQuietHiHatDetectedBetweenLoudKicks() {
        let rate = 44_100.0
        var samples = [Float](repeating: 0, count: Int(rate * 1.6))

        // Loud kick at 0.05s (amplitude 0.95)
        for i in 0..<Int(0.11 * rate) {
            let t = Double(i) / rate
            samples[Int(0.05 * rate) + i] += Float(exp(-t * 25.0)) * 0.95 * Float(sin(2.0 * Double.pi * 88.0 * t))
        }
        // Very quiet crisp hi-hat at 0.55s (amplitude 0.06 — 15x quieter than kick!)
        for i in 0..<Int(0.05 * rate) {
            let t = Double(i) / rate
            samples[Int(0.55 * rate) + i] += Float(exp(-t * 50.0)) * 0.06 * Float(sin(2.0 * Double.pi * 7200.0 * t))
        }
        // Loud kick at 1.05s (amplitude 0.95)
        for i in 0..<Int(0.11 * rate) {
            let t = Double(i) / rate
            samples[Int(1.05 * rate) + i] += Float(exp(-t * 25.0)) * 0.95 * Float(sin(2.0 * Double.pi * 88.0 * t))
        }

        let result = VoiceToStem.analyzeBeatbox(samples: samples, sampleRate: rate, bpm: 120, quantize: .off, sensitivity: 0.68, micBoost: 1.5)
        XCTAssertEqual(result.drumHits.count, 3, "Quiet hi-hat between loud kicks should not be dropped")
        XCTAssertEqual(result.drumHits[0].pad, 0)
        XCTAssertTrue(result.drumHits[1].pad == 2 || result.drumHits[1].pad == 3, "Quiet crisp hit should classify as Hi-Hat")
        XCTAssertEqual(result.drumHits[2].pad, 0)
    }

    func testGaplessExactDurationRenderHasNoTrailingDeadAir() throws {
        try XCTSkipUnless(DrumKit.isAvailable, "macOS gs_instruments.dls not available on this host")
        let dir = try makeTempDir()
        let drumURL = dir.appendingPathComponent("loop-drums.wav")
        let melodyURL = dir.appendingPathComponent("loop-melody.wav")

        let hits = [DrumHit(time: 0.0, pad: 0, velocity: 100), DrumHit(time: 0.5, pad: 1, velocity: 95)]
        try DrumKit.render(hits, to: drumURL, kit: 0, exactDuration: 2.0)
        let drumFile = try AVAudioFile(forReading: drumURL)
        let drumSec = Double(drumFile.length) / drumFile.processingFormat.sampleRate
        XCTAssertEqual(drumSec, 2.0, accuracy: 0.02, "Drum loop should end cleanly on exact bar boundary")

        let notes = [MelodyNote(id: 0, start: 0.0, duration: 0.5, midiNote: 60, velocity: 96)]
        try VoiceToStem.renderMelody(notes: notes, instrument: .grandPiano, to: melodyURL, exactDuration: 2.0)
        let melodyFile = try AVAudioFile(forReading: melodyURL)
        let melodySec = Double(melodyFile.length) / melodyFile.processingFormat.sampleRate
        XCTAssertEqual(melodySec, 2.0, accuracy: 0.02, "Melody loop should end cleanly on exact bar boundary")
    }

    func testGuitarTunerIdentifiesStandardStringsAndCents() {
        let standard: [(freq: Double, name: String, midi: Int)] = [
            (82.41, "E2", 40),
            (110.00, "A2", 45),
            (146.83, "D3", 50),
            (196.00, "G3", 55),
            (246.94, "B3", 59),
            (329.63, "E4", 64),
        ]
        for s in standard {
            let reading = TunerReading.from(frequency: s.freq)
            XCTAssertNotNil(reading)
            XCTAssertEqual(reading?.noteName, s.name)
            XCTAssertEqual(reading?.midiNote, s.midi)
            XCTAssertTrue(reading?.inTune == true)
        }
        // Slightly flat A2 (~108.5 Hz -> around -24 cents)
        let flatA = TunerReading.from(frequency: 108.5)
        XCTAssertEqual(flatA?.noteName, "A2")
        XCTAssertTrue((flatA?.cents ?? 0) < -10)
        XCTAssertFalse(flatA?.inTune ?? true)
    }

    func testTeleprompterSmoothLineProgressAndTimingNudge() {
        let prompter = Teleprompter(beatsPerLine: 4)
        prompter.setText("[Verse 1]\nLine one\nLine two")
        prompter.applyTimings([2.0, 6.0])

        prompter.follow(position: 3.85) // 3.85 + 0.15 lead = 4.0 -> halfway between 2.0 and 6.0
        XCTAssertEqual(prompter.currentLine, 0)
        XCTAssertEqual(prompter.lineProgress, 0.5, accuracy: 0.05)

        prompter.nudgeTimings(by: -0.5)
        XCTAssertEqual(prompter.timings, [1.5, 5.5])

        let firstRange = prompter.timeRange(ofLine: 0, totalDuration: 20.0)
        XCTAssertEqual(firstRange?.start ?? -1, 1.5, accuracy: 0.01)
        XCTAssertEqual(firstRange?.end ?? -1, 5.5, accuracy: 0.01)

        let lastRange = prompter.timeRange(ofLine: 1, totalDuration: 7.0)
        XCTAssertEqual(lastRange?.start ?? -1, 5.5, accuracy: 0.01)
        XCTAssertEqual(lastRange?.end ?? -1, 7.0, accuracy: 0.01)
    }

    func testPiezoGuitarTransducerPitchAt48kHzDetectsLowE2AndA2() {
        let rate = 48_000.0
        for (freq, expectedName) in [(82.41, "E2"), (110.0, "A2"), (146.83, "D3")] {
            // Simulate a quiet (0.03) bright acoustic piezo pickup with strong 2nd & 3rd harmonics
            var samples = [Float](repeating: 0, count: 4096)
            for i in 0..<samples.count {
                let t = Double(i) / rate
                let wave = 0.018 * sin(2 * .pi * freq * t)
                    + 0.022 * sin(2 * .pi * freq * 2.0 * t)
                    + 0.015 * sin(2 * .pi * freq * 3.0 * t)
                samples[i] = Float(wave)
            }
            let detected = VoiceToStem.detectTunerPitch(samples: samples, sampleRate: rate)
            XCTAssertNotNil(detected, "Should detect \(expectedName) on piezo pickup at 48 kHz")
            let reading = detected.flatMap { TunerReading.from(frequency: $0) }
            XCTAssertEqual(reading?.noteName, expectedName)
        }
    }

    func testDrumKitRecommendedForVibeAndCustomPadFilenameMatching() {
        let rnb = VibeBlueprint(title: "Midnight", bpm: 92, key: MusicalKey(), groove: "Warm neo-soul 808 groove", chords: [], sections: [], musicPrompt: "r&b chill")
        XCTAssertEqual(DrumKit.recommendedKit(for: rnb).program, 25)

        let rock = VibeBlueprint(title: "Highway", bpm: 132, key: MusicalKey(), groove: "Driving rock anthem", chords: [], sections: [], musicPrompt: "hard rock guitars")
        XCTAssertEqual(DrumKit.recommendedKit(for: rock).program, 16)

        let acoustic = VibeBlueprint(title: "Porch", bpm: 72, key: MusicalKey(), groove: "Soft acoustic ballad", chords: [], sections: [], musicPrompt: "intimate folk")
        XCTAssertEqual(DrumKit.recommendedKit(for: acoustic).program, 40)

        XCTAssertEqual(DrumKit.matchPad(forFileName: "Punchy_Kick_01"), 0)
        XCTAssertEqual(DrumKit.matchPad(forFileName: "Acoustic_Snare"), 1)
        XCTAssertEqual(DrumKit.matchPad(forFileName: "Closed_HH"), 2)
        XCTAssertEqual(DrumKit.matchPad(forFileName: "Open_Hat_Bright"), 3)
        XCTAssertEqual(DrumKit.matchPad(forFileName: "Hand_Clap"), 8)
        XCTAssertEqual(DrumKit.matchPad(forFileName: "Deep_808_Sub"), 15)
    }
}
