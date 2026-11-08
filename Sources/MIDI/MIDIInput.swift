import CoreMIDI
import Foundation

/// One MIDI 1.0 channel message we act on (M4.3).
struct MIDIMessage: Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case cc, noteOn, noteOff }
    var kind: Kind
    var channel: UInt8   // 0…15
    var number: UInt8    // controller or note number
    var value: UInt8     // controller value or velocity, 0…127

    /// Parses a MIDI 1.0 channel-voice UMP word (message type 2). Note-on with velocity 0 is
    /// a note-off, as on most controllers.
    static func parse(ump word: UInt32) -> MIDIMessage? {
        guard word >> 28 == 0x2 else { return nil }
        let status = UInt8((word >> 16) & 0xFF)
        let data1 = UInt8((word >> 8) & 0x7F), data2 = UInt8(word & 0x7F)
        let channel = status & 0x0F
        switch status & 0xF0 {
        case 0xB0: return MIDIMessage(kind: .cc, channel: channel, number: data1, value: data2)
        case 0x90: return MIDIMessage(kind: data2 == 0 ? .noteOff : .noteOn, channel: channel, number: data1, value: data2)
        case 0x80: return MIDIMessage(kind: .noteOff, channel: channel, number: data1, value: data2)
        default: return nil
        }
    }
}

extension MIDIClock.Event {
    /// Parses a system real-time UMP word (message type 1): clock, Start, Continue, Stop.
    static func parse(ump word: UInt32) -> MIDIClock.Event? {
        guard word >> 28 == 0x1 else { return nil }
        switch (word >> 16) & 0xFF {
        case 0xF8: return .tick
        case 0xFA: return .start
        case 0xFB: return .continue
        case 0xFC: return .stop
        default: return nil
        }
    }
}

/// Listens to every MIDI source (controllers, IAC buses, network sessions), reconnecting
/// when devices come and go. Messages arrive on CoreMIDI's thread and go to `onMessage`.
final class MIDIInput: @unchecked Sendable {
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private let onMessage: @Sendable (MIDIMessage) -> Void
    private let onSourcesChanged: @Sendable ([String]) -> Void
    private let clock: MIDIClock?
    private(set) var started = false

    /// `clock` receives beat clock messages directly on the MIDI thread (they're never queued).
    init(clock: MIDIClock? = nil, onMessage: @escaping @Sendable (MIDIMessage) -> Void,
         onSourcesChanged: @escaping @Sendable ([String]) -> Void) {
        self.clock = clock
        self.onMessage = onMessage
        self.onSourcesChanged = onSourcesChanged
    }

    /// Creates the client and port and connects every source. False if CoreMIDI refused.
    @discardableResult
    func start() -> Bool {
        guard !started else { return true }
        let status = MIDIClientCreateWithBlock("ParticleVJ" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged { self?.connectAll() }
        }
        guard status == noErr else { return false }
        let handler = onMessage
        let clock = clock
        let portStatus = MIDIInputPortCreateWithProtocol(client, "ParticleVJ in" as CFString, ._1_0, &port) { list, _ in
            for packet in list.unsafeSequence() {
                // Host time of the message (0 = "now"), for the clock's tick spacing.
                let time = packet.pointee.timeStamp != 0 ? packet.pointee.timeStamp : FrameClock.now()
                let words = MIDIEventPacket.WordCollection(packet)
                for word in words {
                    if let message = MIDIMessage.parse(ump: word) {
                        handler(message)
                    } else if let clock, let event = MIDIClock.Event.parse(ump: word) {
                        clock.receive(event, at: time)
                    }
                }
            }
        }
        guard portStatus == noErr else { return false }
        started = true
        connectAll()
        return true
    }

    /// (Re)connects every source; connecting one that's already connected is harmless.
    private func connectAll() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(i)
            MIDIPortConnectSource(port, source, nil)
            var name: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &name) == noErr, let name {
                names.append(name.takeRetainedValue() as String)
            }
        }
        onSourcesChanged(names)
    }

    deinit {
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
    }
}
