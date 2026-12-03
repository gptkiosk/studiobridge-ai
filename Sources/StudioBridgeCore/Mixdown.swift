import AVFoundation
import Foundation

/// The effects a recorded vocal passes through: tone, evenness, then room sound. The live deck
/// and the export both build one of these, so the export sounds like what was heard.
final class VocalChain {
    let equaliser = AVAudioUnitEQ(numberOfBands: 3)
    let dynamics = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_DynamicsProcessor,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    let reverb = AVAudioUnitReverb()

    /// Takes whatever the file is (one channel or two) and hands the effects two channels,
    /// which is the only layout all three of them accept.
    private let input = AVAudioMixerNode()

    var nodes: [AVAudioNode] { return [input, equaliser, dynamics, reverb] }

    init() {
        reverb.loadFactoryPreset(.plate)
    }

    func attach(to engine: AVAudioEngine) {
        nodes.forEach { engine.attach($0) }
    }

    func detach(from engine: AVAudioEngine) {
        nodes.forEach { engine.detach($0) }
    }

    func connect(_ source: AVAudioNode, to destination: AVAudioNode, format: AVAudioFormat, in engine: AVAudioEngine) {
        let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2) ?? format
        engine.connect(source, to: input, format: format)
        engine.connect(input, to: equaliser, format: stereo)
        engine.connect(equaliser, to: dynamics, format: stereo)
        engine.connect(dynamics, to: reverb, format: stereo)
        engine.connect(reverb, to: destination, format: stereo)
    }

    func apply(_ polish: VocalPolish) {
        let shaped = polish.preset != .off
        equaliser.bypass = !shaped
        dynamics.bypass = !shaped
        if shaped {
            let tone = VocalChain.tone(for: polish.preset)
            // Rumble out, a little less boxiness, air on top.
            set(equaliser.bands[0], .highPass, frequency: 90, gain: 0)
            set(equaliser.bands[1], .parametric, frequency: 280, gain: tone.body)
            set(equaliser.bands[2], .highShelf, frequency: 6_500, gain: tone.air)
            let unit = dynamics.audioUnit
            AudioUnitSetParameter(unit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -22, 0)
            AudioUnitSetParameter(unit, kDynamicsProcessorParam_HeadRoom, kAudioUnitScope_Global, 0, 6, 0)
            AudioUnitSetParameter(unit, kDynamicsProcessorParam_AttackTime, kAudioUnitScope_Global, 0, 0.008, 0)
            AudioUnitSetParameter(unit, kDynamicsProcessorParam_ReleaseTime, kAudioUnitScope_Global, 0, 0.12, 0)
        }
        reverb.bypass = polish.reverb <= 0.01
        reverb.wetDryMix = min(max(polish.reverb, 0), 1) * 40
    }

    static func tone(for preset: PolishPreset) -> (body: Float, air: Float) {
        switch preset {
        case .off: return (0, 0)
        case .natural: return (-2, 2.5)
        case .warm: return (1.5, 1)
        case .bright: return (-3, 5)
        }
    }

    private func set(_ band: AVAudioUnitEQFilterParameters, _ type: AVAudioUnitEQFilterType, frequency: Float, gain: Float) {
        band.filterType = type
        band.frequency = frequency
        band.gain = gain
        band.bandwidth = 1
        band.bypass = false
    }
}

/// What goes into a finished song file.
public struct MixPlan: Equatable {
    public struct Source: Equatable {
        public var url: URL
        public var gain: Float
        public var polished: Bool

        public init(url: URL, gain: Float, polished: Bool = false) {
            self.url = url
            self.gain = gain
            self.polished = polished
        }
    }

    /// The song's own tracks, which follow the key shift.
    public var stems: [Source] = []
    /// What the user recorded or brought in, played as it is.
    public var parts: [Source] = []
    /// Key shift in semitones.
    public var pitch = 0
    public var polish = VocalPolish()

    public init() {}

    public var isEmpty: Bool {
        return (stems + parts).allSatisfy { $0.gain <= 0 }
    }
}

/// Renders a mix to a file faster than real time, with no audio device involved.
public enum Mixdown {
    public static let sampleRate = 44_100.0

    /// - Parameter progress: called now and then with 0...1, on the calling thread.
    public static func render(_ plan: MixPlan, to url: URL, format: ExportFormat, progress: ((Double) -> Void)? = nil) throws {
        let engine = AVAudioEngine()
        let output = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let stemMix = AVAudioMixerNode()
        let timePitch = AVAudioUnitTimePitch()
        let master = AVAudioMixerNode()
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        ))
        [stemMix, timePitch, master, limiter].forEach { engine.attach($0) }
        try engine.enableManualRenderingMode(.offline, format: output, maximumFrameCount: 4096)
        engine.connect(stemMix, to: timePitch, format: output)
        engine.connect(timePitch, to: master, format: output)
        engine.connect(master, to: limiter, format: output)
        engine.connect(limiter, to: engine.mainMixerNode, format: output)
        timePitch.pitch = Float(plan.pitch * 100)
        timePitch.bypass = plan.pitch == 0
        // The key shifter delays what passes through it; the parts that go round it wait as long.
        let shifterDelay = plan.pitch == 0 ? 0 : timePitch.auAudioUnit.latency

        var players: [AVAudioPlayerNode] = []
        var chains: [VocalChain] = []
        var seconds = 0.0
        var tail = 0.0

        func add(_ source: MixPlan.Source, isPart: Bool) throws {
            guard source.gain > 0 else { return }
            let file = try AVAudioFile(forReading: source.url)
            guard file.length > 0 else { return }
            let format = file.processingFormat
            let player = AVAudioPlayerNode()
            engine.attach(player)
            if !isPart {
                engine.connect(player, to: stemMix, format: format)
            } else if source.polished {
                let chain = VocalChain()
                chain.attach(to: engine)
                chain.connect(player, to: master, format: format, in: engine)
                chain.apply(plan.polish)
                chains.append(chain)
                if plan.polish.reverb > 0.01 { tail = 2.5 }
            } else {
                engine.connect(player, to: master, format: format)
            }
            player.volume = source.gain
            if isPart, shifterDelay > 0,
               let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(shifterDelay * format.sampleRate) + 1) {
                silence.frameLength = AVAudioFrameCount(shifterDelay * format.sampleRate)
                if silence.frameLength > 0 { player.scheduleBuffer(silence, at: nil, options: [], completionHandler: nil) }
            }
            player.scheduleFile(file, at: nil, completionHandler: nil)
            players.append(player)
            seconds = max(seconds, Double(file.length) / format.sampleRate)
        }

        for stem in plan.stems { try add(stem, isPart: false) }
        for part in plan.parts { try add(part, isPart: true) }
        guard !players.isEmpty, seconds > 0 else {
            throw ServiceError("There is nothing to export yet: every track is empty or switched off.")
        }

        let settings: [String: Any]
        switch format {
        case .wav:
            settings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                        AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        case .m4a:
            settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                        AVEncoderBitRateKey: 256_000]
        }
        let file = try AVAudioFile(forWriting: url, settings: settings)

        try engine.start()
        players.forEach { $0.play() }
        defer {
            players.forEach { $0.stop() }
            engine.stop()
        }

        let total = AVAudioFramePosition((seconds + tail + shifterDelay) * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else {
            throw ServiceError("The export could not get memory to work in.")
        }
        var lastReport = 0.0
        while engine.manualRenderingSampleTime < total {
            let wanted = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), total - engine.manualRenderingSampleTime))
            let status = try engine.renderOffline(wanted, to: buffer)
            switch status {
            case .success:
                try file.write(from: buffer)
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext:
                continue
            case .error:
                throw ServiceError("The export stopped part-way through.")
            @unknown default:
                throw ServiceError("The export stopped part-way through.")
            }
            let done = Double(engine.manualRenderingSampleTime) / Double(max(total, 1))
            if done - lastReport >= 0.02 {
                lastReport = done
                progress?(done)
            }
        }
        _ = chains
        progress?(1)
    }
}
