import AVFoundation
import Foundation
import StudioBridgeCore
import XCTest

final class StemQualityTests: XCTestCase {
    private func writeStereoWAV(_ left: [Float], _ right: [Float], sampleRate: Double = 44100, to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count))!
        buf.frameLength = AVAudioFrameCount(left.count)
        let ch = buf.floatChannelData!
        for i in 0..<left.count {
            ch[0][i] = left[i]
            ch[1][i] = right[i]
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buf)
    }

    private func readStereoWAV(from url: URL) throws -> ([Float], [Float]) {
        let file = try AVAudioFile(forReading: url)
        let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buf)
        let n = Int(buf.frameLength)
        let ch = buf.floatChannelData!
        return (Array(UnsafeBufferPointer(start: ch[0], count: n)),
                Array(UnsafeBufferPointer(start: ch[1], count: n)))
    }

    func testResidualRestorationReconstructsOriginalMasterLosslessly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stem-qual-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sr = 44100.0
        let n = 8192
        var backingL = [Float](repeating: 0, count: n)
        var backingR = [Float](repeating: 0, count: n)
        var rhythmL = [Float](repeating: 0, count: n)
        var rhythmR = [Float](repeating: 0, count: n)
        var vocalsL = [Float](repeating: 0, count: n)
        var vocalsR = [Float](repeating: 0, count: n)
        var origL = [Float](repeating: 0, count: n)
        var origR = [Float](repeating: 0, count: n)

        for i in 0..<n {
            let t = Double(i) / sr
            let b = Float(0.30 * sin(2 * .pi * 220 * t))
            let r = Float(0.25 * sin(2 * .pi * 80 * t))
            let v = Float(0.25 * sin(2 * .pi * 440 * t))
            // High-frequency stereo air/shimmer that a neural splitter dropped
            let airL = Float(0.08 * sin(2 * .pi * 6200 * t))
            let airR = Float(0.08 * cos(2 * .pi * 6200 * t))
            backingL[i] = b
            backingR[i] = b
            rhythmL[i] = r
            rhythmR[i] = r
            vocalsL[i] = v
            vocalsR[i] = v
            origL[i] = b + r + v + airL
            origR[i] = b + r + v + airR
        }

        let origURL = dir.appendingPathComponent("Original.wav")
        let backingURL = dir.appendingPathComponent("Backing.wav")
        let rhythmURL = dir.appendingPathComponent("Rhythm.wav")
        let vocalsURL = dir.appendingPathComponent("Vocals.wav")

        try writeStereoWAV(origL, origR, to: origURL)
        try writeStereoWAV(backingL, backingR, to: backingURL)
        try writeStereoWAV(rhythmL, rhythmR, to: rhythmURL)
        try writeStereoWAV(vocalsL, vocalsR, to: vocalsURL)

        let applied = StemQuality.restoreMasterQuality(
            original: origURL,
            stems: [backingURL, rhythmURL, vocalsURL],
            targetIndex: 0
        )
        XCTAssertTrue(applied)

        // Verify Backing + Rhythm + Vocals reconstructs Original bit-accurately in float32!
        let (newBL, newBR) = try readStereoWAV(from: backingURL)
        var maxErr: Float = 0
        for i in 0..<n {
            let sumL = newBL[i] + rhythmL[i] + vocalsL[i]
            let sumR = newBR[i] + rhythmR[i] + vocalsR[i]
            maxErr = max(maxErr, abs(sumL - origL[i]), abs(sumR - origR[i]))
        }
        XCTAssertLessThan(maxErr, 1e-4, "Restored stems should sum back to the exact original master")
    }

    func testResidualRestorationSkipsMisalignedAudioSafely() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("stem-qual-bad-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sr = 44100.0
        let n = 4096
        let orig = (0..<n).map { Float(0.5 * sin(2 * .pi * 440 * Double($0) / sr)) }
        // Completely unrelated stem signal (inverted/different frequency) -> residual > 65% RMS
        let unrelated = (0..<n).map { Float(0.5 * sin(2 * .pi * 1000 * Double($0) / sr)) }

        let origURL = dir.appendingPathComponent("Original.wav")
        let stemURL = dir.appendingPathComponent("Backing.wav")
        try writeStereoWAV(orig, orig, to: origURL)
        try writeStereoWAV(unrelated, unrelated, to: stemURL)

        let applied = StemQuality.restoreMasterQuality(original: origURL, stems: [stemURL], targetIndex: 0)
        XCTAssertFalse(applied, "Misaligned stems must not be overwritten")
    }
}
