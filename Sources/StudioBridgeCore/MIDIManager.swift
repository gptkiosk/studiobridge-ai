import Combine
import CoreMIDI
import Foundation

/// One line in the on-screen MIDI monitor.
public struct MIDIMonitorEvent: Identifiable, Equatable {
    public let id: Int
    public let role: DeviceRole
    public let text: String
}

/// Owns the CoreMIDI client: finds the piano and the pad controller, follows USB hot-plugging,
/// and republishes their messages on two virtual ports that Ableton Live can see.
///
/// The legacy `MIDIPacketList` API is used on purpose: it behaves the same on macOS 11 through
/// current releases. The newer protocol-based calls only produce deprecation warnings here.
public final class MIDIManager: ObservableObject {
    @Published public private(set) var pianoName: String?
    @Published public private(set) var padsName: String?
    @Published public private(set) var events: [MIDIMonitorEvent] = []
    /// Set when CoreMIDI could not be started; shown in the console.
    @Published public private(set) var startupError: String?

    public let config: AppConfig

    /// Called on the main thread for every decoded message from the hardware.
    public var onMessage: ((DeviceRole, MIDIMessage) -> Void)?

    /// Called on the CoreMIDI thread, so it must be quick and thread-safe. It turns what a device
    /// sent into what Live should receive on that device's virtual port. Set it before `start()`.
    /// Without it, messages pass through untouched.
    public var route: ((DeviceRole, [MIDIMessage]) -> [MIDIMessage])?

    /// Called on the main thread when a device that was connected has gone away.
    public var onDisconnect: ((DeviceRole) -> Void)?

    private var client = MIDIClientRef()
    private var pianoInput = MIDIPortRef()
    private var padsInput = MIDIPortRef()
    private var output = MIDIPortRef()
    private var keysSource = MIDIEndpointRef()
    private var controlSource = MIDIEndpointRef()

    // Main thread only.
    private var connected: [MIDIEndpointRef: DeviceRole] = [:]
    private var pianoDestination = MIDIEndpointRef()
    private var padsDestination = MIDIEndpointRef()
    private var nextEventID = 0
    private static let monitorLimit = 60

    public init(config: AppConfig = .default) {
        self.config = config
    }

    // MARK: Lifecycle

    /// Creates the client, ports and virtual endpoints, then connects whatever is plugged in.
    /// Call once, on the main thread.
    public func start() {
        var status = MIDIClientCreateWithBlock("StudioBridge AI" as CFString, &client) { [weak self] notification in
            guard notification.pointee.messageID == .msgSetupChanged else { return }
            DispatchQueue.main.async { self?.rescan() }
        }
        guard status == noErr else {
            startupError = "CoreMIDI could not start (error \(status))."
            return
        }

        status = MIDIInputPortCreateWithBlock(client, "StudioBridge Piano In" as CFString, &pianoInput) { [weak self] list, _ in
            self?.receive(list, from: .piano)
        }
        if status == noErr {
            status = MIDIInputPortCreateWithBlock(client, "StudioBridge Pads In" as CFString, &padsInput) { [weak self] list, _ in
                self?.receive(list, from: .pads)
            }
        }
        if status == noErr { status = MIDIOutputPortCreate(client, "StudioBridge Out" as CFString, &output) }
        if status == noErr { status = makeVirtualSource(named: config.keysPortName, into: &keysSource) }
        if status == noErr { status = makeVirtualSource(named: config.controlPortName, into: &controlSource) }
        guard status == noErr else {
            startupError = "CoreMIDI ports could not be created (error \(status))."
            return
        }
        rescan()
    }

    public func stop() {
        allNotesOff(on: keysSource)
        allNotesOff(on: controlSource)
        if client != 0 { MIDIClientDispose(client) }
        client = 0
    }

    /// A virtual source with a stable unique ID, so Live keeps its Track/Remote settings for the
    /// port between launches instead of treating it as a new device every time.
    private func makeVirtualSource(named name: String, into endpoint: inout MIDIEndpointRef) -> OSStatus {
        let status = MIDISourceCreate(client, name as CFString, &endpoint)
        guard status == noErr else { return status }
        let key = "midi.uniqueID." + name
        let saved = UserDefaults.standard.integer(forKey: key)
        if saved != 0, MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, Int32(truncatingIfNeeded: saved)) == noErr {
            return noErr
        }
        var assigned: Int32 = 0
        if MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &assigned) == noErr {
            UserDefaults.standard.set(Int(assigned), forKey: key)
        }
        return noErr
    }

    // MARK: Device discovery (main thread)

    private func rescan() {
        var present: [MIDIEndpointRef: DeviceRole] = [:]
        var names: [DeviceRole: String] = [:]

        for index in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(index)
            guard source != 0, source != keysSource, source != controlSource else { continue }
            let name = MIDIManager.displayName(of: source)
            guard let role = config.role(forPortNamed: name) else { continue }
            present[source] = role
            if names[role] == nil { names[role] = name }
            if connected[source] == nil {
                MIDIPortConnectSource(role == .piano ? pianoInput : padsInput, source, nil)
            }
        }

        // A device that vanished mid-note would leave notes hanging in Live: silence its port.
        let lostRoles = Set(connected.filter { present[$0.key] == nil }.map { $0.value })
        for role in lostRoles where names[role] == nil {
            allNotesOff(on: role == .piano ? keysSource : controlSource)
            onDisconnect?(role)
        }
        connected = present

        pianoDestination = 0
        padsDestination = 0
        for index in 0..<MIDIGetNumberOfDestinations() {
            let destination = MIDIGetDestination(index)
            guard destination != 0 else { continue }
            let role = config.role(forPortNamed: MIDIManager.displayName(of: destination))
            if role == .piano && pianoDestination == 0 { pianoDestination = destination }
            if role == .pads && padsDestination == 0 { padsDestination = destination }
        }

        if pianoName != names[.piano] { pianoName = names[.piano] }
        if padsName != names[.pads] { padsName = names[.pads] }
    }

    private static func displayName(of object: MIDIObjectRef) -> String {
        var value: Unmanaged<CFString>?
        if MIDIObjectGetStringProperty(object, kMIDIPropertyDisplayName, &value) == noErr, let name = value?.takeRetainedValue() {
            return name as String
        }
        return ""
    }

    // MARK: Input (CoreMIDI thread)

    private func receive(_ list: UnsafePointer<MIDIPacketList>, from role: DeviceRole) {
        let source = role == .piano ? keysSource : controlSource
        var messages: [MIDIMessage] = []
        for bytes in MIDIManager.packets(in: list) {
            messages.append(contentsOf: MIDIParser.parse(bytes))
        }

        if let route = route {
            let outgoing = route(role, messages)
            if !outgoing.isEmpty { publish(outgoing.flatMap { $0.bytes }, on: source) }
        } else {
            MIDIReceived(source, list)
        }

        guard !messages.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            for message in messages {
                self.record(message, from: role)
                self.onMessage?(role, message)
            }
        }
    }

    private func record(_ message: MIDIMessage, from role: DeviceRole) {
        // Pad aftertouch arrives many times a second and would push everything else off the list.
        switch message {
        case .polyPressure, .channelPressure: return
        default: break
        }
        nextEventID += 1
        events.append(MIDIMonitorEvent(id: nextEventID, role: role, text: message.summary))
        if events.count > MIDIManager.monitorLimit {
            events.removeFirst(events.count - MIDIManager.monitorLimit)
        }
    }

    /// Copies each packet's bytes out of a packet list. `MIDIPacket` is a packed, variable-length
    /// C struct, so fields are read by offset instead of through `pointee`.
    static func packets(in list: UnsafePointer<MIDIPacketList>) -> [[UInt8]] {
        let packetOffset = MemoryLayout<MIDIPacketList>.offset(of: \MIDIPacketList.packet) ?? 4
        let lengthOffset = MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.length) ?? 8
        let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \MIDIPacket.data) ?? 10

        var count: UInt32 = 0
        memcpy(&count, UnsafeRawPointer(list), MemoryLayout<UInt32>.size)
        var packet = UnsafeRawPointer(list).advanced(by: packetOffset).assumingMemoryBound(to: MIDIPacket.self)
        var result: [[UInt8]] = []
        for _ in 0..<count {
            let raw = UnsafeRawPointer(packet)
            var length: UInt16 = 0
            memcpy(&length, raw.advanced(by: lengthOffset), MemoryLayout<UInt16>.size)
            if length > 0 {
                result.append(Array(UnsafeRawBufferPointer(start: raw.advanced(by: dataOffset), count: Int(length))))
            }
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
        return result
    }

    // MARK: Output

    /// Sends messages to Ableton Live on the "StudioBridge Keys" port.
    public func sendToKeysPort(_ messages: [MIDIMessage]) {
        if !messages.isEmpty { publish(messages.flatMap { $0.bytes }, on: keysSource) }
    }

    /// Sends a message to Ableton Live on the "StudioBridge Control" port.
    public func sendToControlPort(_ message: MIDIMessage) { publish(message.bytes, on: controlSource) }

    /// Plays a message on the piano's own speakers. Returns false if the piano is not connected.
    @discardableResult
    public func sendToPiano(_ message: MIDIMessage) -> Bool {
        guard pianoDestination != 0 else { return false }
        MIDIManager.withPacketList(message.bytes) { MIDISend(output, pianoDestination, $0) }
        return true
    }

    /// Sends a message to the pad controller itself, which is how its pad lights are asked to
    /// change. Returns false if it is not connected.
    @discardableResult
    public func sendToPads(_ message: MIDIMessage) -> Bool {
        guard padsDestination != 0 else { return false }
        MIDIManager.withPacketList(message.bytes) { MIDISend(output, padsDestination, $0) }
        return true
    }

    private func publish(_ bytes: [UInt8], on source: MIDIEndpointRef) {
        guard source != 0 else { return }
        MIDIManager.withPacketList(bytes) { MIDIReceived(source, $0) }
    }

    /// Releases the sustain pedal and every note on all 16 channels of a virtual port.
    private func allNotesOff(on source: MIDIEndpointRef) {
        guard source != 0 else { return }
        var bytes: [UInt8] = []
        for channel in UInt8(0)..<16 {
            bytes += [0xB0 | channel, 64, 0, 0xB0 | channel, 123, 0]
        }
        MIDIManager.withPacketList(bytes) { MIDIReceived(source, $0) }
    }

    static func withPacketList(_ bytes: [UInt8], _ body: (UnsafePointer<MIDIPacketList>) -> Void) {
        let size = MemoryLayout<MIDIPacketList>.size + bytes.count + 64
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<MIDIPacketList>.alignment)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        let packet = MIDIPacketListInit(list)
        _ = MIDIPacketListAdd(list, size, packet, 0, bytes.count, bytes)
        body(UnsafePointer(list))
    }
}
