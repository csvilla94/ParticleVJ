import CoreAudio
import Foundation

/// An audio input the app can listen to.
struct AudioInputDevice: Identifiable, Hashable, Sendable {
    var id: String { uid }
    let uid: String
    let name: String
    let channels: Int
    let sampleRate: Double
}

/// What the owner picked. Persisted as a string (`AudioSourceChoice.storageValue`).
enum AudioSourceChoice: Hashable, Sendable {
    case none
    /// Everything the Mac plays (Core Audio process tap, macOS 14.2+).
    case systemAudio
    case device(uid: String)

    var storageValue: String {
        switch self {
        case .none: return "none"
        case .systemAudio: return "system"
        case .device(let uid): return "device:" + uid
        }
    }

    init(storageValue: String) {
        if storageValue == "system" {
            self = .systemAudio
        } else if storageValue.hasPrefix("device:") {
            self = .device(uid: String(storageValue.dropFirst("device:".count)))
        } else {
            self = .none
        }
    }
}

struct CoreAudioError: Error, CustomStringConvertible {
    let what: String
    let status: OSStatus
    var description: String { "\(what) failed (\(status))" }
}

/// Thin wrappers over the Core Audio HAL property API.
enum HAL {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, initial: T) throws -> T {
        var addr = address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr else { throw CoreAudioError(what: "Reading property \(selector)", status: status) }
        return value
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func deviceIDs() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids
    }

    static func device(uid: String) -> AudioObjectID? {
        deviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    static func inputChannelCount(_ device: AudioObjectID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func nominalSampleRate(_ device: AudioObjectID) -> Double {
        (try? get(device, kAudioDevicePropertyNominalSampleRate, initial: Float64(0))) ?? 0
    }

    /// Every device with input channels, except this app's own system-audio device.
    static func inputDevices() -> [AudioInputDevice] {
        deviceIDs().compactMap { id in
            let channels = inputChannelCount(id)
            guard channels > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix(SystemAudioTap.aggregateUIDPrefix) else { return nil }
            return AudioInputDevice(uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid,
                                    channels: channels, sampleRate: nominalSampleRate(id))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
