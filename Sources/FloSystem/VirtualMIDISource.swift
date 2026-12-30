import CoreMIDI
import Foundation

/// A MIDI 1.0 channel-voice message, packed as a Universal MIDI Packet in group zero.
public struct MIDIControllerMessage: Equatable, Sendable {
    public let word: UInt32

    public static func pitchBend(_ value: Int) -> MIDIControllerMessage {
        let clamped = UInt32(min(16_383, max(0, value)))
        return MIDIControllerMessage(word: 0x20E0_0000 | ((clamped & 127) << 8) | (clamped >> 7))
    }

    public static func modulation(_ value: Int) -> MIDIControllerMessage {
        MIDIControllerMessage(word: 0x20B0_0100 | UInt32(min(127, max(0, value))))
    }
}

/// Publishes only messages sent by Flo Tools to a local virtual MIDI source.
/// CoreMIDI delivers them to clients that subscribe to the source; no physical MIDI device is required.
public actor VirtualMIDISource {
    private let name: String
    private let persistentID: Int32
    private var client: MIDIClientRef = 0
    private var endpoint: MIDIEndpointRef = 0

    public init(name: String, persistentID: Int32) {
        self.name = name
        self.persistentID = persistentID
    }

    deinit {
        if endpoint != 0 { MIDIEndpointDispose(endpoint) }
        if client != 0 { MIDIClientDispose(client) }
    }

    public func start() throws {
        guard endpoint == 0 else { return }
        let status = MIDIClientCreateWithBlock(name as CFString, &client, nil)
        guard status == noErr else { throw FloError.couldNot("create the MIDI client (OSStatus \(status))") }
        let created = MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &endpoint)
        guard created == noErr else {
            MIDIClientDispose(client)
            client = 0
            throw FloError.couldNot("create the MIDI source (OSStatus \(created))")
        }
        // Keep the source recognizable in Pro Tools after restarting Flo Tools.
        let assigned = MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, persistentID)
        if assigned != noErr { Log.warning(.app, "could not assign the MIDI source ID (OSStatus \(assigned))") }
        Log.info(.app, "virtual MIDI source ready")
    }

    public func send(_ message: MIDIControllerMessage) throws {
        try start()
        var list = MIDIEventList()
        var word = message.word
        let capacity = MemoryLayout<MIDIEventList>.size
        let status = withUnsafeMutablePointer(to: &list) { pointer -> OSStatus in
            let packet = MIDIEventListInit(pointer, ._1_0)
            // A single 32-bit word fits in MIDIEventList's inline packet.
            _ = MIDIEventListAdd(pointer, capacity, packet, 0, 1, &word)
            return MIDIReceivedEventList(endpoint, pointer)
        }
        guard status == noErr else { throw FloError.couldNot("send a MIDI controller value (OSStatus \(status))") }
    }
}
