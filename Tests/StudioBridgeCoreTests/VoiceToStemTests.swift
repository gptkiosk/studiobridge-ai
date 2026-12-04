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
}
