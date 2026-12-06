import AVFoundation
import Foundation

/// Preserves original mastering quality when a song is split into stems.
///
/// Neural stem splitters (like Demucs) drop subtle high-frequency air, stereo shimmer, and
/// reverb tails in the residual `R = Original - Sum(Stems)`. Folding that exact 32-bit float
/// residual into the backing/`other` stem guarantees:
/// 1. With all parts enabled, `Sum(Stems) == Original` (zero quality loss).
/// 2. Toggling any part on or off removes/restores only that part while every remaining part
///    keeps the full crispness, punch, and stereo image of the original master.
public enum StemQuality {
    /// Restores full master quality on a set of split stems by folding the float32 residual
    /// `Original - Sum(stems)` into `targetIndex` (typically `backing.wav` or `other.wav`).
    ///
    /// Returns `true` if residual restoration was applied, or `false` if skipped (e.g. if the
    /// files could not be read or were not sample-aligned with the original).
    @discardableResult
    public static func restoreMasterQuality(original: URL, stems: [URL], targetIndex: Int) -> Bool {
        guard stems.indices.contains(targetIndex) else { return false }

        // Read all stems in float32 stereo at the target stem's native sample rate.
        guard let targetFile = try? AVAudioFile(forReading: stems[targetIndex]) else { return false }
        let sampleRate = targetFile.processingFormat.sampleRate
        guard sampleRate > 8000 else { return false }

        var stemBuffers: [(left: [Float], right: [Float])] = []
        var commonFrames = Int.max
        for url in stems {
            guard let stereo = readStereoFloat(url: url, targetSampleRate: sampleRate) else { return false }
            commonFrames = min(commonFrames, stereo.left.count)
            stemBuffers.append(stereo)
        }
        guard commonFrames > 1024 else { return false }

        guard let orig = readStereoFloat(url: original, targetSampleRate: sampleRate) else { return false }
        let n = min(commonFrames, orig.left.count)
        guard n > 1024 else { return false }

        // Compute residual = original - sum(stems) and verify alignment via energy check.
        var resL = [Float](repeating: 0, count: n)
        var resR = [Float](repeating: 0, count: n)
        var origEnergy: Double = 0
        var resEnergy: Double = 0

        for i in 0..<n {
            var sumL: Float = 0
            var sumR: Float = 0
            for buf in stemBuffers {
                sumL += buf.left[i]
                sumR += buf.right[i]
            }
            let rL = orig.left[i] - sumL
            let rR = orig.right[i] - sumR
            resL[i] = rL
            resR[i] = rR
            origEnergy += Double(orig.left[i] * orig.left[i] + orig.right[i] * orig.right[i])
            resEnergy += Double(rL * rL + rR * rR)
        }

        // Safety guard: only fold if the stems are genuinely sample-aligned with the original
        // (residual RMS < 65% of original RMS).
        guard origEnergy > 1e-8, sqrt(resEnergy / origEnergy) < 0.65 else { return false }

        var updatedL = stemBuffers[targetIndex].left
        var updatedR = stemBuffers[targetIndex].right
        for i in 0..<n {
            updatedL[i] += resL[i]
            updatedR[i] += resR[i]
        }

        return writeStereoFloat32WAV(left: updatedL, right: updatedR, sampleRate: sampleRate, to: stems[targetIndex])
    }

    // MARK: - Audio I/O Helpers

    private static func readStereoFloat(url: URL, targetSampleRate: Double) -> (left: [Float], right: [Float])? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let srcFormat = file.processingFormat
        let srcFrames = AVAudioFrameCount(file.length)
        guard srcFrames > 0,
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: srcFrames),
              (try? file.read(into: srcBuffer)) != nil else { return nil }

        guard let dstFormat = AVAudioFormat(standardFormatWithSampleRate: targetSampleRate, channels: 2) else { return nil }

        // Fast path when sample rate already matches
        if abs(srcFormat.sampleRate - targetSampleRate) < 1.0,
           let ch = srcBuffer.floatChannelData {
            let n = Int(srcBuffer.frameLength)
            let chCount = Int(srcFormat.channelCount)
            var left = [Float](repeating: 0, count: n)
            var right = [Float](repeating: 0, count: n)
            for i in 0..<n {
                left[i] = ch[0][i]
                right[i] = chCount > 1 ? ch[1][i] : ch[0][i]
            }
            return (left, right)
        }

        // Convert sample rate / channel layout cleanly with AVAudioConverter
        guard let converter = AVAudioConverter(from: srcFormat, to: dstFormat) else { return nil }
        let ratio = targetSampleRate / max(1.0, srcFormat.sampleRate)
        let dstCapacity = AVAudioFrameCount(ceil(Double(srcBuffer.frameLength) * ratio)) + 1024
        guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: dstCapacity) else { return nil }

        var fed = false
        var convError: NSError?
        converter.convert(to: dstBuffer, error: &convError) { _, outStatus in
            if fed {
                outStatus.pointee = .endOfStream
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        guard convError == nil, dstBuffer.frameLength > 0, let ch = dstBuffer.floatChannelData else { return nil }
        let n = Int(dstBuffer.frameLength)
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        for i in 0..<n {
            left[i] = ch[0][i]
            right[i] = ch[1][i]
        }
        return (left, right)
    }

    private static func writeStereoFloat32WAV(left: [Float], right: [Float], sampleRate: Double, to url: URL) -> Bool {
        guard left.count == right.count, !left.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)),
              let ch = buffer.floatChannelData else { return false }
        buffer.frameLength = AVAudioFrameCount(left.count)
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
        do {
            let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp.wav")
            if FileManager.default.fileExists(atPath: tmp.path) {
                try? FileManager.default.removeItem(at: tmp)
            }
            let outFile = try AVAudioFile(forWriting: tmp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try outFile.write(from: buffer)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
            return true
        } catch {
            return false
        }
    }
}
