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
