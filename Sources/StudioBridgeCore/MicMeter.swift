import Accelerate
import AVFoundation
import CoreAudio

/// Watches the level of an input device. It has its own engine so that it never touches the
/// playback graph, and it only keeps the loudest sample since it was last asked.
final class MicMeter {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var peakLeft: Float = 0
    private var peakRight: Float = 0
    private var recentMono: [Float] = []
    private var recentSampleRate: Double = 44_100
    private let windowCapacity = 4096
    private(set) var isRunning = false
    /// The format the input delivers while running.
    private(set) var format: AVAudioFormat?
    private var file: AVAudioFile?
    private var firstHostTime: UInt64?

    func start(deviceID: AudioDeviceID?) throws {
        stop()
        let input = engine.inputNode
        if let deviceID = deviceID {
            try input.auAudioUnit.setDeviceID(deviceID)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw NSError(domain: "StudioBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "The input device has no channels."])
        }
        // A small buffer is requested so the meter can refresh 25 times a second; the system may
        // hand over larger ones, in which case the meter simply updates less often.
        self.format = format
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, when in
            self?.measure(buffer)
            self?.write(buffer, at: when)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        format = nil
        lock.lock()
        file = nil
        peakLeft = 0
        peakRight = 0
        recentMono = []
        lock.unlock()
    }

    /// The loudest samples since the last call, as linear peaks (1.0 is full scale).
    func takePeaks() -> (left: Float, right: Float) {
        lock.lock(); defer { lock.unlock() }
        let result = (peakLeft, peakRight)
        peakLeft = 0
        peakRight = 0
        return result
    }

    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = vDSP_Length(buffer.frameLength)
        var left: Float = 0
        vDSP_maxmgv(channels[0], 1, &left, count)
        var right = left   // a one-channel device shows the same level on both meters
        if buffer.format.channelCount > 1 {
            vDSP_maxmgv(channels[1], 1, &right, count)
        }
        lock.lock()
        peakLeft = max(peakLeft, left)
        peakRight = max(peakRight, right)
        let n = Int(buffer.frameLength)
        let sampleRate = buffer.format.sampleRate
        if n > 0 {
            let take = min(n, windowCapacity)
            let startIdx = n - take
            var chunk = [Float](repeating: 0, count: take)
            if buffer.format.channelCount > 1 {
                let c0 = channels[0]
                let c1 = channels[1]
                // If a mono instrument (like Port 3 guitar) is stronger on one side, avoid losing 6 dB
                if left > right * 2.5 {
                    for i in 0..<take { chunk[i] = c0[startIdx + i] }
                } else if right > left * 2.5 {
                    for i in 0..<take { chunk[i] = c1[startIdx + i] }
                } else {
                    for i in 0..<take { chunk[i] = 0.5 * (c0[startIdx + i] + c1[startIdx + i]) }
                }
            } else {
                let c0 = channels[0]
                for i in 0..<take {
                    chunk[i] = c0[startIdx + i]
                }
            }
            recentMono.append(contentsOf: chunk)
            if recentMono.count > windowCapacity {
                recentMono.removeFirst(recentMono.count - windowCapacity)
            }
            recentSampleRate = sampleRate
        }
        lock.unlock()
    }

    /// Returns the most recent ~85 ms mono sample window for live guitar/vocal tuning.
    func latestWindow() -> (samples: [Float], sampleRate: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard recentMono.count >= 2048, recentSampleRate > 0 else { return nil }
        return (recentMono, recentSampleRate)
    }

    // MARK: Recording

    /// Starts copying everything the input delivers into `file`.
    func startWriting(to file: AVAudioFile) {
        lock.lock()
        self.file = file
        firstHostTime = nil
        lock.unlock()
    }

    /// Stops copying and returns the clock time of the first sample written, or nil if nothing
    /// arrived. Letting go of the file closes it.
    func stopWriting() -> UInt64? {
        lock.lock(); defer { lock.unlock() }
        file = nil
        return firstHostTime
    }

    private func write(_ buffer: AVAudioPCMBuffer, at when: AVAudioTime) {
        lock.lock(); defer { lock.unlock() }
        guard let file = file, buffer.frameLength > 0 else { return }
        if firstHostTime == nil {
            firstHostTime = when.isHostTimeValid ? when.hostTime : mach_absolute_time()
        }
        try? file.write(from: buffer)
    }
}
