import CoreAudio
import Foundation

public struct AudioDevice: Identifiable, Equatable {
    public let id: AudioDeviceID
    public let name: String
    public let inputChannels: Int
    public let outputChannels: Int
}

/// A thin wrapper over the CoreAudio hardware list.
public enum AudioDevices {
    public static func all() -> [AudioDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.map { id in
            AudioDevice(
                id: id,
                name: name(of: id),
                inputChannels: channels(of: id, scope: kAudioObjectPropertyScopeInput),
                outputChannels: channels(of: id, scope: kAudioObjectPropertyScopeOutput)
            )
        }
    }

    /// The device to use: the one the user picked if it is present, otherwise the first whose
    /// name matches the mixer, otherwise nil (meaning "leave the system default alone").
    public static func resolve(chosen: String, mixerMatches: [String], input: Bool, in devices: [AudioDevice]) -> AudioDevice? {
        let usable = devices.filter { input ? $0.inputChannels > 0 : $0.outputChannels > 0 }
        if !chosen.isEmpty, let match = usable.first(where: { $0.name == chosen }) { return match }
        return usable.first { device in
            mixerMatches.contains { !$0.isEmpty && device.name.lowercased().contains($0.lowercased()) }
        }
    }

    /// Calls `handler` on the main thread whenever a device is plugged in or removed.
    public static func observeChanges(_ handler: @escaping () -> Void) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { _, _ in
            handler()
        }
    }

    /// The system's current default device.
    public static func defaultID(input: Bool) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    /// The delay the device itself reports between its converters and the clock times the system
    /// hands out, in seconds. Used to line a recording up with what was playing.
    public static func latency(of id: AudioDeviceID, input: Bool) -> Double {
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        func number(_ selector: AudioObjectPropertySelector, on object: AudioObjectID, scope: AudioObjectPropertyScope) -> UInt32 {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        var frames = number(kAudioDevicePropertyLatency, on: id, scope: scope) + number(kAudioDevicePropertySafetyOffset, on: id, scope: scope)
        var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        if AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size >= UInt32(MemoryLayout<AudioStreamID>.size) {
            var list = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
            if AudioObjectGetPropertyData(id, &streams, 0, nil, &size, &list) == noErr, let first = list.first {
                frames += number(kAudioStreamPropertyLatency, on: first, scope: kAudioObjectPropertyScopeGlobal)
            }
        }
        var rateAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var rate: Float64 = 0
        var rateSize = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(id, &rateAddress, 0, nil, &rateSize, &rate) == noErr, rate > 0 else { return 0 }
        return min(Double(frames) / rate, 0.5)
    }

    private static func name(of id: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let name = value?.takeRetainedValue() else {
            return "Unknown device"
        }
        return name as String
    }

    private static func channels(of id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: 0
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var total = 0
        for buffer in list { total += Int(buffer.mNumberChannels) }
        return total
    }
}
