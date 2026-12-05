import Accelerate
import AVFoundation
import Foundation

/// Key-matched vocal pitch correction (Auto-Tune style) using YIN pitch tracking and Apple's
/// `AVAudioUnitTimePitch` rendered offline. Leaves unvoiced consonants and breaths untouched so
/// diction stays natural, while pulling voiced notes toward the song's `MusicalKey`.
public enum VocalAutoTuner {
    /// Computes the per-frame pitch correction curve (in cents) for a mono vocal signal.
    public static func correctionCurveCents(
        samples: [Float],
        sampleRate: Double,
        key: MusicalKey,
        style: VocalTuneStyle,
        hopSeconds: Double = 0.020
    ) -> [Float] {
        guard style != .off, !samples.isEmpty, sampleRate > 0 else { return [] }
        let win = max(1024, Int(sampleRate * 0.042))
        let hop = max(128, Int(sampleRate * hopSeconds))
        guard samples.count >= win else { return [] }

        let frameCount = (samples.count - win) / hop + 1
        var curve = [Float](repeating: 0, count: frameCount)
        var smoothed: Double = 0
        let alpha = 1.0 - style.smoothing

        for i in 0..<frameCount {
            let start = i * hop
            var rms: Float = 0
            samples.withUnsafeBufferPointer { ptr in
                vDSP_rmsqv(ptr.baseAddress! + start, 1, &rms, vDSP_Length(win))
            }
            var targetCents: Double = 0
            if rms > 0.008,
               let freq = VoiceToStem.detectPitchYIN(samples: samples, start: start, length: win, sampleRate: sampleRate) {
                let exactMidi = 69.0 + 12.0 * log2(freq / 440.0)
                if exactMidi >= 36 && exactMidi <= 88 {
                    let snapped = Double(VoiceToStem.snapNoteToKey(Int(exactMidi.rounded()), key: key))
                    let rawCents = (snapped - exactMidi) * 100.0
                    // Clamp extreme jumps (> 180 cents) so accidental octave glitches don't jerk the vocal
                    if abs(rawCents) <= 180.0 {
                        targetCents = rawCents * style.strength
                    }
                }
            }
            smoothed = smoothed + alpha * (targetCents - smoothed)
            curve[i] = Float(min(max(smoothed, -200.0), 200.0))
        }
        return curve
    }

    /// Processes a vocal WAV file in place (via atomic temp swap) with key-matched pitch correction.
    public static func processFile(
        at url: URL,
        key: MusicalKey,
        style: VocalTuneStyle
    ) throws {
        guard style != .off else { return }
        let loaded = try VoiceToStem.loadMonoSamples(from: url)
        let hopSeconds = 0.020
        let curve = correctionCurveCents(samples: loaded.samples, sampleRate: loaded.sampleRate, key: key, style: style, hopSeconds: hopSeconds)
        guard !curve.isEmpty else { return }

        let sourceFile = try AVAudioFile(forReading: url)
        let format = sourceFile.processingFormat
        let rate = format.sampleRate
        let totalFrames = sourceFile.length
        guard totalFrames > 0 else { return }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let timePitch = AVAudioUnitTimePitch()
        timePitch.rate = 1.0
        timePitch.pitch = 0

        engine.attach(player)
        engine.attach(timePitch)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 256)
        engine.connect(player, to: timePitch, format: format)
        engine.connect(timePitch, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { engine.stop() }

        player.scheduleFile(sourceFile, at: nil, completionHandler: nil)
        player.play()

        let temporary = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".wav")
        do {
            let outFile = try AVAudioFile(forWriting: temporary, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: Int(format.channelCount),
                AVLinearPCMBitDepthKey: 24,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ])
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 256) else {
                throw ServiceError("Could not allocate buffer for vocal tuning.")
            }

            while engine.manualRenderingSampleTime < totalFrames {
                let sec = Double(engine.manualRenderingSampleTime) / rate
                let frameIdx = min(curve.count - 1, max(0, Int(sec / hopSeconds)))
                timePitch.pitch = curve[frameIdx]

                let wanted = AVAudioFrameCount(min(256, totalFrames - engine.manualRenderingSampleTime))
                let status = try engine.renderOffline(wanted, to: buffer)
                if status == .success {
                    try outFile.write(from: buffer)
                } else {
                    break
                }
            }
        }

        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }
}
